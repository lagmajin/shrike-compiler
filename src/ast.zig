const std = @import("std");

pub const Ty = enum { Int, Float, Bool, Char, Void, PtrInt, PtrFloat, PtrBool, PtrChar, PtrVoid };

pub fn isPtr(t: Ty) bool {
  return switch (t) {
    .PtrInt, .PtrFloat, .PtrBool, .PtrChar, .PtrVoid => true,
    else => false,
  };
}

pub fn elemTy(t: Ty) ?Ty {
  return switch (t) {
    .PtrInt => .Int,
    .PtrFloat => .Float,
    .PtrBool => .Bool,
    .PtrChar => .Char,
    .PtrVoid => .Void,
    else => null,
  };
}

pub fn ptrTo(t: Ty) Ty {
  return switch (t) {
    .Int => .PtrInt,
    .Float => .PtrFloat,
    .Bool => .PtrBool,
    .Char => .PtrChar,
    .Void => .PtrVoid,
    else => .PtrVoid,
  };
}

pub const Op = enum { add, sub, mul, div, mod, eq, ne, lt, le, gt, ge, neg, not, and_, or_, addr, deref };

pub const ExprKind = enum { int_lit, float_lit, bool_lit, char_lit, ident, unary, binary, call };

pub const Expr = struct {
  kind: ExprKind,
  text: []const u8 = "",
  op: Op = .add,
  lhs: ?*Expr = null,
  rhs: ?*Expr = null,
  operand: ?*Expr = null,
  args: std.ArrayList(*Expr) = undefined,
  ival: i64 = 0,
  fval: f64 = 0,
  bval: bool = false,
};

pub const StmtKind = enum { let, assign, if_, while_, return_, expr_stmt };

pub const Stmt = struct {
  kind: StmtKind,
  name: []const u8 = "",
  value: ?*Expr = null,
  cond: ?*Expr = null,
  target: ?*Expr = null,
  then: std.ArrayList(*Stmt) = undefined,
  else_body: ?std.ArrayList(*Stmt) = null,
};

pub const Param = struct { name: []const u8, ty: Ty };

pub const Function = struct {
  name: []const u8,
  params: std.ArrayList(Param),
  body: std.ArrayList(*Stmt),
  retTy: Ty,
  is_extern: bool = false,
};
