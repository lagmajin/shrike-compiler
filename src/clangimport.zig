const std = @import("std");
const cppimport = @import("cppimport.zig");

const RawParam = struct { name: []const u8, raw: []const u8 };
const RawField = struct { name: []const u8, raw: []const u8 };
const EnumItem = struct { name: []const u8, value: ?i64 };
const ConvField = struct { name: []const u8, ty: []const u8 };
const ConvParam = struct { name: []const u8, ty: []const u8 };
const FnOut = struct { name: []const u8, ret: []const u8, params: std.ArrayList(ConvParam) };
const MarkItem = struct { is_enum: bool, name: []const u8 };

const RecordInfo = struct {
  name: []const u8,
  complete: bool,
  is_union: bool = false,
  in_header: bool = false,
  fields: std.ArrayList(RawField),
};

const EnumInfo = struct {
  name: []const u8,
  in_header: bool = false,
  items: std.ArrayList(EnumItem),
};

const FuncInfo = struct {
  name: []const u8,
  ret_raw: []const u8,
  params: std.ArrayList(RawParam),
  variadic: bool,
  is_static: bool,
  in_header: bool,
};

const TypeOrder = struct {
  is_enum: bool,
  name: []const u8,
};

const Ctx = struct {
  alloc: std.mem.Allocator,
  errors: std.ArrayList([]const u8),
  typedefs: std.StringHashMap([]const u8),
  records: std.StringHashMap(RecordInfo),
  enums: std.StringHashMap(EnumInfo),
  type_order: std.ArrayList(TypeOrder),
  funcs: std.ArrayList(FuncInfo),
  deps: std.StringHashMap(void),
  header_abs: []const u8,
  last_file: []const u8 = "",
  last_is_header: bool = false,
  current_class: []const u8 = "",
  current_access: []const u8 = "public",
  in_template: bool = false,
  marked_structs: std.StringHashMap(void),
  marked_enums: std.StringHashMap(void),
  mark_queue: std.ArrayList(MarkItem),
  conv_fields: std.StringHashMap([]ConvField),
  fn_outs: std.ArrayList(FnOut),

  fn markType(self: *Ctx, is_enum: bool, name: []const u8) void {
    if (name.len == 0) return;
    const map = if (is_enum) &self.marked_enums else &self.marked_structs;
    if (map.contains(name)) return;
    map.put(name, {}) catch return;
    self.mark_queue.append(.{ .is_enum = is_enum, .name = name }) catch {};
  }

  fn err(self: *Ctx, msg: []const u8) void {
    self.errors.append(msg) catch {};
  }
  fn errFmt(self: *Ctx, comptime fmt: []const u8, args: anytype) void {
    const s = std.fmt.allocPrint(self.alloc, fmt, args) catch return;
    self.errors.append(s) catch {};
  }
  fn recordDep(self: *Ctx, path: []const u8) void {
    if (path.len == 0) return;
    const resolved = std.fs.cwd().realpathAlloc(self.alloc, path) catch path;
    self.deps.put(resolved, {}) catch {};
  }
};

fn getStr(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
  const v = obj.get(key) orelse return null;
  return switch (v) {
    .string => |s| s,
    else => null,
  };
}

fn getObj(obj: std.json.ObjectMap, key: []const u8) ?std.json.ObjectMap {
  const v = obj.get(key) orelse return null;
  return switch (v) {
    .object => |o| o,
    else => null,
  };
}

fn getArr(obj: std.json.ObjectMap, key: []const u8) ?[]std.json.Value {
  const v = obj.get(key) orelse return null;
  return switch (v) {
    .array => |a| a.items,
    else => null,
  };
}

fn getBool(obj: std.json.ObjectMap, key: []const u8) bool {
  const v = obj.get(key) orelse return false;
  return switch (v) {
    .bool => |b| b,
    else => false,
  };
}

fn lowerCopy(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
  const out = try alloc.alloc(u8, s.len);
  for (s, 0..) |c, i| {
    out[i] = if (c == '\\') '/' else std.ascii.toLower(c);
  }
  return out;
}

