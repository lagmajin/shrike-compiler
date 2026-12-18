const std = @import("std");

pub const ImportResult = struct {
  bindings: []const u8,
  cache_hit: bool,
  hash: []const u8,
  errors: std.ArrayList([]const u8),
};

const TypeRef = struct { base: []const u8, stars: usize };

const Registry = struct {
  structs: std.StringHashMap(void),
  enums: std.StringHashMap(void),
  typedefs: std.StringHashMap(TypeRef),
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
  if (std.mem.eql(u8, name, "double")) return "double";
  if (std.mem.eql(u8, name, "char")) return "char";
  if (std.mem.eql(u8, name, "void")) return "void";
  return null;
}

fn resolveTypeDepth(reg: *const Registry, base: []const u8, depth: usize) ?TypeRef {
  if (depth > 8) return null;
  if (mapType(base) != null) return .{ .base = base, .stars = 0 };
  if (reg.structs.contains(base)) return .{ .base = base, .stars = 0 };
  if (reg.enums.contains(base)) return .{ .base = "int", .stars = 0 };
  if (reg.typedefs.get(base)) |tr| {
    if (resolveTypeDepth(reg, tr.base, depth + 1)) |under| {
      return .{ .base = under.base, .stars = under.stars + tr.stars };
    }
  }
  return null;
}

