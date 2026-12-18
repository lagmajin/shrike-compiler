const std = @import("std");

pub const ImportResult = struct {
  bindings: []const u8,
  cache_hit: bool,
  hash: []const u8,
  errors: std.ArrayList([]const u8),
};

fn isIdentStart(c: u8) bool {
  return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
}

fn isIdentChar(c: u8) bool {
  return isIdentStart(c) or (c >= '0' and c <= '9');
}

fn mapType(name: []const u8) ?[]const u8 {
  if (std.mem.eql(u8, name, "int")) return "int";
  if (std.mem.eql(u8, name, "float")) return "float";
  if (std.mem.eql(u8, name, "char")) return "char";
  if (std.mem.eql(u8, name, "void")) return "void";
  return null;
}

fn stripComments(alloc: std.mem.Allocator, src: []const u8) ![]u8 {
  var out = std.ArrayList(u8).init(alloc);
  var i: usize = 0;
  while (i < src.len) {
    if (i + 1 < src.len and src[i] == '/' and src[i + 1] == '/') {
      while (i < src.len and src[i] != '\n') i += 1;
      continue;
    }
    if (i + 1 < src.len and src[i] == '/' and src[i + 1] == '*') {
      i += 2;
      while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) i += 1;
      i += 2;
      continue;
    }
    try out.append(src[i]);
    i += 1;
  }
  return out.toOwnedSlice();
}

fn stripDirectives(alloc: std.mem.Allocator, src: []const u8) ![]u8 {
  var out = std.ArrayList(u8).init(alloc);
  var it = std.mem.splitScalar(u8, src, '\n');
  while (it.next()) |line| {
    const tr = std.mem.trim(u8, line, " \t\r");
    if (tr.len > 0 and tr[0] == '#') continue;
    try out.appendSlice(line);
    try out.append('\n');
  }
  return out.toOwnedSlice();
}

fn splitTokens(alloc: std.mem.Allocator, seg: []const u8) !std.ArrayList([]const u8) {
  var toks = std.ArrayList([]const u8).init(alloc);
  var i: usize = 0;
  while (i < seg.len) {
    const c = seg[i];
    if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
      i += 1;
      continue;
    }
    if (c == '(' or c == ')' or c == ',' or c == '*' or c == '&') {
      try toks.append(seg[i .. i + 1]);
      i += 1;
      continue;
    }
    if (isIdentStart(c)) {
      const start = i;
      while (i < seg.len and isIdentChar(seg[i])) i += 1;
      const word = seg[start..i];
      if (std.mem.eql(u8, word, "const") or std.mem.eql(u8, word, "volatile") or std.mem.eql(u8, word, "restrict")) continue;
      try toks.append(word);
      continue;
    }
    try toks.append(seg[i .. i + 1]);
    i += 1;
  }
  return toks;
}

fn isSkippableDecl(items: []const []const u8) bool {
  if (items.len == 0) return true;
  const first = items[0];
  const skips = [_][]const u8{
    "extern", "typedef", "struct", "union", "enum", "class", "namespace",
    "using", "template", "static", "inline", "const", "constexpr", "public",
    "private", "protected", "virtual", "return", "if", "for", "while",
  };
  for (skips) |s| {
    if (std.mem.eql(u8, first, s)) return true;
  }
  return false;
}

fn shrikeType(alloc: std.mem.Allocator, base: []const u8, stars: usize) ![]const u8 {
  if (stars == 0) return base;
  var out = std.ArrayList(u8).init(alloc);
  var k: usize = 0;
  while (k < stars) : (k += 1) try out.append('*');
  try out.appendSlice(base);
  return out.toOwnedSlice();
}