fn samePath(alloc: std.mem.Allocator, a: []const u8, b: []const u8) bool {
  const ra = std.fs.cwd().realpathAlloc(alloc, a) catch a;
  const rb = std.fs.cwd().realpathAlloc(alloc, b) catch b;
  const la = lowerCopy(alloc, ra) catch return false;
  const lb = lowerCopy(alloc, rb) catch return false;
  return std.mem.eql(u8, la, lb);
}

fn qualifyType(raw_in: []const u8) []const u8 {
  return std.mem.trim(u8, raw_in, " \t\r\n");
}

fn stripQualifiers(raw_in: []const u8) []const u8 {
  var s = qualifyType(raw_in);
  while (true) {
    if (std.mem.startsWith(u8, s, "const ")) {
      s = std.mem.trimLeft(u8, s[6..], " ");
      continue;
    }
    if (std.mem.startsWith(u8, s, "volatile ")) {
      s = std.mem.trimLeft(u8, s[9..], " ");
      continue;
    }
    if (std.mem.startsWith(u8, s, "restrict ")) {
      s = std.mem.trimLeft(u8, s[9..], " ");
      continue;
    }
    break;
  }
  while (true) {
    if (std.mem.endsWith(u8, s, " const")) {
      s = std.mem.trimRight(u8, s[0 .. s.len - 6], " ");
      continue;
    }
    if (std.mem.endsWith(u8, s, " volatile")) {
      s = std.mem.trimRight(u8, s[0 .. s.len - 9], " ");
      continue;
    }
    break;
  }
  return s;
}

