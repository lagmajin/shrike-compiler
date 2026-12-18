const std = @import("std");
const ast = @import("ast.zig");

pub const FuncSig = struct {
  params: []ast.Ty,
  retTy: ast.Ty,
};

pub const Checked = struct {
  sigs: std.StringHashMap(FuncSig),
  fnVars: std.ArrayList(std.StringHashMap(ast.Ty)),
  errors: std.ArrayList([]const u8),
};

const Analyzer = struct {
  alloc: std.mem.Allocator,
  sigs: *const std.StringHashMap(FuncSig),
  vars: *std.StringHashMap(ast.Ty),
  errors: *std.ArrayList([]const u8),
  curFn: *const ast.Function,

  fn err(self: *Analyzer, msg: []const u8) void {
    self.errors.append(msg) catch {};
  }

  fn checkExpr(self: *Analyzer, e: *ast.Expr) anyerror!ast.Ty {
    switch (e.kind) {
      .int_lit => return .Int,
      .float_lit => return .Float,
      .bool_lit => return .Bool,
      .char_lit => return .Char,
      .ident => {
        if (self.vars.get(e.text)) |t| return t;
        self.err("undefined variable");
        return .Int;
      },
      .unary => {
        if (e.op == .addr) {
          if (e.operand.?.kind != .ident) {
            self.err("address-of '&' requires a variable");
            return .PtrInt;
          }
          const t = try self.checkExpr(e.operand.?);
          return ast.ptrTo(t);
        }
        if (e.op == .deref) {
          const t = try self.checkExpr(e.operand.?);
          const elem = ast.elemTy(t) orelse {
            self.err("cannot dereference non-pointer type");
            return .Int;
          };
          if (elem == .Void) {
            self.err("cannot dereference 'void*'");
            return .Int;
          }
          return elem;
        }
        const t = try self.checkExpr(e.operand.?);
        if (e.op == .neg) {
          if (t != .Int and t != .Float) {
            self.err("unary '-' requires int or float");
            return .Int;
          }
          return t;
        }
        if (e.op == .not) {
          if (t != .Bool) self.err("unary '!' requires bool");
          return .Bool;
        }
        return t;
      },
      .binary => {
        const lt = try self.checkExpr(e.lhs.?);
        const rt = try self.checkExpr(e.rhs.?);
        switch (e.op) {
          .add, .sub, .mul, .div, .mod => {
            if (lt != rt or (lt != .Int and lt != .Float)) {
              self.err("arithmetic operands must have the same numeric type");
              return lt;
            }
            return lt;
          },
          .eq, .ne => {
            if (lt != rt) self.err("comparison operands must have the same type");
            return .Bool;
          },
          .lt, .le, .gt, .ge => {
            if (lt != rt or (lt != .Int and lt != .Float)) {
              self.err("ordering comparison requires int or float operands of the same type");
            }
            return .Bool;
          },
          .and_, .or_ => {
            if (lt != .Bool or rt != .Bool) {
              self.err("logical operators '&&' and '||' require bool operands");
            }
            return .Bool;
          },
          else => return .Bool,
        }
      },
      .call => {
        if (std.mem.eql(u8, e.text, "print")) {
          if (e.args.items.len != 1) {
            self.err("print expects exactly one argument");
            return .Void;
          }
          const at = try self.checkExpr(e.args.items[0]);
          if (at != .Int and at != .Float and at != .Bool) {
            self.err("print argument must be int, float, or bool");
          }
          return .Void;
        }
        const sig = self.sigs.get(e.text) orelse {
          self.err("call to undefined function");
          return .Int;
        };
        if (e.args.items.len != sig.params.len) {
          self.err("wrong number of arguments in function call");
          return sig.retTy;
        }
        for (e.args.items, 0..) |a, i| {
          const at = try self.checkExpr(a);
          if (at != sig.params[i]) self.err("argument type mismatch in function call");
        }
        return sig.retTy;
      },
    }
  }

  fn checkStmtList(self: *Analyzer, stmts: []*ast.Stmt) anyerror!void {
    for (stmts) |s| {
      try self.checkStmt(s);
    }
  }

  fn checkStmt(self: *Analyzer, s: *ast.Stmt) anyerror!void {
    switch (s.kind) {
      .let => {
        const t = try self.checkExpr(s.value.?);
        if (self.vars.contains(s.name)) self.err("redefinition of variable");
        try self.vars.put(s.name, t);
      },
      .assign => {
        if (s.target) |tgt| {
          const vt = try self.checkExpr(tgt);
          const t = try self.checkExpr(s.value.?);
          if (t != vt) self.err("assignment type mismatch");
          return;
        }
        const vt = self.vars.get(s.name) orelse {
          self.err("assignment to undeclared variable");
          return;
        };
        const t = try self.checkExpr(s.value.?);
        if (t != vt) self.err("assignment type mismatch");
      },
      .if_ => {
        const ct = try self.checkExpr(s.cond.?);
        if (ct != .Bool) self.err("if condition must be bool");
        try self.checkStmtList(s.then.items);
        if (s.else_body) |eb| try self.checkStmtList(eb.items);
      },
      .while_ => {
        const ct = try self.checkExpr(s.cond.?);
        if (ct != .Bool) self.err("while condition must be bool");
        try self.checkStmtList(s.then.items);
      },
      .return_ => {
        if (s.value) |v| {
          const t = try self.checkExpr(v);
          if (self.curFn.retTy == .Void) {
            self.err("void function cannot return a value");
          } else if (t != self.curFn.retTy) {
            self.err("return type mismatch");
          }
        } else {
          if (self.curFn.retTy != .Void) self.err("non-void function must return a value");
        }
      },
      .expr_stmt => {
        _ = try self.checkExpr(s.value.?);
      },
    }
  }
};

pub fn analyze(alloc: std.mem.Allocator, funcs: *std.ArrayList(ast.Function)) anyerror!Checked {
  var sigs = std.StringHashMap(FuncSig).init(alloc);
  var errors = std.ArrayList([]const u8).init(alloc);
  var fnVars = std.ArrayList(std.StringHashMap(ast.Ty)).init(alloc);

  for (funcs.items) |*f| {
    const pslice = try alloc.alloc(ast.Ty, f.params.items.len);
    for (f.params.items, 0..) |p, i| pslice[i] = p.ty;
    if (sigs.contains(f.name)) {
      try errors.append("duplicate function definition");
    }
    try sigs.put(f.name, .{ .params = pslice, .retTy = f.retTy });
  }

  for (funcs.items) |*f| {
    var vars = std.StringHashMap(ast.Ty).init(alloc);
    for (f.params.items) |p| {
      try vars.put(p.name, p.ty);
    }
    var a = Analyzer{
      .alloc = alloc,
      .sigs = &sigs,
      .vars = &vars,
      .errors = &errors,
      .curFn = f,
    };
    for (f.params.items) |p| {
      _ = p;
    }
    if (!f.is_extern) try a.checkStmtList(f.body.items);
    try fnVars.append(vars);
  }

  return .{ .sigs = sigs, .fnVars = fnVars, .errors = errors };
}

