const std = @import("std");
const ast = @import("ast.zig");
const sema = @import("sema.zig");

fn llTy(t: ast.Ty) []const u8 {
  return switch (t) {
    .Int => "i32",
    .Float => "float",
    .Bool => "i1",
    .Char => "i8",
    .Void => "void",
  };
}

const VarInfo = struct { reg: []const u8, ty: ast.Ty };
const Val = struct { s: []const u8, ty: ast.Ty };

const Gen = struct {
  alloc: std.mem.Allocator,
  body: std.ArrayList(u8),
  globals: std.ArrayList(u8),
  tmp: usize = 0,
  label: usize = 0,
  fmt: usize = 0,
  vars: std.StringHashMap(VarInfo),
  sigs: *const std.StringHashMap(sema.FuncSig),
  terminated: bool = false,

  fn init(alloc: std.mem.Allocator, sigs: *const std.StringHashMap(sema.FuncSig)) Gen {
    return .{
      .alloc = alloc,
      .body = std.ArrayList(u8).init(alloc),
      .globals = std.ArrayList(u8).init(alloc),
      .vars = std.StringHashMap(VarInfo).init(alloc),
      .sigs = sigs,
    };
  }

  fn newTmp(self: *Gen) ![]const u8 {
    const n = try std.fmt.allocPrint(self.alloc, "%t{d}", .{self.tmp});
    self.tmp += 1;
    return n;
  }

  fn newLabel(self: *Gen) ![]const u8 {
    const n = try std.fmt.allocPrint(self.alloc, "bb{d}", .{self.label});
    self.label += 1;
    return n;
  }

  fn emit(self: *Gen, comptime fmt: []const u8, args: anytype) !void {
    try self.body.writer().print(fmt, args);
  }

  fn emitGlobal(self: *Gen, comptime fmt: []const u8, args: anytype) !void {
    try self.globals.writer().print(fmt, args);
  }

  fn emitStmtList(self: *Gen, stmts: []*ast.Stmt) anyerror!void {
    for (stmts) |s| {
      if (self.terminated) return;
      try self.emitStmt(s);
    }
  }

  fn emitStmt(self: *Gen, s: *ast.Stmt) anyerror!void {
    switch (s.kind) {
      .let, .assign => {
        const v = try self.emitExpr(s.value.?);
        const vi = self.vars.get(s.name) orelse {
          return;
        };
        try self.emit("  store {s} {s}, ptr {s}\n", .{ llTy(vi.ty), v.s, vi.reg });
      },
      .expr_stmt => {
        _ = try self.emitExpr(s.value.?);
      },
      .return_ => {
        if (s.value) |ve| {
          const v = try self.emitExpr(ve);
          try self.emit("  ret {s} {s}\n", .{ llTy(v.ty), v.s });
        } else {
          try self.emit("  ret void\n", .{});
        }
        self.terminated = true;
      },
      .if_ => {
        const cond = try self.emitExpr(s.cond.?);
        const lt = try self.newLabel();
        const le = try self.newLabel();
        const lend = try self.newLabel();
        const else_label = if (s.else_body != null) le else lend;
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond.s, lt, else_label });
        try self.emit("{s}:\n", .{lt});
        self.terminated = false;
        try self.emitStmtList(s.then.items);
        if (!self.terminated) try self.emit("  br label %{s}\n", .{lend});
        if (s.else_body) |eb| {
          try self.emit("{s}:\n", .{le});
          self.terminated = false;
          try self.emitStmtList(eb.items);
          if (!self.terminated) try self.emit("  br label %{s}\n", .{lend});
        }
        try self.emit("{s}:\n", .{lend});
        self.terminated = false;
      },
      .while_ => {
        const lcond = try self.newLabel();
        const lbody = try self.newLabel();
        const lend = try self.newLabel();
        try self.emit("  br label %{s}\n", .{lcond});
        try self.emit("{s}:\n", .{lcond});
        self.terminated = false;
        const cond = try self.emitExpr(s.cond.?);
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond.s, lbody, lend });
        try self.emit("{s}:\n", .{lbody});
        self.terminated = false;
        try self.emitStmtList(s.then.items);
        if (!self.terminated) try self.emit("  br label %{s}\n", .{lcond});
        try self.emit("{s}:\n", .{lend});
        self.terminated = false;
      },
    }
  }

  fn emitExpr(self: *Gen, e: *ast.Expr) anyerror!Val {
    switch (e.kind) {
      .int_lit => {
        const s = try std.fmt.allocPrint(self.alloc, "{d}", .{e.ival});
        return .{ .s = s, .ty = .Int };
      },
      .float_lit => {
        const s = try std.fmt.allocPrint(self.alloc, "{d:.6}", .{e.fval});
        return .{ .s = s, .ty = .Float };
      },
      .bool_lit => {
        return .{ .s = if (e.bval) "true" else "false", .ty = .Bool };
      },
      .char_lit => {
        const s = try std.fmt.allocPrint(self.alloc, "{d}", .{e.ival});
        return .{ .s = s, .ty = .Char };
      },
      .ident => {
        const vi = self.vars.get(e.text) orelse return .{ .s = "0", .ty = .Int };
        const t = try self.newTmp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, llTy(vi.ty), vi.reg });
        return .{ .s = t, .ty = vi.ty };
      },
      .unary => {
        const v = try self.emitExpr(e.operand.?);
        const t = try self.newTmp();
        if (e.op == .neg) {
          if (v.ty == .Float) {
            try self.emit("  {s} = fsub float 0.0, {s}\n", .{ t, v.s });
            return .{ .s = t, .ty = .Float };
          }
          try self.emit("  {s} = sub {s} 0, {s}\n", .{ t, llTy(v.ty), v.s });
          return .{ .s = t, .ty = v.ty };
        }
        try self.emit("  {s} = xor i1 {s}, true\n", .{ t, v.s });
        return .{ .s = t, .ty = .Bool };
      },
      .binary => {
        const l = try self.emitExpr(e.lhs.?);
        const r = try self.emitExpr(e.rhs.?);
        const t = try self.newTmp();
        switch (e.op) {
          .add, .sub, .mul, .div, .mod => {
            if (l.ty == .Float) {
              const ins: []const u8 = switch (e.op) {
                .add => "fadd",
                .sub => "fsub",
                .mul => "fmul",
                .div => "fdiv",
                else => "frem",
              };
              try self.emit("  {s} = {s} float {s}, {s}\n", .{ t, ins, l.s, r.s });
              return .{ .s = t, .ty = .Float };
            }
            const ins: []const u8 = switch (e.op) {
              .add => "add",
              .sub => "sub",
              .mul => "mul",
              .div => "sdiv",
              else => "srem",
            };
            try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, ins, llTy(l.ty), l.s, r.s });
            return .{ .s = t, .ty = l.ty };
          },
          .eq, .ne, .lt, .le, .gt, .ge => {
            if (l.ty == .Float) {
              const pred: []const u8 = switch (e.op) {
                .eq => "oeq",
                .ne => "one",
                .lt => "olt",
                .le => "ole",
                .gt => "ogt",
                else => "oge",
              };
              try self.emit("  {s} = fcmp {s} float {s}, {s}\n", .{ t, pred, l.s, r.s });
            } else if (l.ty == .Bool) {
              const pred: []const u8 = if (e.op == .eq) "eq" else "ne";
              try self.emit("  {s} = icmp {s} i1 {s}, {s}\n", .{ t, pred, l.s, r.s });
            } else {
              const pred: []const u8 = switch (e.op) {
                .eq => "eq",
                .ne => "ne",
                .lt => "slt",
                .le => "sle",
                .gt => "sgt",
                else => "sge",
              };
              try self.emit("  {s} = icmp {s} {s} {s}, {s}\n", .{ t, pred, llTy(l.ty), l.s, r.s });
            }
            return .{ .s = t, .ty = .Bool };
          },
          .and_, .or_ => {
            const ins: []const u8 = if (e.op == .and_) "and" else "or";
            try self.emit("  {s} = {s} i1 {s}, {s}\n", .{ t, ins, l.s, r.s });
            return .{ .s = t, .ty = .Bool };
          },
          else => return .{ .s = "0", .ty = .Int },
        }
      },
      .call => {
        if (std.mem.eql(u8, e.text, "print")) {
          const v = try self.emitExpr(e.args.items[0]);
          const id = self.fmt;
          self.fmt += 1;
          if (v.ty == .Float) {
            const dbl = try self.newTmp();
            try self.emit("  {s} = fpext float {s} to double\n", .{ dbl, v.s });
            try self.emitGlobal("  @.fmt{d} = private unnamed_addr constant [6 x i8] c\"%.6f\\0A\\00\"\n", .{id});
            try self.emit("  %tp{d} = call i32 (ptr, ...) @printf(ptr @.fmt{d}, double {s})\n", .{ id, id, dbl });
          } else if (v.ty == .Bool) {
            const z = try self.newTmp();
            try self.emit("  {s} = zext i1 {s} to i32\n", .{ z, v.s });
            try self.emitGlobal("  @.fmt{d} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{id});
            try self.emit("  %tp{d} = call i32 (ptr, ...) @printf(ptr @.fmt{d}, i32 {s})\n", .{ id, id, z });
          } else if (v.ty == .Char) {
            const z = try self.newTmp();
            try self.emit("  {s} = zext i8 {s} to i32\n", .{ z, v.s });
            try self.emitGlobal("  @.fmt{d} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{id});
            try self.emit("  %tp{d} = call i32 (ptr, ...) @printf(ptr @.fmt{d}, i32 {s})\n", .{ id, id, z });
          } else {
            try self.emitGlobal("  @.fmt{d} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{id});
            try self.emit("  %tp{d} = call i32 (ptr, ...) @printf(ptr @.fmt{d}, i32 {s})\n", .{ id, id, v.s });
          }
          return .{ .s = "0", .ty = .Void };
        }
        const sig = self.sigs.get(e.text) orelse return .{ .s = "0", .ty = .Int };
        var arg_buf = std.ArrayList(u8).init(self.alloc);
        for (e.args.items, 0..) |a, i| {
          const v = try self.emitExpr(a);
          if (i > 0) try arg_buf.appendSlice(", ");
          try arg_buf.writer().print("{s} {s}", .{ llTy(v.ty), v.s });
        }
        const t = try self.newTmp();
        if (sig.retTy == .Void) {
          try self.emit("  call void @{s}({s})\n", .{ e.text, arg_buf.items });
          return .{ .s = "0", .ty = .Void };
        }
        try self.emit("  {s} = call {s} @{s}({s})\n", .{ t, llTy(sig.retTy), e.text, arg_buf.items });
        return .{ .s = t, .ty = sig.retTy };
      },
    }
  }

  fn collectLets(self: *Gen, stmts: []*ast.Stmt, fnVars: *const std.StringHashMap(ast.Ty)) anyerror!void {
    for (stmts) |s| {
      switch (s.kind) {
        .let => {
          if (self.vars.contains(s.name)) continue;
          const ty = fnVars.get(s.name) orelse ast.Ty.Int;
          const reg = try std.fmt.allocPrint(self.alloc, "%v_{s}", .{s.name});
          try self.emit("  {s} = alloca {s}\n", .{ reg, llTy(ty) });
          try self.vars.put(s.name, .{ .reg = reg, .ty = ty });
        },
        .if_ => {
          try self.collectLets(s.then.items, fnVars);
          if (s.else_body) |eb| try self.collectLets(eb.items, fnVars);
        },
        .while_ => try self.collectLets(s.then.items, fnVars),
        else => {},
      }
    }
  }

  fn emitFunction(self: *Gen, f: *ast.Function, fnVars: *const std.StringHashMap(ast.Ty)) anyerror![]const u8 {
    self.body.clearRetainingCapacity();
    self.vars.clearRetainingCapacity();
    self.tmp = 0;
    self.label = 0;
    self.terminated = false;

    if (f.is_extern) {
      try self.emit("declare {s} @{s}(", .{ llTy(f.retTy), f.name });
      for (f.params.items, 0..) |p, i| {
        if (i > 0) try self.emit(", ", .{});
        try self.emit("{s}", .{llTy(p.ty)});
      }
      try self.emit(")\n", .{});
      return self.body.toOwnedSlice();
    }

    try self.emit("define {s} @{s}(", .{ llTy(f.retTy), f.name });
    for (f.params.items, 0..) |p, i| {
      if (i > 0) try self.emit(", ", .{});
      try self.emit("{s} %p_{s}", .{ llTy(p.ty), p.name });
    }
    try self.emit(") {{\n", .{});
    try self.emit("entry:\n", .{});

    for (f.params.items) |p| {
      const reg = try std.fmt.allocPrint(self.alloc, "%v_{s}", .{p.name});
      try self.emit("  {s} = alloca {s}\n", .{ reg, llTy(p.ty) });
      try self.emit("  store {s} %p_{s}, ptr {s}\n", .{ llTy(p.ty), p.name, reg });
      try self.vars.put(p.name, .{ .reg = reg, .ty = p.ty });
    }

    try self.collectLets(f.body.items, fnVars);
    try self.emitStmtList(f.body.items);

    if (!self.terminated) {
      if (f.retTy == .Void) {
        try self.emit("  ret void\n", .{});
      } else if (f.retTy == .Float) {
        try self.emit("  ret float 0.0\n", .{});
      } else {
        try self.emit("  ret {s} 0\n", .{llTy(f.retTy)});
      }
    }
    try self.emit("}}\n", .{});
    return self.body.toOwnedSlice();
  }
};

pub fn generate(alloc: std.mem.Allocator, funcs: []ast.Function, checked: *const sema.Checked) anyerror![]u8 {
  var g = Gen.init(alloc, &checked.sigs);
  var fn_texts = std.ArrayList([]const u8).init(alloc);
  for (funcs, 0..) |*f, idx| {
    const text = try g.emitFunction(f, &checked.fnVars.items[idx]);
    try fn_texts.append(text);
  }

  var out = std.ArrayList(u8).init(alloc);
  const w = out.writer();
  try w.writeAll("; Shrike compiler: LLVM IR output\n");
  try w.writeAll("target datalayout = \"e-m:w-p270:32:32-p271:32:64-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128\"\n");
  try w.writeAll("target triple = \"x86_64-unknown-windows-gnu\"\n\n");
  try w.writeAll("declare i32 @printf(ptr, ...)\n\n");
  for (fn_texts.items) |text| {
    try w.writeAll(text);
    try w.writeAll("\n");
  }
  try w.writeAll(g.globals.items);
  return out.toOwnedSlice();
}




