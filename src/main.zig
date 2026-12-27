const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const sema = @import("sema.zig");
const codegen = @import("codegen.zig");
const cppimport = @import("cppimport.zig");
const clangimport = @import("clangimport.zig");
const bridgegen = @import("bridgegen.zig");
const fnkey = @import("fnkey.zig");

const COMPILER_VERSION = "shrike-0.48.0";
const DEFAULT_CACHE_DIR = ".shrike-cache";

fn printUsage() void {
  std.debug.print("usage:\n", .{});
  std.debug.print("  shrike <input.sk> [-o output.ll] [--cache dir] [--time] [--clang <clang-or-zig>] [-I dir]... [--cpp] [--debug] [--stats]\n", .{});
  std.debug.print("  shrike build <input.sk>... [-o out.exe] [--cache dir] [--clang <zig-or-clang>] [--cc <driver>]\n", .{});
  std.debug.print("               [-I dir]... [-L dir]... [-l lib]... [--c file]... [--shared] [--cpp] [--msvc] [--debug]\n", .{});
  std.debug.print("  shrike import <header.h> [-o bindings.sk] [--cache dir] [--clang <clang-or-zig>] [-I dir]... [--cpp] [--bridge <dir>]\n", .{});
  std.debug.print("  shrike serve   (persistent mode; reads 'compile <in> <out> [cache]' / 'quit')\n", .{});
}

fn collectModuleDeps(
  alloc: std.mem.Allocator,
  path: []const u8,
  include_dirs: []const []const u8,
  seen: *std.StringHashMap(void),
  out: *std.ArrayList([]const u8),
) !void {
  const key = std.fs.cwd().realpathAlloc(alloc, path) catch path;
  if (seen.contains(key)) return;
  try seen.put(key, {});
  try out.append(path);
  const src = std.fs.cwd().readFileAlloc(alloc, path, 64 * 1024 * 1024) catch return;
  const toks = lexer.tokenize(src, alloc) catch return;
  var p = parser.Parser.init(toks, alloc);
  _ = p.parseProgram() catch return;
  const dir = std.fs.path.dirname(path) orelse ".";
  for (p.imports.items) |imp| {
    if (!std.mem.endsWith(u8, imp, ".sk")) continue;
    const full = try std.fs.path.join(alloc, &.{ dir, imp });
    var found: ?[]const u8 = null;
    if (std.fs.cwd().readFileAlloc(alloc, full, 64 * 1024 * 1024)) |_| {
      found = full;
    } else |_| {
      for (include_dirs) |d| {
        const cand = try std.fs.path.join(alloc, &.{ d, imp });
        if (std.fs.cwd().readFileAlloc(alloc, cand, 64 * 1024 * 1024)) |_| {
          found = cand;
          break;
        } else |_| {}
      }
    }
    if (found) |f| try collectModuleDeps(alloc, f, include_dirs, seen, out);
  }
}

fn runBuild(
  alloc: std.mem.Allocator,
  inputs: []const []const u8,
  output_path: ?[]const u8,
  cache_dir: []const u8,
  clang_path: ?[]const u8,
  cc_path: ?[]const u8,
  include_dirs: []const []const u8,
  lib_dirs: []const []const u8,
  libs: []const []const u8,
  shared: bool,
  cpp: bool,
  msvc: bool,
  debug: bool,
  c_sources: []const []const u8,
) !bool {
  if (inputs.len == 0) return false;
  var seen = std.StringHashMap(void).init(alloc);
  var all_inputs = std.ArrayList([]const u8).init(alloc);
  for (inputs) |inp| try collectModuleDeps(alloc, inp, include_dirs, &seen, &all_inputs);
  const compile_inputs = all_inputs.items;
  if (compile_inputs.len == 0) return false;
  std.fs.cwd().makePath(cache_dir) catch {};
  const allow_no_main = shared or compile_inputs.len > 1;
  var ir_paths = std.ArrayList([]const u8).init(alloc);
  for (compile_inputs) |inp| {
    const ir_path = try std.fmt.allocPrint(alloc, "{s}/build-{s}.ll", .{ cache_dir, baseName(inp) });
    try ir_paths.append(ir_path);
    if (!try compileOne(alloc, inp, ir_path, cache_dir, false, clang_path, include_dirs, allow_no_main, cpp or isCppHeader(inp), debug, false)) return false;
  }

  var out_path: []const u8 = undefined;
  if (output_path) |op| {
    out_path = op;
  } else {
    const bn = baseName(compile_inputs[0]);
    const stem = if (std.mem.lastIndexOfScalar(u8, bn, '.')) |dot| bn[0..dot] else bn;
    const ext = if (shared) ".dll" else ".exe";
    out_path = try std.fmt.allocPrint(alloc, "{s}/{s}{s}", .{ cache_dir, stem, ext });
  }

  if (msvc) {
    return linkMsvc(alloc, ir_paths.items, out_path, cache_dir, shared, lib_dirs, libs, c_sources);
  }

  var driver: []const u8 = "zig";
  if (cc_path) |c| {
    driver = c;
  } else if (clang_path) |c| {
    driver = c;
  }
  var argv = std.ArrayList([]const u8).init(alloc);
  try argv.append(driver);
  if (containsIgnoreCase(baseName(driver), "zig")) try argv.append("cc");
  for (ir_paths.items) |irp| try argv.append(irp);
  for (c_sources) |cs| try argv.append(cs);
  if (shared) try argv.append("-shared");
  for (lib_dirs) |d| {
    try argv.append("-L");
    try argv.append(d);
  }
  for (libs) |l| {
    try argv.append("-l");
    try argv.append(l);
  }
  try argv.append("-o");
  try argv.append(out_path);

  var child = std.process.Child.init(argv.items, alloc);
  child.stdout_behavior = .Inherit;
  child.stderr_behavior = .Inherit;
  const term = child.spawnAndWait() catch |e| {
    std.debug.print("error: failed to run linker driver: {s}\n", .{@errorName(e)});
    return false;
  };
  const ok = switch (term) {
    .Exited => |code| code == 0,
    else => false,
  };
  if (!ok) {
    std.debug.print("error: link failed\n", .{});
    return false;
  }
  std.debug.print("built {s}\n", .{out_path});
  return true;
}