fn convertType(ctx: *Ctx, raw_in: []const u8, depth: usize) !?[]const u8 {
  if (depth > 12) {
    ctx.err("typedef resolution too deep (cycle?)");
    return null;
  }
  var s = stripQualifiers(raw_in);
  if (s.len == 0) return null;

  // Function pointer / function declarator types lower to an opaque callback pointer
  // (*void) at the C ABI boundary. Shrike does not model call signatures as first-class
  // types and never calls through the pointer itself; the C side keeps the real prototype
  // and performs the call, while Shrike passes function addresses (&name) and null.
  if (std.mem.indexOfScalar(u8, s, '(') != null) {
    return "*void";
  }

  // Array types: clang prints e.g. "int[4]" or "struct FmVec[2]"
  if (s.len > 0 and s[s.len - 1] == ']') {
    const lb = std.mem.lastIndexOfScalar(u8, s, '[') orelse {
      ctx.errFmt("unsupported C type '{s}'", .{raw_in});
      return null;
    };
    const len_txt = std.mem.trim(u8, s[lb + 1 .. s.len - 1], " ");
    const n = std.fmt.parseInt(usize, len_txt, 10) catch {
      ctx.errFmt("unsupported array type '{s}'", .{raw_in});
      return null;
    };
    const base_raw = std.mem.trim(u8, s[0..lb], " ");
    if (std.mem.indexOfScalar(u8, base_raw, '[') != null) {
      ctx.err("nested array types are not supported");
      return null;
    }
    const base = try convertType(ctx, base_raw, depth + 1) orelse return null;
    return try std.fmt.allocPrint(ctx.alloc, "[{d}]{s}", .{ n, base });
  }

  // Pointer suffix.
  var stars: usize = 0;
  while (s.len > 0 and s[s.len - 1] == '*') {
    stars += 1;
    s = std.mem.trimRight(u8, s[0 .. s.len - 1], " ");
  }
  s = stripQualifiers(s);

  var base: []const u8 = undefined;
  if (std.mem.startsWith(u8, s, "struct ")) {
    base = try ctx.alloc.dupe(u8, std.mem.trim(u8, s[7..], " "));
    ctx.markType(false, base);
  } else if (std.mem.startsWith(u8, s, "union ")) {
    ctx.errFmt("union types are not supported: '{s}'", .{raw_in});
    return null;
  } else if (std.mem.startsWith(u8, s, "enum ")) {
    const ename = std.mem.trim(u8, s[5..], " ");
    ctx.markType(true, ename);
    base = "int";
  } else if (ctx.typedefs.get(s)) |td_raw| {
    const converted = try convertType(ctx, td_raw, depth + 1) orelse return null;
    base = converted;
  } else if (ctx.records.contains(s)) {
    base = try ctx.alloc.dupe(u8, s);
    ctx.markType(false, base);
  } else if (std.mem.eql(u8, s, "int") or std.mem.eql(u8, s, "signed int") or
    std.mem.eql(u8, s, "signed") or std.mem.eql(u8, s, "long"))
  {
    base = "int";
  } else if (std.mem.eql(u8, s, "long long") or std.mem.eql(u8, s, "__int64")) {
    base = "int64";
  } else if (std.mem.eql(u8, s, "unsigned int") or std.mem.eql(u8, s, "unsigned") or
    std.mem.eql(u8, s, "unsigned long"))
  {
    base = "uint";
  } else if (std.mem.eql(u8, s, "unsigned long long") or std.mem.eql(u8, s, "unsigned __int64")) {
    base = "uint64";
  } else if (std.mem.eql(u8, s, "float")) {
    base = "float";
  } else if (std.mem.eql(u8, s, "char") or std.mem.eql(u8, s, "signed char") or
    std.mem.eql(u8, s, "unsigned char"))
  {
    base = "char";
  } else if (std.mem.eql(u8, s, "short") or std.mem.eql(u8, s, "signed short") or
    std.mem.eql(u8, s, "short int") or std.mem.eql(u8, s, "signed short int"))
  {
    base = "short";
  } else if (std.mem.eql(u8, s, "unsigned short") or std.mem.eql(u8, s, "unsigned short int")) {
    base = "ushort";
  } else if (std.mem.eql(u8, s, "void")) {
    base = "void";
  } else if (std.mem.eql(u8, s, "double")) {
    base = "double";
  } else if (std.mem.eql(u8, s, "long double")) {
    ctx.err("C 'long double' is not supported");
    return null;
  } else {
    ctx.errFmt("unsupported C type '{s}'", .{raw_in});
    return null;
  }

  if (stars == 0) return base;
  var cur = base;
  var k: usize = 0;
  while (k < stars) : (k += 1) {
    if (cur.len > 0 and cur[0] == '[') {
      ctx.errFmt("pointer to array type is not supported: '{s}'", .{raw_in});
      return null;
    }
    cur = try std.fmt.allocPrint(ctx.alloc, "*{s}", .{cur});
  }
  return cur;
}

fn collectFunc(ctx: *Ctx, obj: std.json.ObjectMap) !void {
  const name = getStr(obj, "name") orelse return;
  if (name.len == 0 or std.mem.startsWith(u8, name, "__")) return;
  const is_static = if (getStr(obj, "storageClass")) |sc| std.mem.eql(u8, sc, "static") else false;
  if (is_static) return;

  if (!ctx.last_is_header) return;

  const type_obj = getObj(obj, "type") orelse return;
  const qual = getStr(type_obj, "qualType") orelse return;
  const variadic = std.mem.indexOf(u8, qual, "...") != null;

  var ret_raw: []const u8 = "";
  if (std.mem.indexOfScalar(u8, qual, '(')) |lp| {
    ret_raw = std.mem.trim(u8, qual[0..lp], " ");
  } else {
    ret_raw = qual;
  }

  var params = std.ArrayList(RawParam).init(ctx.alloc);
  if (getArr(obj, "inner")) |inner| {
    for (inner) |child| {
      switch (child) {
        .object => |cobj| {
          const kind = getStr(cobj, "kind") orelse continue;
          if (!std.mem.eql(u8, kind, "ParmVarDecl")) continue;
          const pname = getStr(cobj, "name") orelse "";
          var praw: []const u8 = "";
          if (getObj(cobj, "type")) |t| {
            praw = getStr(t, "qualType") orelse "";
          }
          try params.append(.{ .name = pname, .raw = praw });
        },
        else => {},
      }
    }
  }
  try ctx.funcs.append(.{
    .name = name,
    .ret_raw = ret_raw,
    .params = params,
    .variadic = variadic,
    .is_static = is_static,
    .in_header = ctx.last_is_header,
  });
}