fn resolveType(reg: *const Registry, base: []const u8) ?TypeRef {
  return resolveTypeDepth(reg, base, 0);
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
    if (std.ascii.isDigit(c)) {
      const start = i;
      while (i < seg.len and isIdentChar(seg[i])) i += 1;
      try toks.append(seg[start..i]);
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
    "extern", "typedef", "union", "class", "namespace",
    "using", "template", "static", "inline", "constexpr", "public",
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

fn matchWordAt(text: []const u8, i: usize, word: []const u8) bool {
  if (i + word.len > text.len) return false;
  if (!std.mem.eql(u8, text[i .. i + word.len], word)) return false;
  if (i > 0 and isIdentChar(text[i - 1])) return false;
  if (i + word.len < text.len and isIdentChar(text[i + word.len])) return false;
  return true;
}

fn skipWs(text: []const u8, i_in: usize) usize {
  var i = i_in;
  while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\r' or text[i] == '\n')) i += 1;
  return i;
}

fn readWord(text: []const u8, i_in: usize) struct { word: []const u8, next: usize } {
  var i = i_in;
  if (i >= text.len or !isIdentStart(text[i])) return .{ .word = "", .next = i };
  const start = i;
  while (i < text.len and isIdentChar(text[i])) i += 1;
  return .{ .word = text[start..i], .next = i };
}

fn parseStructDef(
  alloc: std.mem.Allocator,
  text: []const u8,
  struct_pos: usize,
  is_typedef: bool,
  struct_bindings: *std.ArrayList(u8),
  reg: *Registry,
  errors: *std.ArrayList([]const u8),
) !?usize {
  var p = skipWs(text, struct_pos + "struct".len);
  var name: []const u8 = "";
  const w = readWord(text, p);
  if (w.word.len > 0) {
    name = w.word;
    p = skipWs(text, w.next);
  }
  if (p >= text.len or text[p] != '{') return null;

  var depth: usize = 0;
  var q = p;
  while (q < text.len) : (q += 1) {
    if (text[q] == '{') {
      depth += 1;
    } else if (text[q] == '}') {
      depth -= 1;
      if (depth == 0) break;
    }
  }
  if (q >= text.len) {
    try errors.append("unterminated struct definition in header");
    return null;
  }
  const block = text[p + 1 .. q];
  var end = q + 1;
  var alias: []const u8 = "";
  if (is_typedef) {
    end = skipWs(text, end);
    const aw = readWord(text, end);
    if (aw.word.len > 0) {
      alias = aw.word;
      end = skipWs(text, aw.next);
    }
  }
  if (end < text.len and text[end] == ';') end += 1;

  const canon: []const u8 = if (name.len > 0) name else alias;
  if (canon.len == 0) {
    try errors.append("anonymous struct without typedef name is not supported");
    return end;
  }
  if (name.len > 0 and alias.len > 0 and !std.mem.eql(u8, name, alias)) {
    try reg.typedefs.put(alias, .{ .base = canon, .stars = 0 });
  }
  try reg.structs.put(canon, {});

  var field_bindings = std.ArrayList(u8).init(alloc);
  var fit = std.mem.splitScalar(u8, block, ';');
  while (fit.next()) |raw_field| {
    const fr = std.mem.trim(u8, raw_field, " \t\r\n");
    if (fr.len == 0) continue;
    if (std.mem.indexOfScalar(u8, fr, '{') != null) {
      try errors.append("nested struct definitions in fields are not supported");
      continue;
    }
    const toks = try splitTokens(alloc, fr);
    const items = toks.items;
    var idx: usize = 0;
    if (idx < items.len and std.mem.eql(u8, items[idx], "struct")) idx += 1;
    if (idx >= items.len) continue;
    const tr = resolveType(reg, items[idx]) orelse {
      try errors.append(try std.fmt.allocPrint(alloc, "unsupported C field type '{s}'", .{items[idx]}));
      continue;
    };
    var stars: usize = tr.stars;
    idx += 1;
    while (idx < items.len and std.mem.eql(u8, items[idx], "*")) : (idx += 1) stars += 1;
    if (stars > 1) {
      try errors.append("multi-level pointer struct fields are not supported");
      continue;
    }
    if (idx >= items.len or !isIdentStart(items[idx][0])) {
      try errors.append("expected struct field name");
      continue;
    }
    const fname = items[idx];
    idx += 1;
    var arr_len: usize = 0;
    if (idx + 2 < items.len and std.mem.eql(u8, items[idx], "[") and std.mem.eql(u8, items[idx + 2], "]")) {
      arr_len = std.fmt.parseInt(usize, items[idx + 1], 10) catch blk: {
        try errors.append("unsupported array length in struct field");
        break :blk 0;
      };
      idx += 3;
    }
    if (idx != items.len) {
      try errors.append("unsupported struct field syntax");
      continue;
    }
    const base_ty = try shrikeType(alloc, tr.base, stars);
    var fty: []const u8 = base_ty;
    if (arr_len > 0) {
      fty = try std.fmt.allocPrint(alloc, "[{d}]{s}", .{ arr_len, base_ty });
    }
    try field_bindings.writer().print("  {s}: {s};\n", .{ fname, fty });
  }

  try struct_bindings.writer().print("struct {s} {{\n{s}}};\n", .{ canon, field_bindings.items });
  return end;
}

fn parseEnumDef(
  alloc: std.mem.Allocator,
  text: []const u8,
  enum_pos: usize,
  is_typedef: bool,
  type_bindings: *std.ArrayList(u8),
  reg: *Registry,
  errors: *std.ArrayList([]const u8),
) !?usize {
  var p = skipWs(text, enum_pos + "enum".len);
  var name: []const u8 = "";
  const w = readWord(text, p);
  if (w.word.len > 0) {
    name = w.word;
    p = skipWs(text, w.next);
  }
  if (p >= text.len or text[p] != '{') return null;
  var q = p + 1;
  while (q < text.len and text[q] != '}') q += 1;
  if (q >= text.len) {
    try errors.append("unterminated enum definition in header");
    return null;
  }
  const block = text[p + 1 .. q];
  var end = q + 1;
  var alias: []const u8 = "";
  if (is_typedef) {
    end = skipWs(text, end);
    const aw = readWord(text, end);
    if (aw.word.len > 0) {
      alias = aw.word;
      end = skipWs(text, aw.next);
    }
  }
  if (end < text.len and text[end] == ';') end += 1;

  const canon: []const u8 = if (name.len > 0) name else alias;
  if (canon.len == 0) {
    try errors.append("anonymous enum without typedef name is not supported");
    return end;
  }
  try reg.enums.put(canon, {});
  if (alias.len > 0) try reg.enums.put(alias, {});

  var out = std.ArrayList(u8).init(alloc);
  try out.writer().print("enum {s} {{\n", .{canon});
  var next_val: i64 = 0;
  var it = std.mem.splitScalar(u8, block, ',');
  while (it.next()) |raw| {
    const fr = std.mem.trim(u8, raw, " \t\r\n");
    if (fr.len == 0) continue;
    const toks = try splitTokens(alloc, fr);
    const items = toks.items;
    if (items.len == 0) continue;
    const iname = items[0];
    if (!isIdentStart(iname[0])) {
      try errors.append("unsupported enum entry in header");
      continue;
    }
    var val = next_val;
    if (items.len >= 3 and std.mem.eql(u8, items[1], "=")) {
      var neg = false;
      var k: usize = 2;
      if (k < items.len and std.mem.eql(u8, items[k], "-")) {
        neg = true;
        k += 1;
      }
      if (k < items.len) {
        const lit = items[k];
        const base: u8 = if (lit.len > 2 and lit[0] == '0' and (lit[1] == 'x' or lit[1] == 'X')) 16 else 10;
        const numtxt = if (base == 16) lit[2..] else lit;
        const parsed = std.fmt.parseInt(i64, numtxt, base) catch blk: {
          try errors.append("unsupported enum value expression in header");
          break :blk 0;
        };
        val = if (neg) -parsed else parsed;
      }
      if (k + 1 < items.len) {
        try errors.append("unsupported enum value expression in header");
        continue;
      }
    } else if (items.len != 1) {
      try errors.append("unsupported enum entry syntax in header");
      continue;
    }
    try out.writer().print("  {s} = {d},\n", .{ iname, val });
    next_val = val + 1;
  }
  try out.appendSlice("};\n");
  try type_bindings.appendSlice(out.items);
  return end;
}

fn extractStructs(
  alloc: std.mem.Allocator,
  text: []const u8,
  struct_bindings: *std.ArrayList(u8),
  cleaned: *std.ArrayList(u8),
  reg: *Registry,
  errors: *std.ArrayList([]const u8),
) !void {
  var i: usize = 0;
  while (i < text.len) {
    if (matchWordAt(text, i, "typedef")) {
      const j = skipWs(text, i + "typedef".len);
      if (matchWordAt(text, j, "struct")) {
        if (try parseStructDef(alloc, text, j, true, struct_bindings, reg, errors)) |end_pos| {
          var k = i;
          while (k < end_pos) : (k += 1) try cleaned.append(' ');
          i = end_pos;
          continue;
        }
      }
    }
    if (matchWordAt(text, i, "struct")) {
      if (try parseStructDef(alloc, text, i, false, struct_bindings, reg, errors)) |end_pos| {
        var k = i;
        while (k < end_pos) : (k += 1) try cleaned.append(' ');
        i = end_pos;
        continue;
      }
    }
    if (matchWordAt(text, i, "typedef")) {
      const j = skipWs(text, i + "typedef".len);
      if (matchWordAt(text, j, "enum")) {
        if (try parseEnumDef(alloc, text, j, true, struct_bindings, reg, errors)) |end_pos| {
          var k = i;
          while (k < end_pos) : (k += 1) try cleaned.append(' ');
          i = end_pos;
          continue;
        }
      }
    }
    if (matchWordAt(text, i, "enum")) {
      if (try parseEnumDef(alloc, text, i, false, struct_bindings, reg, errors)) |end_pos| {
        var k = i;
        while (k < end_pos) : (k += 1) try cleaned.append(' ');
        i = end_pos;
        continue;
      }
    }
    try cleaned.append(text[i]);
    i += 1;
  }
}

fn extractTypedefs(
  alloc: std.mem.Allocator,
  text: []const u8,
  reg: *Registry,
  errors: *std.ArrayList([]const u8),
) !void {
  var it = std.mem.splitScalar(u8, text, ';');
  while (it.next()) |raw| {
    const seg = std.mem.trim(u8, raw, " \t\r\n");
    if (seg.len == 0) continue;
    if (!matchWordAt(seg, 0, "typedef")) continue;
    const toks = try splitTokens(alloc, seg);
    const items = toks.items;
    if (items.len < 3) continue;
    var idx: usize = 1;
    if (idx < items.len and std.mem.eql(u8, items[idx], "struct")) idx += 1;
    if (idx >= items.len) continue;
    const alias = items[items.len - 1];
    if (alias.len == 0 or !isIdentStart(alias[0])) continue;
    if (idx == items.len - 1) continue;
    const base_tok = items[idx];
    const tr = resolveType(reg, base_tok) orelse continue;
    var stars = tr.stars;
    var k = idx + 1;
    var bad = false;
    while (k + 1 < items.len) : (k += 1) {
      if (std.mem.eql(u8, items[k], "*")) {
        stars += 1;
      } else {
        bad = true;
        break;
      }
    }
    if (bad) continue;
    if (stars > 1) {
      try errors.append("multi-level pointer typedefs are not supported");
      continue;
    }
    if (std.mem.eql(u8, alias, base_tok)) continue;
    try reg.typedefs.put(alias, .{ .base = tr.base, .stars = stars });
  }
}

fn parseDecl(
  alloc: std.mem.Allocator,
  seg: []const u8,
  bindings: *std.ArrayList(u8),
  errors: *std.ArrayList([]const u8),
  reg: *const Registry,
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
  if (idx < items.len and (std.mem.eql(u8, items[idx], "struct") or std.mem.eql(u8, items[idx], "enum"))) idx += 1;
  if (idx >= items.len) return;
  const retTr = resolveType(reg, items[idx]) orelse {
    try errors.append(try std.fmt.allocPrint(alloc, "unsupported C return type '{s}'", .{items[idx]}));
    return;
  };
  idx += 1;
  var retStars: usize = retTr.stars;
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
    var it = items[idx];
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
    if (std.mem.eql(u8, it, "struct") or std.mem.eql(u8, it, "enum")) {
      idx += 1;
      if (idx >= items.len) {
        try errors.append("expected struct/enum name in parameter");
        return;
      }
      it = items[idx];
    }
    const pTr = resolveType(reg, it) orelse {
      try errors.append(try std.fmt.allocPrint(alloc, "unsupported C parameter type '{s}'", .{it}));
      return;
    };
    idx += 1;
    var pstars: usize = pTr.stars;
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
    // C array parameter decays to a pointer.
    if (idx + 2 < items.len and std.mem.eql(u8, items[idx], "[") and std.mem.eql(u8, items[idx + 2], "]")) {
      pstars += 1;
      idx += 3;
      if (pstars > 1) {
        try errors.append("multi-level pointer parameters are not supported");
        return;
      }
    }
    if (std.mem.eql(u8, pTr.base, "void") and pstars == 0 and pname.len == 0) continue;
    try params.append(.{ .base = pTr.base, .stars = pstars, .name = pname });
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
  const retStr = try shrikeType(alloc, retTr.base, retStars);
  try lw.print(") -> {s};\n", .{retStr});
  try bindings.appendSlice(line.items);
}

pub fn importHeader(
  alloc: std.mem.Allocator,
  header_text: []const u8,
  cache_dir: []const u8,
) !ImportResult {
  const version = "shrike-cppimport-v6";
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
  var struct_bindings = std.ArrayList(u8).init(alloc);
  var cleaned = std.ArrayList(u8).init(alloc);
  var reg = Registry{
    .structs = std.StringHashMap(void).init(alloc),
    .enums = std.StringHashMap(void).init(alloc),
    .typedefs = std.StringHashMap(TypeRef).init(alloc),
  };
  try extractStructs(alloc, stripped, &struct_bindings, &cleaned, &reg, &errors);
  try extractTypedefs(alloc, cleaned.items, &reg, &errors);

  var fn_bindings = std.ArrayList(u8).init(alloc);
  var seg = std.ArrayList(u8).init(alloc);
  const clean_text = cleaned.items;
  var i: usize = 0;
  while (i <= clean_text.len) : (i += 1) {
    const c: u8 = if (i < clean_text.len) clean_text[i] else ';';
    if (c == ';' or c == '{' or c == '}') {
      try parseDecl(alloc, seg.items, &fn_bindings, &errors, &reg);
      seg.clearRetainingCapacity();
    } else {
      try seg.append(c);
    }
  }

  var bindings = std.ArrayList(u8).init(alloc);
  try bindings.appendSlice(struct_bindings.items);
  try bindings.appendSlice(fn_bindings.items);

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