fn findVcvars(alloc: std.mem.Allocator) ?[]const u8 {
  if (std.process.getEnvVarOwned(alloc, "VCVARS64")) |v| return v else |_| {}
  const known = [_][]const u8{
    "C:\\Program Files\\Microsoft Visual Studio\\18\\Community\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files\\Microsoft Visual Studio\\18\\Professional\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files\\Microsoft Visual Studio\\18\\Enterprise\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files\\Microsoft Visual Studio\\18\\BuildTools\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files\\Microsoft Visual Studio\\2022\\Community\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files\\Microsoft Visual Studio\\2022\\BuildTools\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files (x86)\\Microsoft Visual Studio\\2019\\Community\\VC\\Auxiliary\\Build\\vcvars64.bat",
    "C:\\Program Files (x86)\\Microsoft Visual Studio\\2019\\BuildTools\\VC\\Auxiliary\\Build\\vcvars64.bat",
  };
  for (known) |c| {
    if (std.fs.accessAbsolute(c, .{})) |_| return c else |_| {}
  }
  const roots = [_][]const u8{
    "C:\\Program Files\\Microsoft Visual Studio",
    "C:\\Program Files (x86)\\Microsoft Visual Studio",
  };
  for (roots) |root| {
    const rd = std.fs.cwd().openDir(root, .{}) catch continue;
    var it = rd.iterate();
    while (it.next() catch null) |ver_entry| {
      if (ver_entry.kind != .directory) continue;
      const vdir = std.fs.path.join(alloc, &.{ root, ver_entry.name }) catch continue;
      const vd = std.fs.cwd().openDir(vdir, .{}) catch continue;
      var it2 = vd.iterate();
      while (it2.next() catch null) |ed_entry| {
        if (ed_entry.kind != .directory) continue;
        const cand = std.fs.path.join(alloc, &.{ vdir, ed_entry.name, "VC", "Auxiliary", "Build", "vcvars64.bat" }) catch continue;
        if (std.fs.accessAbsolute(cand, .{})) |_| return cand else |_| {}
      }
    }
  }
  return null;
}

fn findClang(alloc: std.mem.Allocator) []const u8 {
  if (std.process.getEnvVarOwned(alloc, "SHRIKE_CLANG")) |c| return c else |_| {}
  const known = [_][]const u8{
    "C:\\Program Files\\Microsoft Visual Studio\\18\\Community\\VC\\Tools\\Llvm\\x64\\bin\\clang.exe",
    "C:\\Program Files\\Microsoft Visual Studio\\18\\Professional\\VC\\Tools\\Llvm\\x64\\bin\\clang.exe",
    "C:\\Program Files\\Microsoft Visual Studio\\18\\Enterprise\\VC\\Tools\\Llvm\\x64\\bin\\clang.exe",
    "C:\\Program Files\\Microsoft Visual Studio\\18\\BuildTools\\VC\\Tools\\Llvm\\x64\\bin\\clang.exe",
    "C:\\Program Files\\Microsoft Visual Studio\\2022\\Community\\VC\\Tools\\Llvm\\x64\\bin\\clang.exe",
    "C:\\Program Files\\Microsoft Visual Studio\\2022\\BuildTools\\VC\\Tools\\Llvm\\x64\\bin\\clang.exe",
  };
  for (known) |c| {
    if (std.fs.accessAbsolute(c, .{})) |_| return c else |_| {}
  }
  const roots = [_][]const u8{
    "C:\\Program Files\\Microsoft Visual Studio",
    "C:\\Program Files (x86)\\Microsoft Visual Studio",
  };
  for (roots) |root| {
    const rd = std.fs.cwd().openDir(root, .{}) catch continue;
    var it = rd.iterate();
    while (it.next() catch null) |ver_entry| {
      if (ver_entry.kind != .directory) continue;
      const vdir = std.fs.path.join(alloc, &.{ root, ver_entry.name }) catch continue;
      const vd = std.fs.cwd().openDir(vdir, .{}) catch continue;
      var it2 = vd.iterate();
      while (it2.next() catch null) |ed_entry| {
        if (ed_entry.kind != .directory) continue;
        const cand = std.fs.path.join(alloc, &.{ vdir, ed_entry.name, "VC", "Tools", "Llvm", "x64", "bin", "clang.exe" }) catch continue;
        if (std.fs.accessAbsolute(cand, .{})) |_| return cand else |_| {}
      }
    }
  }
  return "clang";
}