fn collectDecl(ctx: *Ctx, node: std.json.Value) anyerror!void {
  switch (node) {
    .object => |obj| {
      if (getObj(obj, "loc")) |loc| {
        if (getStr(loc, "file")) |f| {
          ctx.recordDep(f);
          ctx.last_file = f;
          ctx.last_is_header = samePath(ctx.alloc, f, ctx.header_abs);
        }
      }
      const kind = getStr(obj, "kind") orelse return;
      if (std.mem.eql(u8, kind, "TranslationUnitDecl") or std.mem.eql(u8, kind, "LinkageSpecDecl") or
        std.mem.eql(u8, kind, "NamespaceDecl"))
      {
        if (getArr(obj, "inner")) |inner| {
          for (inner) |child| try collectDecl(ctx, child);
        }
        return;
      }
      if (std.mem.eql(u8, kind, "ClassTemplateDecl")) {
        const saved_template = ctx.in_template;
        ctx.in_template = true;
        if (getArr(obj, "inner")) |inner| {
          for (inner) |child| try collectDecl(ctx, child);
        }
        ctx.in_template = saved_template;
        return;
      }
      if (std.mem.eql(u8, kind, "CXXRecordDecl")) {
        if (ctx.in_template) return;
        const name = getStr(obj, "name") orelse return;
        if (name.len == 0 or std.mem.startsWith(u8, name, "__")) return;
        const is_implicit = getBool(obj, "isImplicit");
        if (is_implicit) return;
        const tag = if (getStr(obj, "tagUsed")) |t| t else "class";
        const complete = getBool(obj, "completeDefinition");
        const saved_class = ctx.current_class;
        const saved_access = ctx.current_access;
        ctx.current_class = name;
        ctx.current_access = if (std.mem.eql(u8, tag, "struct")) "public" else "private";
        const gop = try ctx.records.getOrPut(name);
        if (!gop.found_existing) {
          gop.value_ptr.* = .{
            .name = name,
            .complete = complete,
            .is_union = false,
            .in_header = ctx.last_is_header,
            .fields = std.ArrayList(RawField).init(ctx.alloc),
          };
          try ctx.type_order.append(.{ .is_enum = false, .name = name });
        } else if (complete and !gop.value_ptr.complete) {
          gop.value_ptr.complete = complete;
          gop.value_ptr.in_header = gop.value_ptr.in_header or ctx.last_is_header;
        }
        if (getArr(obj, "inner")) |inner| {
          for (inner) |child| try collectDecl(ctx, child);
        }
        ctx.current_class = saved_class;
        ctx.current_access = saved_access;
        return;
      }
      if (std.mem.eql(u8, kind, "AccessSpecDecl")) {
        if (getStr(obj, "access")) |a| ctx.current_access = a;
        return;
      }
      if (std.mem.eql(u8, kind, "CXXMethodDecl")) {
        if (ctx.in_template) return;
        if (ctx.current_class.len == 0) return;
        if (!std.mem.eql(u8, ctx.current_access, "public")) return;
        const is_implicit = getBool(obj, "isImplicit");
        if (is_implicit) return;
        const is_static = if (getStr(obj, "storageClass")) |sc| std.mem.eql(u8, sc, "static") else false;
        const is_ctor = std.mem.eql(u8, kind, "CXXConstructorDecl");
        const is_dtor = std.mem.eql(u8, kind, "CXXDestructorDecl");
        var method_name: []const u8 = getStr(obj, "name") orelse "";
        if (method_name.len == 0) return;
        if (is_ctor) method_name = "ctor";
        if (is_dtor) method_name = "dtor";
        const type_obj = getObj(obj, "type") orelse return;
        const qual = getStr(type_obj, "qualType") orelse return;
        const variadic = std.mem.indexOf(u8, qual, "...") != null;
        var ret_raw: []const u8 = "";
        if (std.mem.indexOfScalar(u8, qual, '(')) |lp| {
          ret_raw = std.mem.trim(u8, qual[0..lp], " ");
        } else {
          ret_raw = qual;
        }
        if (is_ctor or is_dtor) ret_raw = "void";
        var params = std.ArrayList(RawParam).init(ctx.alloc);
        if (getArr(obj, "inner")) |inner| {
          for (inner) |child| {
            switch (child) {
              .object => |cobj| {
                const ck = getStr(cobj, "kind") orelse continue;
                if (!std.mem.eql(u8, ck, "ParmVarDecl")) continue;
                const pname = getStr(cobj, "name") orelse "";
                var praw: []const u8 = "";
                if (getObj(cobj, "type")) |t| {
                  praw = getStr(t, "qualType") orelse "";
                }
                try params.append(.{ .name = pname, .raw = praw });
              },
              else => {},
            }
          }
        }
        if (!is_static) {
          const self_param = RawParam{ .name = "self", .raw = try std.fmt.allocPrint(ctx.alloc, "{s} *", .{ctx.current_class}) };
          var new_params = std.ArrayList(RawParam).init(ctx.alloc);
          try new_params.append(self_param);
          for (params.items) |p| try new_params.append(p);
          params = new_params;
        }
        const flat_name = try std.fmt.allocPrint(ctx.alloc, "{s}_{s}", .{ ctx.current_class, method_name });
        try ctx.funcs.append(.{
          .name = flat_name,
          .ret_raw = ret_raw,
          .params = params,
          .variadic = variadic,
          .is_static = is_static,
          .in_header = ctx.last_is_header,
        });
        return;
      }
      if (std.mem.eql(u8, kind, "TypedefDecl")) {
        const name = getStr(obj, "name") orelse return;
        if (name.len == 0 or std.mem.startsWith(u8, name, "__")) return;
        const t = getObj(obj, "type") orelse return;
        const raw = getStr(t, "qualType") orelse return;
        try ctx.typedefs.put(name, raw);
        return;
      }
      if (std.mem.eql(u8, kind, "RecordDecl")) {
        const name = getStr(obj, "name") orelse return;
        if (name.len == 0 or std.mem.startsWith(u8, name, "__")) return;
        const is_union = if (getStr(obj, "tagUsed")) |tg| std.mem.eql(u8, tg, "union") else false;
        const complete = getBool(obj, "completeDefinition");
        var fields = std.ArrayList(RawField).init(ctx.alloc);
        if (getArr(obj, "inner")) |inner| {
          for (inner) |child| {
            switch (child) {
              .object => |cobj| {
                const ck = getStr(cobj, "kind") orelse continue;
                if (!std.mem.eql(u8, ck, "FieldDecl")) continue;
                const fname = getStr(cobj, "name") orelse "";
                if (fname.len == 0) continue;
                var fraw: []const u8 = "";
                if (getObj(cobj, "type")) |t| {
                  fraw = getStr(t, "qualType") orelse "";
                }
                try fields.append(.{ .name = fname, .raw = fraw });
              },
              else => {},
            }
          }
        }
        const gop = try ctx.records.getOrPut(name);
        if (!gop.found_existing) {
          gop.value_ptr.* = .{
            .name = name,
            .complete = complete,
            .is_union = is_union,
            .in_header = ctx.last_is_header,
            .fields = fields,
          };
          try ctx.type_order.append(.{ .is_enum = false, .name = name });
        } else if (complete and !gop.value_ptr.complete) {
          gop.value_ptr.* = .{
            .name = name,
            .complete = complete,
            .is_union = is_union,
            .in_header = gop.value_ptr.in_header or ctx.last_is_header,
            .fields = fields,
          };
        }
        return;
      }
      if (std.mem.eql(u8, kind, "EnumDecl")) {
        const name = getStr(obj, "name") orelse return;
        if (name.len == 0 or std.mem.startsWith(u8, name, "__")) return;
        var items = std.ArrayList(EnumItem).init(ctx.alloc);
        if (getArr(obj, "inner")) |inner| {
          for (inner) |child| {
            switch (child) {
              .object => |cobj| {
                const ck = getStr(cobj, "kind") orelse continue;
                if (!std.mem.eql(u8, ck, "EnumConstantDecl")) continue;
                const iname = getStr(cobj, "name") orelse continue;
                var val: ?i64 = null;
                if (getArr(cobj, "inner")) |cinner| {
                  if (cinner.len > 0) {
                    switch (cinner[0]) {
                      .object => |vobj| {
                        if (getStr(vobj, "value")) |vs| {
                          val = std.fmt.parseInt(i64, std.mem.trim(u8, vs, " "), 10) catch null;
                        }
                      },
                      else => {},
                    }
                  }
                }
                try items.append(.{ .name = iname, .value = val });
              },
              else => {},
            }
          }
        }
        const gop = try ctx.enums.getOrPut(name);
        if (!gop.found_existing) {
          gop.value_ptr.* = .{ .name = name, .in_header = ctx.last_is_header, .items = items };
          try ctx.type_order.append(.{ .is_enum = true, .name = name });
        }
        return;
      }
      if (std.mem.eql(u8, kind, "FunctionDecl")) {
        try collectFunc(ctx, obj);
        return;
      }
    },
    else => {},
  }
}

