const std = @import("std");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const sema = @import("sema.zig");
const codegen = @import("codegen.zig");
const cppimport = @import("cppimport.zig");

fn printUsage() void {
  std.debug.print("usage:\n", .{});
  std.debug.print("  shrike <input.sk> [-o output.ll]\n", .{});
  std.debug.print("  shrike import <header.h> [-o bindings.sk] [--cache dir]\n", .{});
}

fn writeOut(path: ?[]const u8, data: []const u8) void {
  if (path) |p| {
    std.fs.cwd().writeFile(.{ .sub_path = p, .data = data }) catch |e| {
      std.debug.print("error: cannot write '{s}': {s}\n", .{ p, @errorName(e) });
      std.process.exit(1);
    };
  } else {
    std.debug.print("{s}", .{data});
  }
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

  if (std.mem.eql(u8, args[1], "import")) {
    if (args.len < 3) {
      printUsage();
      return;
    }
    const header_path = args[2];
    var output_path: ?[]const u8 = null;
    var cache_dir: []const u8 = ".shrike-cache";
    var i: usize = 3;
    while (i < args.len) : (i += 1) {
      if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
        output_path = args[i + 1];
        i += 1;
      } else if (std.mem.eql(u8, args[i], "--cache") and i + 1 < args.len) {
        cache_dir = args[i + 1];
        i += 1;
      }
    }
    const header = std.fs.cwd().readFileAlloc(alloc, header_path, 64 * 1024 * 1024) catch |e| {
      std.debug.print("error: cannot read '{s}': {s}\n", .{ header_path, @errorName(e) });
      std.process.exit(1);
    };
    const res = try cppimport.importHeader(alloc, header, cache_dir);
    std.debug.print("cpp-import: {s} ({s})\n", .{ if (res.cache_hit) "cache hit" else "cache miss", res.hash });
    for (res.errors.items) |er| {
      std.debug.print("error: cpp-import: {s}\n", .{er});
    }
    if (res.errors.items.len > 0) std.process.exit(1);
    writeOut(output_path, res.bindings);
    return;
  }

  const input_path = args[1];
  var output_path: ?[]const u8 = null;
  var i: usize = 2;
  while (i < args.len) : (i += 1) {
    if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
      output_path = args[i + 1];
      i += 1;
    }
  }

  const src = std.fs.cwd().readFileAlloc(alloc, input_path, 64 * 1024 * 1024) catch |e| {
    std.debug.print("error: cannot read '{s}': {s}\n", .{ input_path, @errorName(e) });
    std.process.exit(1);
  };

  const toks = try lexer.tokenize(src, alloc);
  var p = parser.Parser.init(toks, alloc);
  var funcs = try p.parseProgram();

  var had_error = false;
  for (p.errors.items) |er| {
    std.debug.print("error: parse: {s}\n", .{er});
    had_error = true;
  }

  var checked = try sema.analyze(alloc, &funcs);
  for (checked.errors.items) |er| {
    std.debug.print("error: {s}\n", .{er});
    had_error = true;
  }

  if (had_error) std.process.exit(1);

  if (!checked.sigs.contains("main")) {
    std.debug.print("error: no 'main' function found\n", .{});
    std.process.exit(1);
  }

  const ir = try codegen.generate(alloc, funcs.items, &checked);
  writeOut(output_path, ir);
}