fn linkMsvc(alloc: std.mem.Allocator, ir_paths: []const []const u8, out_path: []const u8, cache_dir: []const u8, shared: bool, lib_dirs: []const []const u8, libs: []const []const u8, c_sources: []const []const u8) !bool {
  const vcvars = findVcvars(alloc) orelse {
    std.debug.print("error: vcvars64.bat not found (set VCVARS64 env)\n", .{});
    return false;
  };
  const clang = findClang(alloc);

  var bat = std.ArrayList(u8).init(alloc);
  const w = bat.writer();
  try w.print("@echo off\r\n", .{});
  try w.print("call \"{s}\" >nul\r\n", .{vcvars});
  try w.print("if errorlevel 1 exit /b 1\r\n", .{});

  var objs = std.ArrayList([]const u8).init(alloc);
  var obj_hits: usize = 0;
  var obj_misses: usize = 0;
  for (ir_paths) |irp| {
    // Content-addressed object cache (Phase 3 .o cache + resident cache):
    // hash the LLVM IR bytes, keep the assembled .obj in the shared cache
    // dir, and skip clang -c when an identical obj already exists.
    const ir_bytes = std.fs.cwd().readFileAlloc(alloc, irp, 64 * 1024 * 1024) catch |e| {
      std.debug.print("error: cannot read IR '{s}': {s}\n", .{ irp, @errorName(e) });
      return false;
    };
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    hasher.update(ir_bytes);
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    const hex = std.fmt.bytesToHex(digest, .lower);
    const hex_str = try alloc.dupe(u8, &hex);
    const obj = try std.fmt.allocPrint(alloc, "{s}/obj-{s}.obj", .{ cache_dir, hex_str });
    try objs.append(obj);

    const cached = blk: {
      if (std.fs.path.isAbsolute(obj)) {
        std.fs.accessAbsolute(obj, .{}) catch break :blk false;
      } else {
        std.fs.cwd().access(obj, .{}) catch break :blk false;
      }
      break :blk true;
    };
    if (cached) {
      obj_hits += 1;
    } else {
      obj_misses += 1;
      try w.print("\"{s}\" --target=x86_64-pc-windows-msvc -c \"{s}\" -o \"{s}\"\r\n", .{ clang, irp, obj });
      try w.print("if errorlevel 1 exit /b 1\r\n", .{});
    }
  }
  std.debug.print("obj-cache: {d} hit, {d} miss\n", .{ obj_hits, obj_misses });

  // Companion C/C++ shim sources (isolated SDK wrappers such as sys_com.c):
  // compile each under vcvars so SDK/CRT headers and LIB paths resolve, then
  // link their objs alongside the Shrike IR objs. Small shims; always compiled.
  for (c_sources, 0..) |csrc, ci| {
    const cobj = try std.fmt.allocPrint(alloc, "{s}/c_{d}.obj", .{ cache_dir, ci });
    try w.print("\"{s}\" --target=x86_64-pc-windows-msvc -c \"{s}\" -o \"{s}\"\r\n", .{ clang, csrc, cobj });
    try w.print("if errorlevel 1 exit /b 1\r\n", .{});
    try objs.append(cobj);
  }

  if (shared) {
    try w.print("lld-link /DLL /OUT:\"{s}\"", .{out_path});
  } else {
    try w.print("lld-link /SUBSYSTEM:CONSOLE /OUT:\"{s}\"", .{out_path});
  }
  for (objs.items) |o| try w.print(" \"{s}\"", .{o});
  for (lib_dirs) |d| try w.print(" /LIBPATH:\"{s}\"", .{d});
  try w.print(" libcmt.lib kernel32.lib", .{});
  // Extra system/import libraries (Phase 4): e.g. -l ole32 -l d3d12 -l dxgi
  // for COM / DirectX, or -l vulkan-1. Names are passed to lld-link as <name>.lib.
  for (libs) |l| {
    if (std.mem.endsWith(u8, l, ".lib")) {
      try w.print(" {s}", .{l});
    } else {
      try w.print(" {s}.lib", .{l});
    }
  }
  try w.print("\r\n", .{});
  try w.print("if errorlevel 1 exit /b 1\r\n", .{});

  const bat_path = try std.fmt.allocPrint(alloc, "{s}/msvc_link.bat", .{cache_dir});
  std.fs.cwd().writeFile(.{ .sub_path = bat_path, .data = bat.items }) catch |e| {
    std.debug.print("error: cannot write bat: {s}\n", .{@errorName(e)});
    return false;
  };

  var argv = [_][]const u8{ "cmd.exe", "/c", bat_path };
  var child = std.process.Child.init(&argv, alloc);
  child.stdout_behavior = .Inherit;
  child.stderr_behavior = .Inherit;
  const term = child.spawnAndWait() catch |e| {
    std.debug.print("error: failed to run msvc link: {s}\n", .{@errorName(e)});
    return false;
  };
  const ok = switch (term) {
    .Exited => |c| c == 0,
    else => false,
  };
  if (!ok) {
    std.debug.print("error: msvc link failed\n", .{});
    return false;
  }
  std.debug.print("built {s} (msvc)\n", .{out_path});
  return true;
}