fn markReachable(ctx: *Ctx) !void {
  // Mark all types defined in the target header.
  for (ctx.type_order.items) |to| {
    if (to.is_enum) {
      if (ctx.enums.get(to.name)) |ei| {
        if (ei.in_header) ctx.markType(true, to.name);
      }
    } else {
      if (ctx.records.get(to.name)) |ri| {
        if (ri.in_header) ctx.markType(false, to.name);
      }
    }
  }
  // Convert header functions; this marks types referenced from signatures.
  for (ctx.funcs.items) |f| {
    if (f.variadic) {
      ctx.errFmt("variadic function '{s}' is not supported", .{f.name});
      continue;
    }
    const ret = try convertType(ctx, f.ret_raw, 0) orelse continue;
    var params = std.ArrayList(ConvParam).init(ctx.alloc);
    for (f.params.items, 0..) |p, i| {
      const pty = try convertType(ctx, p.raw, 0) orelse continue;
      var name_buf: [16]u8 = undefined;
      const pname = if (p.name.len > 0) p.name else try std.fmt.bufPrint(&name_buf, "a{d}", .{i});
      try params.append(.{ .name = pname, .ty = pty });
    }
    try ctx.fn_outs.append(.{ .name = f.name, .ret = ret, .params = params });
  }
  // Convert fields of marked structs (transitively marking referenced types).
  var qi: usize = 0;
  while (qi < ctx.mark_queue.items.len) : (qi += 1) {
    const item = ctx.mark_queue.items[qi];
    if (item.is_enum) continue;
    const ri = ctx.records.get(item.name) orelse continue;
    if (!ri.complete) continue;
    var fields = std.ArrayList(ConvField).init(ctx.alloc);
    for (ri.fields.items) |f| {
      const ty = try convertType(ctx, f.raw, 0) orelse continue;
      try fields.append(.{ .name = f.name, .ty = ty });
    }
    try ctx.conv_fields.put(item.name, try fields.toOwnedSlice());
  }
}

