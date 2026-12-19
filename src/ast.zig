const std = @import("std");

pub const TyKind = enum { Int, UInt, Short, UShort, Int64, UInt64, Float, Double, Bool, Char, Void, NullPtr, Struct, Array };

pub const Ty = struct {
  kind: TyKind,
  name: []const u8 = "",
  ptr_depth: u32 = 0,
  array_len: usize = 0,
  elem: ?*Ty = null,   // for Array kind: element type (recursive, incl. nested arrays)

  pub fn eql(a: Ty, b: Ty) bool {
    if (a.kind != b.kind or a.ptr_depth != b.ptr_depth) return false;
    if (a.kind == .Array) {
      if (a.array_len != b.array_len) return false;
      const ae = a.elem;
      const be = b.elem;
      if (ae == null and be == null) return true;
      if (ae == null or be == null) return false;
      return ae.?.eql(be.?.*);
    }
    return std.mem.eql(u8, a.name, b.name);
  }

  pub fn elemOf(a: Ty) ?Ty {
    if (a.kind != .Array or a.ptr_depth != 0) return null;
    const e = a.elem orelse return null;
    return e.*;
  }
};

pub const tyInt = Ty{ .kind = .Int };
pub const tyUInt = Ty{ .kind = .UInt };
pub const tyShort = Ty{ .kind = .Short };
pub const tyUShort = Ty{ .kind = .UShort };
pub const tyInt64 = Ty{ .kind = .Int64 };
pub const tyUInt64 = Ty{ .kind = .UInt64 };
pub const tyFloat = Ty{ .kind = .Float };
pub const tyDouble = Ty{ .kind = .Double };
pub const tyBool = Ty{ .kind = .Bool };
pub const tyChar = Ty{ .kind = .Char };
pub const tyVoid = Ty{ .kind = .Void };

pub fn isInteger(t: Ty) bool {
  if (t.ptr_depth != 0) return false;
  return switch (t.kind) {
    .Int, .UInt, .Short, .UShort, .Int64, .UInt64 => true,
    else => false,
  };
}

pub fn isUnsignedInt(t: Ty) bool {
  return t.ptr_depth == 0 and (t.kind == .UInt or t.kind == .UShort or t.kind == .UInt64);
}

pub fn isPtr(t: Ty) bool {
  return t.ptr_depth > 0;
}

pub fn elemTy(t: Ty) ?Ty {
  if (t.ptr_depth == 0) return null;
  var out = Ty{ .kind = t.kind, .name = t.name, .ptr_depth = t.ptr_depth - 1 };
  out.elem = t.elem;
  return out;
}

pub fn ptrTo(t: Ty) Ty {
  if (t.kind == .Array) return Ty{ .kind = .Void, .ptr_depth = 1 };
  var out = t;
  if (out.ptr_depth < 15) out.ptr_depth += 1;
  return out;
}

fn baseName(t: Ty) []const u8 {
  if (t.kind == .Struct and t.name.len > 0) return t.name;
  if (t.kind == .NullPtr) return "void";
  if (t.kind == .Short) return "short";
  if (t.kind == .UShort) return "ushort";
  return @tagName(t.kind);
}

pub fn tyName(alloc: std.mem.Allocator, t: Ty) ![]const u8 {
  if (t.kind == .Array and t.ptr_depth == 0) {
    const et = t.elemOf().?;
    const en = try tyName(alloc, et);
    return try std.fmt.allocPrint(alloc, "[{d}]{s}", .{ t.array_len, en });
  }
  if (t.ptr_depth == 0) return try alloc.dupe(u8, baseName(t));
  var out = std.ArrayList(u8).init(alloc);
  var k: u32 = 0;
  while (k < t.ptr_depth) : (k += 1) try out.append('*');
  try out.appendSlice(baseName(t));
  return out.toOwnedSlice();
}

pub const Op = enum { add, sub, mul, div, mod, eq, ne, lt, le, gt, ge, neg, not, and_, or_, addr, deref, band, bor, bxor, shl, shr, bitnot };

pub const ExprKind = enum { int_lit, float_lit, double_lit, bool_lit, char_lit, string_lit, null_lit, ident, unary, binary, call, struct_lit, field_access, array_lit, index, cast };

pub const Loc = struct { line: u32 = 0, col: u32 = 0 };

pub const Expr = struct {
  kind: ExprKind,
  text: []const u8 = "",
  op: Op = .add,
  lhs: ?*Expr = null,
  rhs: ?*Expr = null,
  operand: ?*Expr = null,
  args: std.ArrayList(*Expr) = undefined,
  field_names: std.ArrayList([]const u8) = undefined,
  ival: i64 = 0,
  fval: f64 = 0,
  bval: bool = false,
  enum_value: ?i64 = null,
  loc: Loc = .{},
  cast_ty: ?Ty = null,
  resolved_ty: ?Ty = null,
};

pub const StmtKind = enum { let, assign, if_, while_, for_, return_, expr_stmt, break_, continue_ };

pub const Stmt = struct {
  kind: StmtKind,
  name: []const u8 = "",
  ty: ?Ty = null,
  value: ?*Expr = null,
  target: ?*Expr = null,
  cond: ?*Expr = null,
  then: std.ArrayList(*Stmt) = undefined,
  else_body: ?std.ArrayList(*Stmt) = null,
  init_stmt: ?*Stmt = null,
  step_stmt: ?*Stmt = null,
  loc: Loc = .{},
};

pub const Param = struct { name: []const u8, ty: Ty };

pub const Field = struct { name: []const u8, ty: Ty };

pub const ConstDecl = struct {
  name: []const u8,
  ty: Ty,
  value: *Expr,
};

pub const StructDecl = struct {
  name: []const u8,
  fields: std.ArrayList(Field),
};

pub const Enumerator = struct { name: []const u8, value: i64 };

pub const EnumDecl = struct {
  name: []const u8,
  items: std.ArrayList(Enumerator),
};

pub const Function = struct {
  name: []const u8,
  params: std.ArrayList(Param),
  body: std.ArrayList(*Stmt),
  retTy: Ty,
  is_extern: bool = false,
  is_export: bool = false,
  loc: Loc = .{},
};