fn parseDecl(
  alloc: std.mem.Allocator,
  seg: []const u8,
  bindings: *std.ArrayList(u8),
  errors: *std.ArrayList([]const u8),
) !void {
  const trimmed = std.mem.trim(u8, seg, " \t\r\n");
  if (trimmed.len == 0) return;
  if (trimmed[0] == '#') return;
  if (std.mem.indexOfScalar(u8, trimmed, '"') != null) return;
  if (std.mem.indexOfScalar(u8, trimmed, '(') == null) return;
  if (std.mem.indexOfScalar(u8, trimmed, ')') == null) return;

  const toks = try splitTokens(alloc, trimmed);
  const items = toks.items;
  if (items.len < 4) return;
  if (isSkippableDecl(items)) return;

  var idx: usize = 0;
  const retBase = mapType(items[idx]) orelse {
    try errors.append(try std.fmt.allocPrint(alloc, "unsupported C return type '{s}'", .{items[idx]}));
    return;
  };
  idx += 1;
  var retStars: usize = 0;
  while (idx < items.len and std.mem.eql(u8, items[idx], "*")) : (idx += 1) retStars += 1;
  if (retStars > 1) {
    try errors.append("multi-level pointer return types are not supported");
    return;
  }
  if (idx >= items.len or !isIdentStart(items[idx][0])) return;
  const fname = items[idx];
  idx += 1;
  if (idx >= items.len or !std.mem.eql(u8, items[idx], "(")) return;
  idx += 1;

  const P = struct { base: []const u8, stars: usize, name: []const u8 };
  var params = std.ArrayList(P).init(alloc);

  while (idx < items.len) {
    const it = items[idx];
    if (std.mem.eql(u8, it, ")")) {
      idx += 1;
      break;
    }
    if (std.mem.eql(u8, it, "(")) {
      try errors.append("nested parentheses in header declaration are not supported");
      return;
    }
    if (std.mem.eql(u8, it, ",")) {
      idx += 1;
      continue;
    }
    if (std.mem.eql(u8, it, "&")) {
      try errors.append("reference parameters are not supported in prototype");
      return;
    }
    if (std.mem.eql(u8, it, "*")) {
      try errors.append("unexpected '*' in parameter");
      return;
    }
    const pbase = mapType(it) orelse {
      try errors.append(try std.fmt.allocPrint(alloc, "unsupported C parameter type '{s}'", .{it}));
      return;
    };
    idx += 1;
    var pstars: usize = 0;
    while (idx < items.len and std.mem.eql(u8, items[idx], "*")) : (idx += 1) pstars += 1;
    if (idx < items.len and std.mem.eql(u8, items[idx], "&")) {
      try errors.append("reference parameters are not supported in prototype");
      return;
    }
    if (pstars > 1) {
      try errors.append("multi-level pointer parameters are not supported");
      return;
    }
    var pname: []const u8 = "";
    if (idx < items.len and isIdentStart(items[idx][0])) {
      pname = items[idx];
      idx += 1;
    }
    if (std.mem.eql(u8, pbase, "void") and pstars == 0 and pname.len == 0) continue;
    try params.append(.{ .base = pbase, .stars = pstars, .name = pname });
  }
  if (idx < items.len) return;

  var line = std.ArrayList(u8).init(alloc);
  const lw = line.writer();
  try lw.print("extern fn {s}(", .{fname});
  for (params.items, 0..) |p, pi| {
    if (pi > 0) try line.appendSlice(", ");
    const pty = try shrikeType(alloc, p.base, p.stars);
    var name_buf: [16]u8 = undefined;
    const pname = if (p.name.len > 0) p.name else try std.fmt.bufPrint(&name_buf, "a{d}", .{pi});
    try lw.print("{s}: {s}", .{ pname, pty });
  }
  const retStr = try shrikeType(alloc, retBase, retStars);
  try lw.print(") -> {s};\n", .{retStr});
  try bindings.appendSlice(line.items);
}

pub fn importHeader(
  alloc: std.mem.Allocator,
  header_text: []const u8,
  cache_dir: []const u8,
) !ImportResult {
  const version = "shrike-cppimport-v2";
  var hasher = std.crypto.hash.sha2.Sha256.init(.{});
  hasher.update(version);
  hasher.update(header_text);
  var digest: [32]u8 = undefined;
  hasher.final(&digest);
  const hex_arr = std.fmt.bytesToHex(digest, .lower);
  const hash = try alloc.dupe(u8, &hex_arr);

  std.fs.cwd().makePath(cache_dir) catch {};
  const cache_path = try std.fmt.allocPrint(alloc, "{s}/{s}.bind", .{ cache_dir, hash });

  if (std.fs.cwd().readFileAlloc(alloc, cache_path, 16 * 1024 * 1024)) |cached| {
    return .{
      .bindings = cached,
      .cache_hit = true,
      .hash = hash,
      .errors = std.ArrayList([]const u8).init(alloc),
    };
  } else |_| {}

  const stripped = try stripDirectives(alloc, try stripComments(alloc, header_text));
  var errors = std.ArrayList([]const u8).init(alloc);
  var bindings = std.ArrayList(u8).init(alloc);
  var seg = std.ArrayList(u8).init(alloc);

  var i: usize = 0;
  while (i <= stripped.len) : (i += 1) {
    const c: u8 = if (i < stripped.len) stripped[i] else ';';
    if (c == ';' or c == '{' or c == '}') {
      try parseDecl(alloc, seg.items, &bindings, &errors);
      seg.clearRetainingCapacity();
    } else {
      try seg.append(c);
    }
  }

  if (errors.items.len == 0) {
    if (std.fs.cwd().createFile(cache_path, .{})) |f| {
      f.writeAll(bindings.items) catch {};
      f.close();
    } else |_| {}
  }

  return .{
    .bindings = try bindings.toOwnedSlice(),
    .cache_hit = false,
    .hash = hash,
    .errors = errors,
  };
}
