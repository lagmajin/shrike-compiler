const std = @import("std");

pub const TyKind = enum { Int, Float, Double, Bool, Char, Void, NullPtr, PtrInt, PtrFloat, PtrDouble, PtrBool, PtrChar, PtrVoid, Struct, PtrStruct, Array };

pub const Ty = struct {
  kind: TyKind,
  name: []const u8 = "",
  array_len: usize = 0,
  elem_kind: TyKind = .Int,
  elem_name: []const u8 = "",

  pub fn eql(a: Ty, b: Ty) bool {
    if (a.kind != b.kind) return false;
    if (a.kind == .Array) {
      return a.array_len == b.array_len and a.elem_kind == b.elem_kind and std.mem.eql(u8, a.elem_name, b.elem_name);
    }
    return std.mem.eql(u8, a.name, b.name);
  }

  pub fn elemOf(a: Ty) ?Ty {
    if (a.kind != .Array) return null;
    return Ty{ .kind = a.elem_kind, .name = a.elem_name };
  }
};

pub const tyInt = Ty{ .kind = .Int };
pub const tyFloat = Ty{ .kind = .Float };
pub const tyDouble = Ty{ .kind = .Double };
pub const tyBool = Ty{ .kind = .Bool };
pub const tyChar = Ty{ .kind = .Char };
pub const tyVoid = Ty{ .kind = .Void };

pub fn isPtr(t: Ty) bool {
  return switch (t.kind) {
    .PtrInt, .PtrFloat, .PtrDouble, .PtrBool, .PtrChar, .PtrVoid, .PtrStruct => true,
    else => false,
  };
}

pub fn elemTy(t: Ty) ?Ty {
  return switch (t.kind) {
    .PtrInt => tyInt,
    .PtrFloat => tyFloat,
    .PtrDouble => tyDouble,
    .PtrBool => tyBool,
    .PtrChar => tyChar,
    .PtrVoid => tyVoid,
    .PtrStruct => Ty{ .kind = .Struct, .name = t.name },
    else => null,
  };
}

pub fn ptrTo(t: Ty) Ty {
  return switch (t.kind) {
    .Int => Ty{ .kind = .PtrInt },
    .Float => Ty{ .kind = .PtrFloat },
    .Double => Ty{ .kind = .PtrDouble },
    .Bool => Ty{ .kind = .PtrBool },
    .Char => Ty{ .kind = .PtrChar },
    .Void => Ty{ .kind = .PtrVoid },
    .Struct => Ty{ .kind = .PtrStruct, .name = t.name },
    else => Ty{ .kind = .PtrVoid },
  };
}

pub fn tyName(alloc: std.mem.Allocator, t: Ty) ![]const u8 {
  if (t.kind == .Array) {
    const et = t.elemOf().?;
    const en = try tyName(alloc, et);
    return try std.fmt.allocPrint(alloc, "[{d}]{s}", .{ t.array_len, en });
  }
  if (t.name.len > 0) {
    if (t.kind == .PtrStruct) return try std.fmt.allocPrint(alloc, "*{s}", .{t.name});
    return try alloc.dupe(u8, t.name);
  }
  return try alloc.dupe(u8, @tagName(t.kind));
}

pub const Op = enum { add, sub, mul, div, mod, eq, ne, lt, le, gt, ge, neg, not, and_, or_, addr, deref };

pub const ExprKind = enum { int_lit, float_lit, double_lit, bool_lit, char_lit, null_lit, ident, unary, binary, call, struct_lit, field_access, array_lit, index };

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
  resolved_ty: ?Ty = null,
};

pub const StmtKind = enum { let, assign, if_, while_, return_, expr_stmt, break_, continue_ };

pub const Stmt = struct {
  kind: StmtKind,
  name: []const u8 = "",
  value: ?*Expr = null,
  cond: ?*Expr = null,
  target: ?*Expr = null,
  ty: ?Ty = null,
  then: std.ArrayList(*Stmt) = undefined,
  else_body: ?std.ArrayList(*Stmt) = null,
};

pub const Param = struct { name: []const u8, ty: Ty };

pub const Field = struct { name: []const u8, ty: Ty };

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
};