fn emitBindings(ctx: *Ctx, out: *std.ArrayList(u8)) !void {
  const w = out.writer();
  for (ctx.type_order.items) |to| {
    if (to.is_enum) {
      if (!ctx.marked_enums.contains(to.name)) continue;
      const ei = ctx.enums.get(to.name) orelse continue;
      try w.print("enum {s} {{\n", .{ei.name});
      var next_val: i64 = 0;
      for (ei.items.items) |it| {
        const v = it.value orelse next_val;
        try w.print("  {s} = {d},\n", .{ it.name, v });
        next_val = v + 1;
      }
      try out.appendSlice("};\n");
    } else {
      if (!ctx.marked_structs.contains(to.name)) continue;
      const ri = ctx.records.get(to.name) orelse continue;
      if (ri.is_union) {
        ctx.errFmt("union '{s}' is not supported", .{ri.name});
        continue;
      }
      try w.print("struct {s} {{\n", .{ri.name});
      if (ri.complete) {
        if (ctx.conv_fields.get(ri.name)) |fields| {
          for (fields) |f| {
            try w.print("  {s}: {s};\n", .{ f.name, f.ty });
          }
        }
      }
      try out.appendSlice("};\n");
    }
  }
  for (ctx.fn_outs.items) |fo| {
    try w.print("extern fn {s}(", .{fo.name});
    for (fo.params.items, 0..) |p, i| {
      if (i > 0) try out.appendSlice(", ");
      try w.print("{s}: {s}", .{ p.name, p.ty });
    }
    try w.print(") -> {s};\n", .{fo.ret});
  }
}

