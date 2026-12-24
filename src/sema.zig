const std = @import("std");
const ast = @import("ast.zig");

pub const FuncSig = struct {
  params: []ast.Ty,
  retTy: ast.Ty,
};

pub const StructInfo = struct {
  fields: []ast.Field,
};

pub const EnumInfo = struct {
  items: []ast.Enumerator,
};

pub const Checked = struct {
  sigs: std.StringHashMap(FuncSig),
  structs: std.StringHashMap(StructInfo),
  enums: std.StringHashMap(EnumInfo),
  consts: std.StringHashMap(ast.ConstDecl),
  fnVars: std.ArrayList(std.StringHashMap(ast.Ty)),
  errors: std.ArrayList([]const u8),
};

fn validateType(t: ast.Ty, structs: *const std.StringHashMap(StructInfo), errors: *std.ArrayList([]const u8)) void {
  if (t.kind == .Array and t.ptr_depth == 0) {
    if (t.array_len == 0) errors.append("array length must be positive") catch {};
    const et = t.elemOf().?;
    if (et.kind == .Void and et.ptr_depth == 0) errors.append("array of void is not supported") catch {};
    validateType(et, structs, errors);
    return;
  }
  if (t.kind == .Struct) {
    if (!structs.contains(t.name)) errors.append("unknown struct type") catch {};
  }
}

pub fn typesAssignable(dst: ast.Ty, src: ast.Ty) bool {
  if (dst.eql(src)) return true;
  if (src.kind == .NullPtr and ast.isPtr(dst)) return true;
  if (dst.kind == .NullPtr and src.kind == .NullPtr) return true;
  // C-style implicit conversion: any object pointer converts to void*
  // (e.g. passing a typed pointer to free/memset/memcpy/strcpy).
  if (dst.kind == .Void and dst.ptr_depth > 0 and
    src.ptr_depth > 0 and src.kind != .Void) return true;
  return false;
}

fn isNumericScalar(t: ast.Ty) bool {
  if (t.ptr_depth != 0) return false;
  return switch (t.kind) {
    .Int, .UInt, .Short, .UShort, .Int64, .UInt64, .Float, .Double => true,
    else => false,
  };
}

fn isCastScalar(t: ast.Ty) bool {
  if (t.ptr_depth != 0) return false;
  return switch (t.kind) {
    .Int, .UInt, .Short, .UShort, .Int64, .UInt64, .Float, .Double, .Char => true,
    else => false,
  };
}

fn castAllowed(src: ast.Ty, dst: ast.Ty) bool {
  if (src.eql(dst)) return true;
  if (src.kind == .Array or dst.kind == .Array) return false;
  if (dst.kind == .Void and dst.ptr_depth == 0) return false;
  if (src.kind == .Void and src.ptr_depth == 0) return false;
  if (src.kind == .NullPtr) return dst.ptr_depth > 0;
  if (dst.kind == .NullPtr) return false;
  if (isCastScalar(src) and isCastScalar(dst)) return true;
  if (src.ptr_depth > 0 and dst.ptr_depth > 0) return true;
  if (src.ptr_depth > 0 and ast.isInteger(dst)) return true;
  if (ast.isInteger(src) and dst.ptr_depth > 0) return true;
  return false;
}

fn isIntLiteralExpr(e: *ast.Expr) bool {
  if (e.kind == .int_lit) return true;
  if (e.kind == .unary and e.op == .neg and e.operand != null and e.operand.?.kind == .int_lit) return true;
  return false;
}

fn coerceIntLiteral(e: *ast.Expr, target: ast.Ty) bool {
  if (!ast.isInteger(target)) return false;
  if (e.kind == .int_lit) {
    e.resolved_ty = target;
    return true;
  }
  if (e.kind == .unary and e.op == .neg and e.operand != null and e.operand.?.kind == .int_lit) {
    e.operand.?.resolved_ty = target;
    e.resolved_ty = target;
    return true;
  }
  return false;
}