fn writeOut(path: ?[]const u8, data: []const u8) bool {
  if (path) |p| {
    std.fs.cwd().writeFile(.{ .sub_path = p, .data = data }) catch |e| {
      std.debug.print("error: cannot write '{s}': {s}\n", .{ p, @errorName(e) });
      return false;
    };
  } else {
    std.debug.print("{s}", .{data});
  }
  return true;
}

fn readFile(alloc: std.mem.Allocator, path: []const u8) ?[]const u8 {
  return std.fs.cwd().readFileAlloc(alloc, path, 64 * 1024 * 1024) catch |e| {
    std.debug.print("error: cannot read '{s}': {s}\n", .{ path, @errorName(e) });
    return null;
  };
}

fn sigString(alloc: std.mem.Allocator, name: []const u8, sig: sema.FuncSig) ![]const u8 {
  var out = std.ArrayList(u8).init(alloc);
  const w = out.writer();
  try w.print("sig:{s}(", .{name});
  for (sig.params, 0..) |p, i| {
    if (i > 0) try out.append(',');
    try w.writeAll(try ast.tyName(alloc, p));
  }
  try w.print(")->{s}", .{try ast.tyName(alloc, sig.retTy)});
  return out.toOwnedSlice();
}

fn clockNow(c: *?std.time.Timer) u64 {
  if (c.*) |*t| return t.read();
  return 0;
}

fn cacheKey(alloc: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
  var hasher = std.crypto.hash.sha2.Sha256.init(.{});
  for (parts) |p| {
    hasher.update(p);
    hasher.update("\x00");
  }
  var digest: [32]u8 = undefined;
  hasher.final(&digest);
  const hex = std.fmt.bytesToHex(digest, .lower);
  return try alloc.dupe(u8, &hex);
}

// Process a .sk module and all its transitive .sk imports:
// - resolve path, read source
// - parse, inline extern surfaces (structs/enums/funcs) into the caller's module
// - collect content-addressed hash for this module + all transitive deps
// - dedup by realpath so a module is processed only once
fn processSkModule(
  alloc: std.mem.Allocator,
  mod_path: []const u8,
  mod_src: []const u8,
  src_dir: []const u8,
  include_dirs: []const []const u8,
  funcs: *std.ArrayList(ast.Function),
  structs: *std.ArrayList(ast.StructDecl),
  enums: *std.ArrayList(ast.EnumDecl),
  consts: *std.ArrayList(ast.ConstDecl),
  import_hashes: *std.ArrayList([]const u8),
  seen: *std.StringHashMap(void),
  had_error: *bool,
) !void {
  const rp = std.fs.cwd().realpathAlloc(alloc, mod_path) catch mod_path;
  if (seen.contains(rp)) return;
  try seen.put(rp, {});

  const mtoks = try lexer.tokenize(mod_src, alloc);
  var mp = parser.Parser.init(mtoks, alloc);
  const mfuncs = try mp.parseProgram();
  for (mp.errors.items) |er| {
    std.debug.print("error: module '{s}': {s}\n", .{ mod_path, er });
    had_error.* = true;
  }
  if (had_error.*) return;

  for (mfuncs.items) |mf| {
    if (mf.is_extern) {
      try funcs.append(mf);
    } else {
      var params = std.ArrayList(ast.Param).init(alloc);
      for (mf.params.items) |pp| try params.append(pp);
      try funcs.append(.{
        .name = mf.name,
        .params = params,
        .body = std.ArrayList(*ast.Stmt).init(alloc),
        .retTy = mf.retTy,
        .is_extern = true,
        .is_export = false,
      });
    }
  }
  for (mp.structs.items) |sd| try structs.append(sd);
  for (mp.enums.items) |ed| try enums.append(ed);
  // Propagate consts
  for (mp.consts.items) |cd| {
    try consts.append(cd);
  }

  const mh = try cacheKey(alloc, &.{ "shrike-module-v2", mod_src });
  try import_hashes.append(mh);
  std.debug.print("shrike-module: {s} -> {s}\n", .{ mod_path, mh });

  // Recurse into transitive .sk imports.
  const mod_dir = std.fs.path.dirname(mod_path) orelse src_dir;
  for (mp.imports.items) |imp| {
    if (!std.mem.endsWith(u8, imp, ".sk")) continue;
    var full = try std.fs.path.join(alloc, &.{ mod_dir, imp });
    var mod_opt: ?[]const u8 = std.fs.cwd().readFileAlloc(alloc, full, 64 * 1024 * 1024) catch null;
    if (mod_opt == null) {
      for (include_dirs) |dir| {
        const cand = try std.fs.path.join(alloc, &.{ dir, imp });
        if (std.fs.cwd().readFileAlloc(alloc, cand, 64 * 1024 * 1024)) |data| {
          full = cand;
          mod_opt = data;
          break;
        } else |_| {}
      }
    }
    const tsrc = mod_opt orelse {
      std.debug.print("error: module '{s}' not found\n", .{imp});
      had_error.* = true;
      return;
    };
     try processSkModule(alloc, full, tsrc, mod_dir, include_dirs, funcs, structs, enums, consts, import_hashes, seen, had_error);
    if (had_error.*) return;
  }
}