fn sha256Hex(alloc: std.mem.Allocator, data: []const u8) ![]const u8 {
  var hasher = std.crypto.hash.sha2.Sha256.init(.{});
  hasher.update(data);
  var digest: [32]u8 = undefined;
  hasher.final(&digest);
  const hex = std.fmt.bytesToHex(digest, .lower);
  return try alloc.dupe(u8, &hex);
}

fn validateCache(alloc: std.mem.Allocator, cached: []const u8) !?[]const u8 {
  const marker = "#bindings\n";
  const idx = std.mem.indexOf(u8, cached, marker) orelse return null;
  const head = cached[0..idx];
  var it = std.mem.splitScalar(u8, head, '\n');
  var first = true;
  while (it.next()) |line| {
    if (first) {
      first = false;
      if (!std.mem.eql(u8, line, "#shrike-clang-cache-v2")) return null;
      continue;
    }
    if (line.len == 0) continue;
    if (!std.mem.startsWith(u8, line, "dep ")) return null;
    const rest = line[4..];
    if (rest.len < 66) return null;
    const expect_hash = rest[0..64];
    if (rest[64] != ' ') return null;
    const path = rest[65..];
    const data = std.fs.cwd().readFileAlloc(alloc, path, 64 * 1024 * 1024) catch return null;
    const actual = try sha256Hex(alloc, data);
    if (!std.mem.eql(u8, actual, expect_hash)) return null;
  }
  return cached[idx + marker.len ..];
}