const Analyzer = struct {
  alloc: std.mem.Allocator,
  sigs: *const std.StringHashMap(FuncSig),
  structs: *const std.StringHashMap(StructInfo),
  enums: *const std.StringHashMap(EnumInfo),
  consts: *const std.StringHashMap(ast.ConstDecl),
  vars: *std.StringHashMap(ast.Ty),
  scopes: std.ArrayList(std.StringHashMap(ast.Ty)),
  errors: *std.ArrayList([]const u8),
  curFn: *const ast.Function,
  loop_depth: usize = 0,
  uninit: std.StringHashMap(void),
  null_vars: std.StringHashMap(void),

  fn markNull(self: *Analyzer, name: []const u8, is_null: bool) void {
    if (is_null) {
      self.null_vars.put(name, {}) catch {};
    } else {
      _ = self.null_vars.remove(name);
    }
  }

  fn err(self: *Analyzer, msg: []const u8) void {
    self.errors.append(msg) catch {};
  }

  fn lookupVar(self: *Analyzer, name: []const u8) ?ast.Ty {
    var i = self.scopes.items.len;
    while (i > 0) {
      i -= 1;
      if (self.scopes.items[i].get(name)) |t| return t;
    }
    return null;
  }

  fn inCurrentScope(self: *Analyzer, name: []const u8) bool {
    if (self.scopes.items.len == 0) return false;
    return self.scopes.items[self.scopes.items.len - 1].contains(name);
  }

  fn defineVar(self: *Analyzer, name: []const u8, ty: ast.Ty) !void {
    try self.scopes.items[self.scopes.items.len - 1].put(name, ty);
    try self.vars.put(name, ty);
  }

  fn pushScope(self: *Analyzer) !void {
    try self.scopes.append(std.StringHashMap(ast.Ty).init(self.alloc));
  }

  fn popScope(self: *Analyzer) void {
    _ = self.scopes.pop();
  }

  fn checkExpr(self: *Analyzer, e: *ast.Expr) anyerror!ast.Ty {
    const t = try self.checkExprInner(e);
    e.resolved_ty = t;
    return t;
  }

  fn checkExprExpected(self: *Analyzer, e: *ast.Expr, expected: ast.Ty) anyerror!ast.Ty {
    if (isIntLiteralExpr(e) and ast.isInteger(expected)) {
      _ = coerceIntLiteral(e, expected);
      return expected;
    }
    if (e.kind == .float_lit and expected.kind == .Double) {
      e.kind = .double_lit;
      e.resolved_ty = expected;
      return expected;
    }
    if (e.kind == .null_lit and ast.isPtr(expected)) {
      e.resolved_ty = expected;
      return expected;
    }
    return try self.checkExpr(e);
  }

  fn checkExprInner(self: *Analyzer, e: *ast.Expr) anyerror!ast.Ty {
    switch (e.kind) {
      .int_lit => return ast.tyInt,
      .float_lit => return ast.tyFloat,
      .double_lit => return ast.tyDouble,
      .bool_lit => return ast.tyBool,
      .char_lit => return ast.tyChar,
      .string_lit => return .{ .kind = .Char, .ptr_depth = 1 },
      .null_lit => return .{ .kind = .NullPtr },
      .ident => {
        if (self.lookupVar(e.text)) |t| {
          if (self.uninit.contains(e.text)) self.err("use of uninitialized variable");
          return t;
        }
         if (self.consts.get(e.text)) |cd| return cd.ty;
        self.err("undefined variable");
        return ast.tyInt;
      },
      .unary => {
        if (e.op == .addr) {
          const op = e.operand.?;
          // If a local's address escapes (e.g. passed to a C output parameter
          // like fm_set_ptr(&p, ...)), it may be mutated through that pointer;
          // drop any definite-null tracking so later derefs are not false positives.
          if (op.kind == .ident) _ = self.null_vars.remove(op.text);
          const ok = op.kind == .ident or op.kind == .field_access or op.kind == .index or
            (op.kind == .unary and op.op == .deref);
          if (!ok) {
            self.err("address-of '&' requires a variable or field");
            return ast.tyInt;
          }
          // Address of a function: opaque callback pointer (*void) for C interop.
          if (op.kind == .ident and self.sigs.contains(op.text)) {
            const ft: ast.Ty = .{ .kind = .Void, .ptr_depth = 1 };
            op.resolved_ty = ft;
            return ft;
          }
          const t = try self.checkExpr(op);
          if (t.kind == .Array) {
            self.err("pointer to array is not supported");
            return ast.tyInt;
          }
          return ast.ptrTo(t);
        }
        if (e.op == .deref) {
          const t = try self.checkExpr(e.operand.?);
          if (e.operand.?.kind == .ident and self.null_vars.contains(e.operand.?.text)) {
            self.err("dereference of possibly-null pointer");
          }
          const elem = ast.elemTy(t) orelse {
            self.err("cannot dereference non-pointer type");
            return ast.tyInt;
          };
          if (elem.kind == .Void and elem.ptr_depth == 0) {
            self.err("cannot dereference 'void*'");
            return ast.tyInt;
          }
          return elem;
        }
        const t = try self.checkExpr(e.operand.?);
        if (e.op == .neg) {
          if (!isNumericScalar(t)) {
            self.err("unary '-' requires int, float, or double");
            return ast.tyInt;
          }
          return t;
        }
        if (e.op == .bitnot) {
          if (!ast.isInteger(t)) {
            self.err("unary '~' requires an integer operand");
            return ast.tyInt;
          }
          return t;
        }
        if (e.op == .not) {
          if (t.kind != .Bool) self.err("unary '!' requires bool");
          return ast.tyBool;
        }
        return t;
      },
      .binary => {
        var lt = try self.checkExpr(e.lhs.?);
        var rt = try self.checkExpr(e.rhs.?);
        if (ast.isInteger(rt) and rt.kind != .Int and isIntLiteralExpr(e.lhs.?)) {
          if (coerceIntLiteral(e.lhs.?, rt)) lt = rt;
        } else if (ast.isInteger(lt) and lt.kind != .Int and isIntLiteralExpr(e.rhs.?)) {
          if (coerceIntLiteral(e.rhs.?, lt)) rt = lt;
        }
        // Pointer arithmetic: ptr +/- int, and int + ptr. Result keeps the pointer type.
        if (e.op == .add) {
          if (lt.ptr_depth > 0 and ast.isInteger(rt)) return lt;
          if (rt.ptr_depth > 0 and ast.isInteger(lt)) return rt;
        }
        if (e.op == .sub and lt.ptr_depth > 0 and ast.isInteger(rt)) {
          return lt;
        }
        switch (e.op) {
          .add, .sub, .mul, .div, .mod => {
            if (!lt.eql(rt) or !isNumericScalar(lt)) {
              self.err("arithmetic operands must have the same numeric type");
              return lt;
            }
            return lt;
          },
          .band, .bor, .bxor => {
            if (!lt.eql(rt) or !ast.isInteger(lt) or !ast.isInteger(rt)) {
              self.err("bitwise operators require operands of the same integer type");
              return ast.tyInt;
            }
            return lt;
          },
          .shl, .shr => {
            if (!lt.eql(rt) or !ast.isInteger(lt) or !ast.isInteger(rt)) {
              self.err("shift operators require operands of the same integer type");
              return ast.tyInt;
            }
            return lt;
          },
          .eq, .ne => {
            // Null-check refinement: comparing a pointer to null means the
            // programmer handles null; stop treating it as definitely-null so
            // a later deref after an explicit guard is not warned.
            if (e.lhs.?.kind == .ident and e.rhs.?.kind == .null_lit) {
              _ = self.null_vars.remove(e.lhs.?.text);
            }
            if (e.rhs.?.kind == .ident and e.lhs.?.kind == .null_lit) {
              _ = self.null_vars.remove(e.rhs.?.text);
            }
            const null_cmp = (lt.kind == .NullPtr and (ast.isPtr(rt) or rt.kind == .NullPtr)) or
              (rt.kind == .NullPtr and (ast.isPtr(lt) or lt.kind == .NullPtr));
            if (!lt.eql(rt) and !null_cmp) {
              self.err("comparison operands must have the same type");
            } else if ((lt.kind == .Struct and lt.ptr_depth == 0) or lt.kind == .Array) {
              self.err("cannot compare aggregate values");
            }
            return ast.tyBool;
          },
          .lt, .le, .gt, .ge => {
            if (!lt.eql(rt) or !isNumericScalar(lt)) {
              self.err("ordering comparison requires int, float, or double operands of the same type");
            }
            return ast.tyBool;
          },
          .and_, .or_ => {
            if (lt.kind != .Bool or rt.kind != .Bool or lt.ptr_depth != 0 or rt.ptr_depth != 0) {
              self.err("logical operators '&&' and '||' require bool operands");
            }
            return ast.tyBool;
          },
          else => return ast.tyBool,
        }
      },
      .call => {
        if (std.mem.eql(u8, e.text, "print")) {
          if (e.args.items.len != 1) {
            self.err("print expects exactly one argument");
            return ast.tyVoid;
          }
          const at = try self.checkExpr(e.args.items[0]);
          if (at.kind == .Char and at.ptr_depth == 1) {
            return ast.tyVoid;
          }
          if (at.ptr_depth != 0 or (at.kind != .Int and at.kind != .UInt and at.kind != .Short and
            at.kind != .UShort and at.kind != .Int64 and
            at.kind != .UInt64 and at.kind != .Float and at.kind != .Double and at.kind != .Bool))
          {
            self.err("print argument must be an integer, float, double, bool, or *char");
          }
          return ast.tyVoid;
        }
        const sig = self.sigs.get(e.text) orelse {
          self.err("call to undefined function");
          return ast.tyInt;
        };
        if (e.args.items.len != sig.params.len) {
          self.err("wrong number of arguments in function call");
          return sig.retTy;
        }
        for (e.args.items, 0..) |a, i| {
          const at = try self.checkExprExpected(a, sig.params[i]);
          if (!typesAssignable(sig.params[i], at)) self.err("argument type mismatch in function call");
        }
        return sig.retTy;
      },
      .struct_lit => {
        const si = self.structs.get(e.text) orelse {
          self.err("unknown struct type in literal");
          return ast.tyInt;
        };
        if (e.args.items.len != si.fields.len) self.err("struct literal field count mismatch");
        for (si.fields) |f| {
          var found: ?*ast.Expr = null;
          for (e.field_names.items, 0..) |fname, i| {
            if (std.mem.eql(u8, fname, f.name) and i < e.args.items.len) {
              found = e.args.items[i];
              break;
            }
          }
          if (found) |fv| {
            const vt = try self.checkExprExpected(fv, f.ty);
            if (!typesAssignable(f.ty, vt)) self.err("struct literal field type mismatch");
          } else {
            self.err("missing field in struct literal");
          }
        }
        for (e.field_names.items) |fname| {
          var ok = false;
          for (si.fields) |f| {
            if (std.mem.eql(u8, f.name, fname)) {
              ok = true;
              break;
            }
          }
          if (!ok) self.err("unknown field in struct literal");
        }
        return .{ .kind = .Struct, .name = e.text };
      },
      .array_lit => {
        if (e.args.items.len == 0) {
          self.err("empty array literal is not supported");
          return ast.tyInt;
        }
        const et = try self.checkExpr(e.args.items[0]);
        for (e.args.items[1..]) |a| {
          const t = try self.checkExpr(a);
          if (!t.eql(et)) self.err("array literal element type mismatch");
        }
        const ep = try self.alloc.create(ast.Ty);
        ep.* = et;
        return .{
          .kind = .Array,
          .array_len = e.args.items.len,
          .elem = ep,
        };
      },
      .index => {
        const bt = try self.checkExpr(e.operand.?);
        if (e.operand.?.kind == .ident and self.null_vars.contains(e.operand.?.text)) {
          self.err("dereference of possibly-null pointer");
        }
        const et = if (bt.kind == .Array) bt.elemOf() else if (bt.ptr_depth > 0 and
          !(bt.kind == .Void and bt.ptr_depth == 1)) ast.elemTy(bt) else null;
        const et2 = et orelse {
          self.err("indexing a non-array value");
          return ast.tyInt;
        };
        const it = try self.checkExpr(e.rhs.?);
        if (it.kind != .Int) self.err("array index must be int");
        if (bt.kind == .Array and bt.ptr_depth == 0 and e.rhs.?.kind == .int_lit) {
          const idx = e.rhs.?.ival;
          if (idx < 0 or idx >= @as(i64, @intCast(bt.array_len))) {
            self.err("array index out of bounds");
          }
        }
        return et2;
      },
      .cast => {
        const target = e.cast_ty orelse ast.tyInt;
        const src = try self.checkExpr(e.operand.?);
        if (!castAllowed(src, target)) self.err("unsupported cast");
        return target;
      },
      .field_access => {
        if (e.operand.?.kind == .ident and !self.vars.contains(e.operand.?.text)) {
          if (self.enums.get(e.operand.?.text)) |ei| {
            for (ei.items) |it| {
              if (std.mem.eql(u8, it.name, e.text)) {
                e.enum_value = it.value;
                return ast.tyInt;
              }
            }
            self.err("unknown enumerator");
            return ast.tyInt;
          }
        }
        const bt = try self.checkExpr(e.operand.?);
        if (e.operand.?.kind == .ident and self.null_vars.contains(e.operand.?.text)) {
          self.err("dereference of possibly-null pointer");
        }
        var sname: []const u8 = "";
        if (bt.kind == .Struct and bt.ptr_depth <= 1) {
          sname = bt.name;
        } else {
          self.err("field access on non-struct type");
          return ast.tyInt;
        }
        const si = self.structs.get(sname) orelse {
          self.err("unknown struct type");
          return ast.tyInt;
        };
        for (si.fields) |f| {
          if (std.mem.eql(u8, f.name, e.text)) return f.ty;
        }
        self.err("unknown struct field");
        return ast.tyInt;
      },
    }
  }

  fn checkStmtList(self: *Analyzer, stmts: []*ast.Stmt) anyerror!void {
    try self.pushScope();
    defer self.popScope();
    for (stmts) |s| {
      try self.checkStmt(s);
    }
  }

  fn checkStmt(self: *Analyzer, s: *ast.Stmt) anyerror!void {
    switch (s.kind) {
      .let => {
        var var_ty: ast.Ty = undefined;
        if (s.value) |val| {
          if (s.ty) |ann| {
            const vt = try self.checkExprExpected(val, ann);
            if (!typesAssignable(ann, vt)) self.err("let type mismatch");
            var_ty = ann;
          } else {
            var_ty = try self.checkExpr(val);
          }
        } else {
          // Valueless declaration `let x: T;`: requires an explicit type and
          // starts definitely-uninitialized until a later assignment.
          if (s.ty) |ann| {
            var_ty = ann;
          } else {
            self.err("let without initializer requires a type annotation");
            var_ty = ast.tyInt;
          }
        }
        s.ty = var_ty;
        if (self.inCurrentScope(s.name)) self.err("redefinition of variable");
        try self.defineVar(s.name, var_ty);
        if (s.value) |val| {
          _ = self.uninit.remove(s.name);
          self.markNull(s.name, val.kind == .null_lit);
        } else {
          try self.uninit.put(s.name, {});
        }
      },
      .assign => {
        if (s.target) |tgt| {
          const vt = try self.checkExpr(tgt);
          const t = try self.checkExprExpected(s.value.?, vt);
          if (!typesAssignable(vt, t)) self.err("assignment type mismatch");
          return;
        }
        if (self.consts.contains(s.name)) {
          self.err("assignment to const");
          return;
        }
        const vt = self.lookupVar(s.name) orelse {
          self.err("assignment to undeclared variable");
          return;
        };
        const t = try self.checkExprExpected(s.value.?, vt);
        if (!typesAssignable(vt, t)) self.err("assignment type mismatch");
        _ = self.uninit.remove(s.name);
        self.markNull(s.name, s.value.?.kind == .null_lit);
      },
      .if_ => {
        const ct = try self.checkExpr(s.cond.?);
        if (ct.kind != .Bool) self.err("if condition must be bool");
        try self.checkStmtList(s.then.items);
        if (s.else_body) |eb| try self.checkStmtList(eb.items);
      },
      .while_ => {
        const ct = try self.checkExpr(s.cond.?);
        if (ct.kind != .Bool) self.err("while condition must be bool");
        self.loop_depth += 1;
        try self.checkStmtList(s.then.items);
        self.loop_depth -= 1;
      },
      .for_ => {
        try self.pushScope();
        defer self.popScope();
        if (s.init_stmt) |init| try self.checkStmt(init);
        if (s.cond) |c| {
          const ct = try self.checkExpr(c);
          if (ct.kind != .Bool) self.err("for condition must be bool");
        }
        self.loop_depth += 1;
        try self.checkStmtList(s.then.items);
        self.loop_depth -= 1;
        if (s.step_stmt) |st| try self.checkStmt(st);
      },
      .break_, .continue_ => {
        if (self.loop_depth == 0) self.err("break/continue outside loop");
      },
      .return_ => {
        if (s.value) |v| {
          const t = try self.checkExprExpected(v, self.curFn.retTy);
          if (self.curFn.retTy.kind == .Void) {
            self.err("void function cannot return a value");
          } else if (!typesAssignable(self.curFn.retTy, t)) {
            self.err("return type mismatch");
          }
        } else {
          if (self.curFn.retTy.kind != .Void) self.err("non-void function must return a value");
        }
      },
      .expr_stmt => {
        _ = try self.checkExpr(s.value.?);
      },
    }
  }
};