fn compileOne(
  alloc: std.mem.Allocator,
  input_path: []const u8,
  output_path: ?[]const u8,
  cache_dir: []const u8,
  show_time: bool,
  clang_path: ?[]const u8,
  include_dirs: []const []const u8,
  allow_no_main: bool,
  cpp: bool,
  debug: bool,
  stats: bool,
) !bool {
  var clock: ?std.time.Timer = if (show_time) (std.time.Timer.start() catch null) else null;
  var t_lex: u64 = 0;
  var t_parse: u64 = 0;
  var t_import: u64 = 0;
  var t_sema: u64 = 0;
  var t_codegen: u64 = 0;
  var t_cache: u64 = 0;

  const src = readFile(alloc, input_path) orelse return false;

  var ck = clockNow(&clock);
  const toks = try lexer.tokenize(src, alloc);
  t_lex = clockNow(&clock) - ck;

  ck = clockNow(&clock);
  var p = parser.Parser.init(toks, alloc);
  var funcs = try p.parseProgram();
  t_parse = clockNow(&clock) - ck;

  var had_error = false;
  for (p.errors.items) |er| {
    std.debug.print("error: parse: {s}\n", .{er});
    had_error = true;
  }
  if (had_error) return false;

  // Resolve "import \"path\";" declarations as isolated C headers.
  ck = clockNow(&clock);
  var import_hashes = std.ArrayList([]const u8).init(alloc);
  const src_dir = std.fs.path.dirname(input_path) orelse ".";
  for (p.imports.items) |imp| {
    // Shrike module import: "foo.sk" surfaces its declarations as extern bindings.
    if (std.mem.endsWith(u8, imp, ".sk")) {
      // Recursively collect all transitive .sk module sources and hashes.
      // We process the direct module first, then walk its imports.
      var full = try std.fs.path.join(alloc, &.{ src_dir, imp });
      var mod_opt: ?[]const u8 = std.fs.cwd().readFileAlloc(alloc, full, 64 * 1024 * 1024) catch null;
      if (mod_opt == null) {
        for (include_dirs) |dir| {
          const cand = try std.fs.path.join(alloc, &.{ dir, imp });
          if (std.fs.cwd().readFileAlloc(alloc, cand, 64 * 1024 * 1024)) |data| {
            full = cand;
            mod_opt = data;
            break;
          } else |_| {}
        }
      }
      const mod_src = mod_opt orelse {
        std.debug.print("error: module '{s}' not found (searched source dir and -I dirs)\n", .{imp});
        return false;
      };
      // Process this module and all transitive .sk imports.
      var seen = std.StringHashMap(void).init(alloc);
      try processSkModule(alloc, full, mod_src, src_dir, include_dirs, &funcs, &p.structs, &p.enums, &p.consts, &import_hashes, &seen, &had_error);
      if (had_error) return false;
      continue;
    }
    var full = try std.fs.path.join(alloc, &.{ src_dir, imp });
    var header_opt: ?[]const u8 = std.fs.cwd().readFileAlloc(alloc, full, 64 * 1024 * 1024) catch null;
    if (header_opt == null) {
      for (include_dirs) |dir| {
        const cand = try std.fs.path.join(alloc, &.{ dir, imp });
        if (std.fs.cwd().readFileAlloc(alloc, cand, 64 * 1024 * 1024)) |data| {
          full = cand;
          header_opt = data;
          break;
        } else |_| {}
      }
    }
    const header = header_opt orelse {
      std.debug.print("error: header '{s}' not found (searched source dir and -I dirs)\n", .{imp});
      return false;
    };
    var res: cppimport.ImportResult = undefined;
    if (clang_path) |cp| {
      var cmd_buf: [2][]const u8 = undefined;
      var cmd_len: usize = 1;
      cmd_buf[0] = cp;
      if (containsIgnoreCase(baseName(cp), "zig")) {
        cmd_buf[1] = "cc";
        cmd_len = 2;
      }
      res = try clangimport.importHeaderClang(alloc, full, header, cache_dir, cmd_buf[0..cmd_len], include_dirs, cpp or isCppHeader(full));
    } else {
      res = try cppimport.importHeader(alloc, header, cache_dir);
    }
    std.debug.print("cpp-import: {s} -> {s} ({s})\n", .{ imp, if (res.cache_hit) "cache hit" else "cache miss", res.hash });
    for (res.errors.items) |er| {
      std.debug.print("error: cpp-import: {s}\n", .{er});
      had_error = true;
    }
    if (had_error) return false;
    try import_hashes.append(res.hash);

    const btoks = try lexer.tokenize(res.bindings, alloc);
    var bp = parser.Parser.init(btoks, alloc);
    const bfuncs = try bp.parseProgram();
    for (bp.errors.items) |er| {
      std.debug.print("error: bindings for '{s}': {s}\n", .{ imp, er });
      had_error = true;
    }
    if (had_error) return false;
    for (bfuncs.items) |bf| try funcs.append(bf);
    for (bp.structs.items) |sd| try p.structs.append(sd);
    for (bp.enums.items) |ed| try p.enums.append(ed);
  }
  t_import = clockNow(&clock) - ck;

  // Content-addressed compilation cache (source + import hashes + compiler version).
  ck = clockNow(&clock);
  var key_parts = std.ArrayList([]const u8).init(alloc);
  try key_parts.append(COMPILER_VERSION);
  try key_parts.append("compile");
  // Distinguish debug (DI metadata) from release IR so cached chunks never mix.
  try key_parts.append(if (debug) "dbg=1" else "dbg=0");
  try key_parts.append(src);
  for (import_hashes.items) |h| try key_parts.append(h);
  const structs_text = try fnkey.serializeStructs(alloc, p.structs.items);
  const enums_text = try fnkey.serializeEnums(alloc, p.enums.items);
  const types_text = try std.fmt.allocPrint(alloc, "{s}|{s}", .{ structs_text, enums_text });
  try key_parts.append(types_text);
  const key = try cacheKey(alloc, key_parts.items);
  std.fs.cwd().makePath(cache_dir) catch {};
  const cc_path = try std.fmt.allocPrint(alloc, "{s}/cc-{s}.ll", .{ cache_dir, key });

  if (std.fs.cwd().readFileAlloc(alloc, cc_path, 64 * 1024 * 1024)) |cached_ir| {
    t_cache = clockNow(&clock) - ck;
    std.debug.print("compile-cache: hit ({s})\n", .{key});
    if (show_time) {
      std.debug.print("timing: lex={d}us parse={d}us imports={d}us cache={d}us total={d}us\n", .{
        t_lex / 1000, t_parse / 1000, t_import / 1000, t_cache / 1000, clockNow(&clock) / 1000,
      });
    }
    return writeOut(output_path, cached_ir);
  } else |_| {}
  t_cache = clockNow(&clock) - ck;

  ck = clockNow(&clock);
  var checked = try sema.analyze(alloc, &funcs, p.structs.items, p.enums.items, p.consts.items);
  for (checked.errors.items) |er| {
    std.debug.print("error: {s}\n", .{er});
    had_error = true;
  }
  if (had_error) return false;
  if (!allow_no_main and !checked.sigs.contains("main")) {
    std.debug.print("error: no 'main' function found\n", .{});
    return false;
  }
  t_sema = clockNow(&clock) - ck;

  ck = clockNow(&clock);
  var chunks = std.ArrayList([]const u8).init(alloc);
  var fn_hits: usize = 0;
  var fn_misses: usize = 0;
  for (funcs.items, 0..) |*f, idx| {
    const ser = try fnkey.serializeFunction(alloc, f);
    var callees = std.StringHashMap(void).init(alloc);
    try fnkey.collectCallees(alloc, f, &callees);
    var callee_names = std.ArrayList([]const u8).init(alloc);
    var kit = callees.keyIterator();
    while (kit.next()) |k| try callee_names.append(k.*);
    std.mem.sort([]const u8, callee_names.items, {}, fnkey.strLess);

    var fk_parts = std.ArrayList([]const u8).init(alloc);
    try fk_parts.append(COMPILER_VERSION);
    try fk_parts.append("fnhash");
    try fk_parts.append(if (debug) "dbg=1" else "dbg=0");
    try fk_parts.append(ser);
    try fk_parts.append(types_text);
    for (callee_names.items) |cn| {
      if (checked.sigs.get(cn)) |sig| {
        try fk_parts.append(try sigString(alloc, cn, sig));
      } else {
        try fk_parts.append(cn);
      }
    }
    for (import_hashes.items) |h| try fk_parts.append(h);
    const fkey = try cacheKey(alloc, fk_parts.items);
    const fn_path = try std.fmt.allocPrint(alloc, "{s}/fn-{s}.ir", .{ cache_dir, fkey });

    if (std.fs.cwd().readFileAlloc(alloc, fn_path, 16 * 1024 * 1024)) |cached_fn| {
      try chunks.append(cached_fn);
      fn_hits += 1;
    } else |_| {
      const pfx = fkey[0..12];
      const text = try codegen.compileFunction(alloc, f, &checked, idx, pfx, debug);
      if (std.fs.cwd().createFile(fn_path, .{})) |cf| {
        cf.writeAll(text) catch {};
        cf.close();
      } else |_| {}
      try chunks.append(text);
      fn_misses += 1;
    }
  }
  var ir_buf = std.ArrayList(u8).init(alloc);
  try ir_buf.appendSlice(codegen.moduleHeader());
  for (chunks.items) |ch| {
    try ir_buf.appendSlice(ch);
    try ir_buf.append('\n');
  }
  const ir = try ir_buf.toOwnedSlice();
  t_codegen = clockNow(&clock) - ck;
  std.debug.print("fn-cache: {d} hit, {d} miss\n", .{ fn_hits, fn_misses });
  if (stats) std.debug.print("stats: fn-cache hits={d} misses={d}\n", .{ fn_hits, fn_misses });

  ck = clockNow(&clock);
  if (std.fs.cwd().createFile(cc_path, .{})) |f| {
    f.writeAll(ir) catch {};
    f.close();
  } else |_| {}
  t_codegen += clockNow(&clock) - ck;
  std.debug.print("compile-cache: miss ({s})\n", .{key});

  if (show_time) {
    std.debug.print("timing: lex={d}us parse={d}us imports={d}us sema={d}us codegen={d}us cache={d}us fn={d}h/{d}m total={d}us\n", .{
      t_lex / 1000, t_parse / 1000, t_import / 1000, t_sema / 1000, t_codegen / 1000, t_cache / 1000, fn_hits, fn_misses, clockNow(&clock) / 1000,
    });
  }

  return writeOut(output_path, ir);
}