pub fn importHeaderClang(
  alloc: std.mem.Allocator,
  header_path: []const u8,
  header_text: []const u8,
  cache_dir: []const u8,
  cc_cmd: []const []const u8,
  include_dirs: []const []const u8,
  cpp: bool,
) !cppimport.ImportResult {
  const version = "shrike-clangimport-v8";
  var hasher = std.crypto.hash.sha2.Sha256.init(.{});
  hasher.update(version);
  hasher.update(if (cpp) "cpp" else "c");
  hasher.update(header_text);
  for (include_dirs) |dir| {
    hasher.update("\x00-I\x00");
    hasher.update(dir);
  }
  var digest: [32]u8 = undefined;
  hasher.final(&digest);
  const hex_arr = std.fmt.bytesToHex(digest, .lower);
  const hash = try alloc.dupe(u8, &hex_arr);

  std.fs.cwd().makePath(cache_dir) catch {};
  const cache_path = try std.fmt.allocPrint(alloc, "{s}/clang-{s}.bind", .{ cache_dir, hash });

  if (std.fs.cwd().readFileAlloc(alloc, cache_path, 16 * 1024 * 1024)) |cached| {
    if (try validateCache(alloc, cached)) |bindings| {
      return .{
        .bindings = bindings,
        .cache_hit = true,
        .hash = hash,
        .errors = std.ArrayList([]const u8).init(alloc),
      };
    }
  } else |_| {}

  var errors = std.ArrayList([]const u8).init(alloc);

  var argv = std.ArrayList([]const u8).init(alloc);
  for (cc_cmd) |c| try argv.append(c);
  try argv.append("-fsyntax-only");
  try argv.append("-Xclang");
  try argv.append("-ast-dump=json");
  if (cpp) {
    try argv.append("-std=c++17");
  }
  try argv.append("-x");
  try argv.append(if (cpp) "c++" else "c");
  for (include_dirs) |dir| {
    try argv.append("-I");
    try argv.append(dir);
  }
  try argv.append(header_path);

  const run = std.process.Child.run(.{
    .allocator = alloc,
    .argv = argv.items,
    .max_output_bytes = 128 * 1024 * 1024,
  }) catch |e| {
    try errors.append(try std.fmt.allocPrint(alloc, "failed to run clang: {s}", .{@errorName(e)}));
    return .{ .bindings = "", .cache_hit = false, .hash = hash, .errors = errors };
  };

  const trimmed_out = std.mem.trimLeft(u8, run.stdout, " \t\r\n");
  const exited_ok = switch (run.term) {
    .Exited => |code| code == 0,
    else => false,
  };
  const looks_like_json = trimmed_out.len > 0 and trimmed_out[0] == '{';
  if (!exited_ok and !looks_like_json) {
    const stderr_txt = std.mem.trim(u8, run.stderr, " \t\r\n");
    try errors.append(try std.fmt.allocPrint(alloc, "clang failed: {s}", .{stderr_txt}));
    return .{ .bindings = "", .cache_hit = false, .hash = hash, .errors = errors };
  }

  const header_abs = std.fs.cwd().realpathAlloc(alloc, header_path) catch header_path;
  var ctx = Ctx{
    .alloc = alloc,
    .errors = errors,
    .typedefs = std.StringHashMap([]const u8).init(alloc),
    .records = std.StringHashMap(RecordInfo).init(alloc),
    .enums = std.StringHashMap(EnumInfo).init(alloc),
    .type_order = std.ArrayList(TypeOrder).init(alloc),
    .funcs = std.ArrayList(FuncInfo).init(alloc),
    .deps = std.StringHashMap(void).init(alloc),
    .header_abs = header_abs,
    .marked_structs = std.StringHashMap(void).init(alloc),
    .marked_enums = std.StringHashMap(void).init(alloc),
    .mark_queue = std.ArrayList(MarkItem).init(alloc),
    .conv_fields = std.StringHashMap([]ConvField).init(alloc),
    .fn_outs = std.ArrayList(FnOut).init(alloc),
  };
  ctx.recordDep(header_abs);

  const parsed = std.json.parseFromSlice(std.json.Value, alloc, run.stdout, .{}) catch |e| {
    try ctx.errors.append(try std.fmt.allocPrint(alloc, "failed to parse clang JSON: {s}", .{@errorName(e)}));
    return .{ .bindings = "", .cache_hit = false, .hash = hash, .errors = ctx.errors };
  };

  try collectDecl(&ctx, parsed.value);
  try markReachable(&ctx);

  var out = std.ArrayList(u8).init(alloc);
  try emitBindings(&ctx, &out);

  if (ctx.errors.items.len == 0) {
    var cache_buf = std.ArrayList(u8).init(alloc);
    try cache_buf.appendSlice("#shrike-clang-cache-v2\n");
    var dit = ctx.deps.keyIterator();
    while (dit.next()) |p| {
      const data = std.fs.cwd().readFileAlloc(alloc, p.*, 64 * 1024 * 1024) catch continue;
      const h = try sha256Hex(alloc, data);
      try cache_buf.writer().print("dep {s} {s}\n", .{ h, p.* });
    }
    try cache_buf.appendSlice("#bindings\n");
    try cache_buf.appendSlice(out.items);
    if (std.fs.cwd().createFile(cache_path, .{})) |f| {
      f.writeAll(cache_buf.items) catch {};
      f.close();
    } else |_| {}
  }

  return .{
    .bindings = try out.toOwnedSlice(),
    .cache_hit = false,
    .hash = hash,
    .errors = ctx.errors,
  };
}