pub fn analyze(
  alloc: std.mem.Allocator,
  funcs: *std.ArrayList(ast.Function),
  struct_decls: []ast.StructDecl,
  enum_decls: []ast.EnumDecl,
  const_decls: []ast.ConstDecl,
) anyerror!Checked {
  var errors = std.ArrayList([]const u8).init(alloc);
  var structs = std.StringHashMap(StructInfo).init(alloc);
  var enums = std.StringHashMap(EnumInfo).init(alloc);
  var consts = std.StringHashMap(ast.ConstDecl).init(alloc);
  var sigs = std.StringHashMap(FuncSig).init(alloc);
  var fnVars = std.ArrayList(std.StringHashMap(ast.Ty)).init(alloc);

  for (enum_decls) |ed| {
    if (enums.contains(ed.name)) try errors.append("duplicate enum definition");
    const items = try alloc.alloc(ast.Enumerator, ed.items.items.len);
    for (ed.items.items, 0..) |it, i| items[i] = it;
    try enums.put(ed.name, .{ .items = items });
  }

  for (struct_decls) |sd| {
    if (structs.contains(sd.name)) try errors.append("duplicate struct definition");
    const fslice = try alloc.alloc(ast.Field, sd.fields.items.len);
    for (sd.fields.items, 0..) |f, i| fslice[i] = f;
    try structs.put(sd.name, .{ .fields = fslice });
  }
  for (struct_decls) |sd| {
    for (sd.fields.items, 0..) |f, fi| {
      if (f.ty.kind == .Struct) {
        if (f.ty.ptr_depth == 0 and std.mem.eql(u8, f.ty.name, sd.name)) {
          try errors.append("recursive struct by value is not supported");
        } else if (!structs.contains(f.ty.name)) {
          try errors.append("unknown struct type in field");
        }
      } else if (f.ty.kind == .Array) {
        validateType(f.ty, &structs, &errors);
      }
      for (sd.fields.items[0..fi]) |prev| {
        if (std.mem.eql(u8, prev.name, f.name)) try errors.append("duplicate field name in struct");
      }
    }
  }

  // Process sigs first
  for (funcs.items) |*f| {
    const pslice = try alloc.alloc(ast.Ty, f.params.items.len);
    for (f.params.items, 0..) |p, i| {
      pslice[i] = p.ty;
      validateType(p.ty, &structs, &errors);
      if (p.ty.kind == .Array) try errors.append("array by value in function parameter is not supported");
    }
    validateType(f.retTy, &structs, &errors);
    if (f.retTy.kind == .Array) try errors.append("array by value in function return type is not supported");
    if (sigs.contains(f.name)) {
      try errors.append("duplicate function definition");
    }
    try sigs.put(f.name, .{ .params = pslice, .retTy = f.retTy });
  }

  // Process consts (now sigs is available)
  for (const_decls) |cd| {
    if (consts.contains(cd.name)) try errors.append("duplicate const definition");
    validateType(cd.ty, &structs, &errors);
    var dummyFn = ast.Function{ .name = "", .params = std.ArrayList(ast.Param).init(alloc), .body = std.ArrayList(*ast.Stmt).init(alloc), .retTy = ast.tyInt, .is_extern = false, .is_export = false };
    var vars = std.StringHashMap(ast.Ty).init(alloc);
    var a = Analyzer{ .alloc = alloc, .structs = &structs, .enums = &enums, .sigs = &sigs, .errors = &errors, .scopes = std.ArrayList(std.StringHashMap(ast.Ty)).init(alloc), .consts = &consts, .vars = &vars, .curFn = &dummyFn, .uninit = std.StringHashMap(void).init(alloc), .null_vars = std.StringHashMap(void).init(alloc) };
    var base = std.StringHashMap(ast.Ty).init(alloc);
    var cit = consts.iterator();
    while (cit.next()) |e| try base.put(e.key_ptr.*, e.value_ptr.*.ty);
    try a.scopes.append(base);
    _ = a.checkExprExpected(cd.value, cd.ty) catch {};
    try consts.put(cd.name, cd);
  }

  for (funcs.items) |*f| {
    var vars = std.StringHashMap(ast.Ty).init(alloc);
    var fn_scope = std.StringHashMap(ast.Ty).init(alloc);
    for (f.params.items) |p| {
      try vars.put(p.name, p.ty);
      try fn_scope.put(p.name, p.ty);
    }
    var scopes = std.ArrayList(std.StringHashMap(ast.Ty)).init(alloc);
    try scopes.append(fn_scope);
    var a = Analyzer{
      .alloc = alloc,
      .sigs = &sigs,
      .structs = &structs,
      .enums = &enums,
      .consts = &consts,
      .vars = &vars,
      .scopes = scopes,
      .errors = &errors,
      .curFn = f,
      .uninit = std.StringHashMap(void).init(alloc),
      .null_vars = std.StringHashMap(void).init(alloc),
    };
    if (!f.is_extern) try a.checkStmtList(f.body.items);
    try fnVars.append(vars);
  }

  return .{ .sigs = sigs, .structs = structs, .enums = enums, .consts = consts, .fnVars = fnVars, .errors = errors };
}