fn runServe() !void {
  const stdin = std.io.getStdIn().reader();
  const stdout = std.io.getStdOut().writer();
  try stdout.writeAll("ready\n");
  var line_buf: [8192]u8 = undefined;
  while (true) {
    const maybe_line = stdin.readUntilDelimiterOrEof(&line_buf, '\n') catch break;
    const raw_line = maybe_line orelse break;
    const line = std.mem.trim(u8, raw_line, " \t\r\n");
    if (line.len == 0) continue;
    if (std.mem.eql(u8, line, "quit") or std.mem.eql(u8, line, "exit")) {
      try stdout.writeAll("bye\n");
      break;
    }
    if (!std.mem.startsWith(u8, line, "compile ")) {
      try stdout.writeAll("err unknown-command\n");
      continue;
    }
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var it = std.mem.tokenizeAny(u8, line["compile ".len..], " \t");
    const in_path = it.next() orelse {
      try stdout.writeAll("err usage\n");
      continue;
    };
    const out_path = it.next();
    const cache_dir = it.next() orelse DEFAULT_CACHE_DIR;
    const ok = compileOne(alloc, in_path, out_path, cache_dir, false, null, &.{}, false, false, false, false) catch false;
    if (ok) {
      try stdout.writeAll("ok\n");
    } else {
      try stdout.writeAll("err compile-failed\n");
    }
  }
}

fn baseName(path: []const u8) []const u8 {
  var i = path.len;
  while (i > 0) : (i -= 1) {
    const c = path[i - 1];
    if (c == '/' or c == '\\') return path[i..];
  }
  return path;
}

fn isCppHeader(path: []const u8) bool {
  const bn = baseName(path);
  return std.mem.endsWith(u8, bn, ".hpp") or std.mem.endsWith(u8, bn, ".hh") or
    std.mem.endsWith(u8, bn, ".hxx") or std.mem.endsWith(u8, bn, ".cpp") or
    std.mem.endsWith(u8, bn, ".cc") or std.mem.endsWith(u8, bn, ".cxx");
}

fn containsIgnoreCase(hay: []const u8, needle: []const u8) bool {
  if (needle.len == 0) return true;
  if (hay.len < needle.len) return false;
  var i: usize = 0;
  while (i + needle.len <= hay.len) : (i += 1) {
    var ok = true;
    var k: usize = 0;
    while (k < needle.len) : (k += 1) {
      if (std.ascii.toLower(hay[i + k]) != std.ascii.toLower(needle[k])) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

pub fn main() !void {
  var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
  defer arena.deinit();
  const alloc = arena.allocator();

  const args = try std.process.argsAlloc(alloc);
  defer std.process.argsFree(alloc, args);

  if (args.len < 2) {
    printUsage();
    return;
  }

  if (std.mem.eql(u8, args[1], "serve")) {
    try runServe();
    return;
  }

  if (std.mem.eql(u8, args[1], "build")) {
    if (args.len < 3) {
      printUsage();
      return;
    }
    var inputs = std.ArrayList([]const u8).init(alloc);
    var output_path: ?[]const u8 = null;
    var cache_dir: []const u8 = DEFAULT_CACHE_DIR;
    var clang_path: ?[]const u8 = null;
    var cc_path: ?[]const u8 = null;
    var include_dirs = std.ArrayList([]const u8).init(alloc);
    var lib_dirs = std.ArrayList([]const u8).init(alloc);
    var libs = std.ArrayList([]const u8).init(alloc);
    var c_sources = std.ArrayList([]const u8).init(alloc);
    var shared = false;
    var cpp = false;
    var debug = false;
    var msvc = false;
    var i: usize = 2;
    while (i < args.len) : (i += 1) {
      if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
        output_path = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--cache") and i + 1 < args.len) {
        cache_dir = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--clang") and i + 1 < args.len) {
        clang_path = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--cc") and i + 1 < args.len) {
        cc_path = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--shared")) {
        shared = true;
      } else if (std.mem.eql(u8, args[i], "--debug")) {
        debug = true;
      } else if (std.mem.eql(u8, args[i], "--msvc")) {
        msvc = true;
      } else if (std.mem.eql(u8, args[i], "--cpp")) {
        cpp = true;
      } else if ((std.mem.eql(u8, args[i], "-I") or std.mem.eql(u8, args[i], "--include")) and i + 1 < args.len) {
        try include_dirs.append(args[i + 1]);
        i += 1;
      } else if ((std.mem.eql(u8, args[i], "-L") or std.mem.eql(u8, args[i], "--lib-dir")) and i + 1 < args.len) {
        try lib_dirs.append(args[i + 1]);
        i += 1;
      } else if ((std.mem.eql(u8, args[i], "-l") or std.mem.eql(u8, args[i], "--lib")) and i + 1 < args.len) {
        try libs.append(args[i + 1]);
        i += 1;
      } else if ((std.mem.eql(u8, args[i], "--c") or std.mem.eql(u8, args[i], "--csource")) and i + 1 < args.len) {
        try c_sources.append(args[i + 1]);
        i += 1;
      } else if (args[i].len > 0 and args[i][0] != '-') {
        try inputs.append(args[i]);
      } else {
        std.debug.print("error: unknown option '{s}'\n", .{args[i]});
        std.process.exit(1);
      }
    }
    if (inputs.items.len == 0) {
      printUsage();
      return;
    }
    const ok = try runBuild(alloc, inputs.items, output_path, cache_dir, clang_path, cc_path, include_dirs.items, lib_dirs.items, libs.items, shared, cpp, msvc, debug, c_sources.items);
    if (!ok) std.process.exit(1);
    return;
  }

  if (std.mem.eql(u8, args[1], "import")) {
    if (args.len < 3) {
      printUsage();
      return;
    }
    const header_path = args[2];
    var output_path: ?[]const u8 = null;
    var cache_dir: []const u8 = DEFAULT_CACHE_DIR;
    var clang_path: ?[]const u8 = null;
    var include_dirs = std.ArrayList([]const u8).init(alloc);
    var cpp = false;
    var bridge_dir: ?[]const u8 = null;
    var i: usize = 3;
    while (i < args.len) : (i += 1) {
      if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
        output_path = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--cache") and i + 1 < args.len) {
        cache_dir = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--clang") and i + 1 < args.len) {
        clang_path = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--cpp")) {
        cpp = true;
      } else if (std.mem.eql(u8, args[i], "--bridge") and i + 1 < args.len) {
        bridge_dir = args[i + 1];
        i += 1;
      } else if ((std.mem.eql(u8, args[i], "-I") or std.mem.eql(u8, args[i], "--include")) and i + 1 < args.len) {
        try include_dirs.append(args[i + 1]);
        i += 1;
      }
    }
    const header = readFile(alloc, header_path) orelse std.process.exit(1);
    if (clang_path) |cp| {
      var cmd_buf: [2][]const u8 = undefined;
      var cmd_len: usize = 1;
      cmd_buf[0] = cp;
      if (containsIgnoreCase(baseName(cp), "zig")) {
        cmd_buf[1] = "cc";
        cmd_len = 2;
      }
      const res = try clangimport.importHeaderClang(alloc, header_path, header, cache_dir, cmd_buf[0..cmd_len], include_dirs.items, cpp);
      std.debug.print("clang-import: {s} ({s})\n", .{ if (res.cache_hit) "cache hit" else "cache miss", res.hash });
      for (res.errors.items) |er| {
        std.debug.print("error: clang-import: {s}\n", .{er});
      }
      if (res.errors.items.len > 0) std.process.exit(1);
      if (cpp) {
        if (bridge_dir) |bd| {
          std.fs.cwd().makePath(bd) catch {};
          const b = try bridgegen.generate(alloc, header_path, res.bindings);
          const bh = try std.fmt.allocPrint(alloc, "{s}/bridge.h", .{bd});
          const bc = try std.fmt.allocPrint(alloc, "{s}/bridge.cpp", .{bd});
          if (std.fs.cwd().createFile(bh, .{})) |f| { f.writeAll(b.h) catch {}; f.close(); } else |_| {}
          if (std.fs.cwd().createFile(bc, .{})) |f| { f.writeAll(b.cpp) catch {}; f.close(); } else |_| {}
          std.debug.print("bridge: wrote {s}, {s}\n", .{ bh, bc });
        }
      }
      if (!writeOut(output_path, res.bindings)) std.process.exit(1);
      return;
    }
    const res = try cppimport.importHeader(alloc, header, cache_dir);
    std.debug.print("cpp-import: {s} ({s})\n", .{ if (res.cache_hit) "cache hit" else "cache miss", res.hash });
    for (res.errors.items) |er| {
      std.debug.print("error: cpp-import: {s}\n", .{er});
    }
    if (res.errors.items.len > 0) std.process.exit(1);
    if (!writeOut(output_path, res.bindings)) std.process.exit(1);
    return;
  }

  const input_path = args[1];
  var output_path: ?[]const u8 = null;
  var cache_dir: []const u8 = DEFAULT_CACHE_DIR;
  var show_time = false;
  var clang_path: ?[]const u8 = null;
  var include_dirs = std.ArrayList([]const u8).init(alloc);
  var cpp = false;
  var debug = false;
  var stats = false;
  var i: usize = 2;
  while (i < args.len) : (i += 1) {
    if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
      output_path = args[i + 1];
      i += 1;
    } else if (std.mem.eql(u8, args[i], "--cache") and i + 1 < args.len) {
      cache_dir = args[i + 1];
      i += 1;
    } else if (std.mem.eql(u8, args[i], "--clang") and i + 1 < args.len) {
      clang_path = args[i + 1];
      i += 1;
    } else if ((std.mem.eql(u8, args[i], "-I") or std.mem.eql(u8, args[i], "--include")) and i + 1 < args.len) {
      try include_dirs.append(args[i + 1]);
      i += 1;
    } else if (std.mem.eql(u8, args[i], "--cpp")) {
      cpp = true;
    } else if (std.mem.eql(u8, args[i], "--debug")) {
      debug = true;
    } else if (std.mem.eql(u8, args[i], "--stats")) {
      stats = true;
    } else if (std.mem.eql(u8, args[i], "--time")) {
      show_time = true;
    }
  }

  const ok = try compileOne(alloc, input_path, output_path, cache_dir, show_time, clang_path, include_dirs.items, false, cpp, debug, stats);
  if (!ok) std.process.exit(1);
}
