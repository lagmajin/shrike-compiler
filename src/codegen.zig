const std = @import("std");
const ast = @import("ast.zig");
const sema = @import("sema.zig");

const VarInfo = struct { reg: []const u8, ty: ast.Ty };
const DropEntry = struct { name: []const u8, reg: []const u8, ty: ast.Ty };
const Val = struct { s: []const u8, ty: ast.Ty };
const LoopCtx = struct { brk: []const u8, cont: []const u8, body_scope: usize };

fn formatDouble(alloc: std.mem.Allocator, v: f64) ![]const u8 {
  const raw = try std.fmt.allocPrint(alloc, "{e}", .{v});
  const epos = std.mem.indexOfScalar(u8, raw, 'e') orelse return raw;
  var out = std.ArrayList(u8).init(alloc);
  const mant = raw[0..epos];
  try out.appendSlice(mant);
  if (std.mem.indexOfScalar(u8, mant, '.') == null) try out.appendSlice(".0");
  try out.append('e');
  var exp = raw[epos + 1 ..];
  var neg = false;
  if (exp.len > 0 and (exp[0] == '-' or exp[0] == '+')) {
    neg = exp[0] == '-';
    exp = exp[1..];
  }
  try out.append(if (neg) '-' else '+');
  if (exp.len == 1) try out.append('0');
  try out.appendSlice(exp);
  return out.toOwnedSlice();
}

fn appendEscapedByte(out: *std.ArrayList(u8), ch: u8) !void {
  const hex = "0123456789ABCDEF";
  try out.append('\\');
  try out.append(hex[ch >> 4]);
  try out.append(hex[ch & 0xF]);
}

fn intWidth(t: ast.Ty) ?u32 {
  return switch (t.kind) {
    .Char => 8,
    .Short, .UShort => 16,
    .Int, .UInt => 32,
    .Int64, .UInt64 => 64,
    else => null,
  };
}

fn isSignedIntKind(t: ast.Ty) bool {
  return t.kind == .Int or t.kind == .Short or t.kind == .Int64;
}

fn isIntKind(t: ast.Ty) bool {
  return t.ptr_depth == 0 and (t.kind == .Int or t.kind == .UInt or t.kind == .Short or
    t.kind == .UShort or t.kind == .Int64 or t.kind == .UInt64 or t.kind == .Char);
}

fn isFpKind(t: ast.Ty) bool {
  return t.ptr_depth == 0 and (t.kind == .Float or t.kind == .Double);
}

const Gen = struct {
  alloc: std.mem.Allocator,
  body: std.ArrayList(u8),
  globals: std.ArrayList(u8),
  tmp: usize = 0,
  label: usize = 0,
  fmt: usize = 0,
  str_id: usize = 0,
  dbg_id: usize = 0,
  scopes: std.ArrayList(std.StringHashMap(VarInfo)),
  let_regs: std.AutoHashMap(usize, []const u8),
  let_n: usize = 0,
  drop_scopes: std.ArrayList(std.ArrayList(DropEntry)),
  moved: std.StringHashMap(void),
  sigs: *const std.StringHashMap(sema.FuncSig),
  structs: *const std.StringHashMap(sema.StructInfo),
  consts: *const std.StringHashMap(ast.ConstDecl),
  loops: std.ArrayList(LoopCtx),
  terminated: bool = false,
  prefix: []const u8 = "",
  debug: bool = false,

  fn init(
    alloc: std.mem.Allocator,
    sigs: *const std.StringHashMap(sema.FuncSig),
    structs: *const std.StringHashMap(sema.StructInfo),
    consts: *const std.StringHashMap(ast.ConstDecl),
  ) Gen {
    return .{
      .alloc = alloc,
      .body = std.ArrayList(u8).init(alloc),
      .globals = std.ArrayList(u8).init(alloc),
      .scopes = std.ArrayList(std.StringHashMap(VarInfo)).init(alloc),
      .let_regs = std.AutoHashMap(usize, []const u8).init(alloc),
      .drop_scopes = std.ArrayList(std.ArrayList(DropEntry)).init(alloc),
      .moved = std.StringHashMap(void).init(alloc),
      .sigs = sigs,
      .structs = structs,
      .consts = consts,
      .loops = std.ArrayList(LoopCtx).init(alloc),
    };
  }

  fn llTy(self: *Gen, t: ast.Ty) anyerror![]const u8 {
    if (t.ptr_depth > 0) return "ptr";
    if (t.kind == .NullPtr) return "ptr";
    switch (t.kind) {
      .Int, .UInt => return "i32",
      .Short, .UShort => return "i16",
      .Int64, .UInt64 => return "i64",
      .Float => return "float",
      .Double => return "double",
      .Bool => return "i1",
      .Char => return "i8",
      .Void => return "void",
      .NullPtr => return "ptr",
      .Array => {
        const et = t.elemOf().?;
        const es = try self.llTy(et);
        return try std.fmt.allocPrint(self.alloc, "[{d} x {s}]", .{ t.array_len, es });
      },
      .Struct => {
        const si = self.structs.get(t.name) orelse return "{}";
        var out = std.ArrayList(u8).init(self.alloc);
        try out.append('{');
        for (si.fields, 0..) |f, i| {
          if (i > 0) try out.appendSlice(", ");
          const ft = try self.llTy(f.ty);
          try out.appendSlice(ft);
        }
        try out.append('}');
        return out.toOwnedSlice();
      },
    }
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

  fn fmtName(self: *Gen, id: usize) ![]const u8 {
    return try std.fmt.allocPrint(self.alloc, "@.fmt_{s}_{d}", .{ self.prefix, id });
  }

  fn fieldIndex(self: *Gen, sname: []const u8, fname: []const u8) ?usize {
    const si = self.structs.get(sname) orelse return null;
    for (si.fields, 0..) |f, i| {
      if (std.mem.eql(u8, f.name, fname)) return i;
    }
    return null;
  }

  fn emitCast(self: *Gen, v: Val, dst: ast.Ty) anyerror!Val {
    if (v.ty.eql(dst)) return v;
    if (v.ty.kind == .NullPtr and dst.ptr_depth > 0) return .{ .s = v.s, .ty = dst };
    if (v.ty.ptr_depth > 0 and dst.ptr_depth > 0) return .{ .s = v.s, .ty = dst };
    if (v.ty.ptr_depth > 0 and ast.isInteger(dst)) {
      const t = try self.newTmp();
      const dt = try self.llTy(dst);
      try self.emit("  {s} = ptrtoint ptr {s} to {s}\n", .{ t, v.s, dt });
      return .{ .s = t, .ty = dst };
    }
    if (ast.isInteger(v.ty) and dst.ptr_depth > 0) {
      const t = try self.newTmp();
      const st = try self.llTy(v.ty);
      try self.emit("  {s} = inttoptr {s} {s} to ptr\n", .{ t, st, v.s });
      return .{ .s = t, .ty = dst };
    }
    const src_int = isIntKind(v.ty);
    const dst_int = isIntKind(dst);
    const src_fp = isFpKind(v.ty);
    const dst_fp = isFpKind(dst);
    const t = try self.newTmp();
    const st = try self.llTy(v.ty);
    const dt = try self.llTy(dst);
    if (src_int and dst_int) {
      const sw = intWidth(v.ty) orelse 32;
      const dw = intWidth(dst) orelse 32;
      if (sw == dw) return .{ .s = v.s, .ty = dst };
      if (dw > sw) {
        const ins: []const u8 = if (isSignedIntKind(v.ty)) "sext" else "zext";
        try self.emit("  {s} = {s} {s} {s} to {s}\n", .{ t, ins, st, v.s, dt });
      } else {
        try self.emit("  {s} = trunc {s} {s} to {s}\n", .{ t, st, v.s, dt });
      }
      return .{ .s = t, .ty = dst };
    }
    if (src_int and dst_fp) {
      const ins: []const u8 = if (isSignedIntKind(v.ty)) "sitofp" else "uitofp";
      try self.emit("  {s} = {s} {s} {s} to {s}\n", .{ t, ins, st, v.s, dt });
      return .{ .s = t, .ty = dst };
    }
    if (src_fp and dst_int) {
      const ins: []const u8 = if (isSignedIntKind(dst)) "fptosi" else "fptoui";
      try self.emit("  {s} = {s} {s} {s} to {s}\n", .{ t, ins, st, v.s, dt });
      return .{ .s = t, .ty = dst };
    }
    if (src_fp and dst_fp) {
      const sw: u32 = if (v.ty.kind == .Double) 64 else 32;
      const dw: u32 = if (dst.kind == .Double) 64 else 32;
      if (sw == dw) return .{ .s = v.s, .ty = dst };
      const ins: []const u8 = if (dw > sw) "fpext" else "fptrunc";
      try self.emit("  {s} = {s} {s} {s} to {s}\n", .{ t, ins, st, v.s, dt });
      return .{ .s = t, .ty = dst };
    }
    return .{ .s = v.s, .ty = dst };
  }

  fn pushScope(self: *Gen) !void {
    try self.scopes.append(std.StringHashMap(VarInfo).init(self.alloc));
    try self.drop_scopes.append(std.ArrayList(DropEntry).init(self.alloc));
  }

  fn popScope(self: *Gen) void {
    _ = self.scopes.pop();
    _ = self.drop_scopes.pop();
  }

  fn isDroppable(self: *Gen, ty: ast.Ty) bool {
    if (ty.ptr_depth != 0) return false;
    if (ty.kind != .Struct) return false;
    if (ty.name.len == 0) return false;
    const drop_name = std.fmt.allocPrint(self.alloc, "drop_{s}", .{ty.name}) catch return false;
    return self.sigs.contains(drop_name);
  }

  fn emitScopeDrops(self: *Gen) !void {
    if (self.drop_scopes.items.len == 0) return;
    const top = &self.drop_scopes.items[self.drop_scopes.items.len - 1];
    var i = top.items.len;
    while (i > 0) {
      i -= 1;
      const de = top.items[i];
      if (self.moved.contains(de.name)) continue;
      if (!self.isDroppable(de.ty)) continue;
      const drop_name = try std.fmt.allocPrint(self.alloc, "drop_{s}", .{de.ty.name});
      try self.emit("  call void @{s}(ptr {s})\n", .{ drop_name, de.reg });
    }
  }

  fn emitScopeDropsDownTo(self: *Gen, min_depth: usize) !void {
    var si = self.drop_scopes.items.len;
    while (si > min_depth) {
      si -= 1;
      const top = &self.drop_scopes.items[si];
      var i = top.items.len;
      while (i > 0) {
        i -= 1;
        const de = top.items[i];
        if (self.moved.contains(de.name)) continue;
        if (!self.isDroppable(de.ty)) continue;
        const drop_name = try std.fmt.allocPrint(self.alloc, "drop_{s}", .{de.ty.name});
        try self.emit("  call void @{s}(ptr {s})\n", .{ drop_name, de.reg });
      }
    }
  }

  fn collectMovedStmt(self: *Gen, s: *ast.Stmt) void {
    switch (s.kind) {
      .let, .assign, .expr_stmt => {
        if (s.value) |v| self.collectMovedExpr(v);
      },
      .return_ => {
        if (s.value) |v| self.collectMovedExpr(v);
      },
      .if_ => {
        if (s.cond) |c| self.collectMovedExpr(c);
        for (s.then.items) |st| self.collectMovedStmt(st);
        if (s.else_body) |eb| for (eb.items) |st| self.collectMovedStmt(st);
      },
      .while_ => {
        if (s.cond) |c| self.collectMovedExpr(c);
        for (s.then.items) |st| self.collectMovedStmt(st);
      },
      .for_ => {
        if (s.init_stmt) |i| self.collectMovedStmt(i);
        if (s.cond) |c| self.collectMovedExpr(c);
        for (s.then.items) |st| self.collectMovedStmt(st);
        if (s.step_stmt) |st| self.collectMovedStmt(st);
      },
      else => {},
    }
  }

  fn collectMovedExpr(self: *Gen, e: *ast.Expr) void {
    switch (e.kind) {
      .ident => { _ = self.moved.put(e.text, {}) catch {}; },
      .unary => {
        // &x does not move x; other unary ops produce new values.
      },
      .binary => {},
      .call => {
        // copy_* functions do not move their arguments (they produce a copy).
        if (!std.mem.startsWith(u8, e.text, "copy_")) {
          for (e.args.items) |a| self.collectMovedExpr(a);
        }
      },
      .field_access => {},
      .index => {},
      .cast => {},
      .struct_lit => {
        for (e.args.items) |a| self.collectMovedExpr(a);
      },
      .array_lit => {
        for (e.args.items) |a| self.collectMovedExpr(a);
      },
      else => {},
    }
  }

  fn emitAllScopeDrops(self: *Gen) !void {
    var si = self.drop_scopes.items.len;
    while (si > 0) {
      si -= 1;
      const top = &self.drop_scopes.items[si];
      var i = top.items.len;
      while (i > 0) {
        i -= 1;
        const de = top.items[i];
        if (self.moved.contains(de.name)) continue;
        if (!self.isDroppable(de.ty)) continue;
        const drop_name = try std.fmt.allocPrint(self.alloc, "drop_{s}", .{de.ty.name});
        try self.emit("  call void @{s}(ptr {s})\n", .{ drop_name, de.reg });
      }
    }
  }
  fn findVar(self: *Gen, name: []const u8) ?VarInfo {
    var i = self.scopes.items.len;
    while (i > 0) {
      i -= 1;
      if (self.scopes.items[i].get(name)) |vi| return vi;
    }
    return null;
  }

  fn defineVar(self: *Gen, name: []const u8, vi: VarInfo) !void {
    try self.scopes.items[self.scopes.items.len - 1].put(name, vi);
  }

  fn emitStmtList(self: *Gen, stmts: []*ast.Stmt) anyerror!void {
    try self.pushScope();
    defer self.popScope();
    for (stmts) |s| {
      if (self.terminated) return;
      try self.emitStmt(s);
    }
    if (!self.terminated) try self.emitScopeDrops();
  }

  fn emitStmt(self: *Gen, s: *ast.Stmt) anyerror!void {
    switch (s.kind) {
      .let => {
        const reg = self.let_regs.get(@intFromPtr(s)) orelse
          try std.fmt.allocPrint(self.alloc, "%v_{s}", .{s.name});
        const lty = s.ty orelse ast.tyInt;
        if (s.value) |val| {
          const v = try self.emitExpr(val);
          const ty = try self.llTy(lty);
          try self.emit("  store {s} {s}, ptr {s}\n", .{ ty, v.s, reg });
        }
        try self.defineVar(s.name, .{ .reg = reg, .ty = lty });
        if (self.isDroppable(lty) and self.drop_scopes.items.len > 0) {
          const top = &self.drop_scopes.items[self.drop_scopes.items.len - 1];
          try top.append(.{ .name = s.name, .reg = reg, .ty = lty });
        }
      },
      .assign => {
        if (s.target) |tgt| {
          const v = try self.emitExpr(s.value.?);
          const ty = try self.llTy(v.ty);
          if (tgt.kind == .unary and tgt.op == .deref) {
            const pv = try self.emitExpr(tgt.operand.?);
            try self.emit("  store {s} {s}, ptr {s}\n", .{ ty, v.s, pv.s });
          } else if (tgt.kind == .field_access) {
            const addr = try self.emitFieldAddr(tgt);
            try self.emit("  store {s} {s}, ptr {s}\n", .{ ty, v.s, addr });
          } else if (tgt.kind == .index) {
            const addr = try self.emitIndexAddr(tgt);
            try self.emit("  store {s} {s}, ptr {s}\n", .{ ty, v.s, addr });
          }
          return;
        }
        const v = try self.emitExpr(s.value.?);
        const vi = self.findVar(s.name) orelse return;
        const ty = try self.llTy(vi.ty);
        try self.emit("  store {s} {s}, ptr {s}\n", .{ ty, v.s, vi.reg });
      },
      .expr_stmt => {
        _ = try self.emitExpr(s.value.?);
      },
      .return_ => {
        var ret_val: ?Val = null;
        if (s.value) |ve| {
          ret_val = try self.emitExpr(ve);
        }
        try self.emitAllScopeDrops();
        if (ret_val) |rv| {
          const ty = try self.llTy(rv.ty);
          try self.emit("  ret {s} {s}\n", .{ ty, rv.s });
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
        try self.loops.append(.{ .brk = lend, .cont = lcond, .body_scope = self.scopes.items.len });
        try self.emitStmtList(s.then.items);
        _ = self.loops.pop();
        if (!self.terminated) try self.emit("  br label %{s}\n", .{lcond});
        try self.emit("{s}:\n", .{lend});
        self.terminated = false;
      },
      .for_ => {
        try self.pushScope();
        defer self.popScope();
        if (s.init_stmt) |istmt| try self.emitStmt(istmt);
        const lcond = try self.newLabel();
        const lbody = try self.newLabel();
        const lstep = try self.newLabel();
        const lend = try self.newLabel();
        try self.emit("  br label %{s}\n", .{lcond});
        try self.emit("{s}:\n", .{lcond});
        self.terminated = false;
        if (s.cond) |c| {
          const cv = try self.emitExpr(c);
          try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cv.s, lbody, lend });
        } else {
          try self.emit("  br label %{s}\n", .{lbody});
        }
        try self.emit("{s}:\n", .{lbody});
        self.terminated = false;
        try self.loops.append(.{ .brk = lend, .cont = lstep, .body_scope = self.scopes.items.len });
        try self.emitStmtList(s.then.items);
        _ = self.loops.pop();
        if (!self.terminated) try self.emit("  br label %{s}\n", .{lstep});
        try self.emit("{s}:\n", .{lstep});
        self.terminated = false;
        if (s.step_stmt) |st| try self.emitStmt(st);
        if (!self.terminated) try self.emit("  br label %{s}\n", .{lcond});
        try self.emit("{s}:\n", .{lend});
        self.terminated = false;
        try self.emitScopeDrops();
      },
      .break_ => {
        if (self.loops.items.len > 0) {
          const ctx = self.loops.items[self.loops.items.len - 1];
          try self.emitScopeDropsDownTo(ctx.body_scope);
          try self.emit("  br label %{s}\n", .{ctx.brk});
          self.terminated = true;
        }
      },
      .continue_ => {
        if (self.loops.items.len > 0) {
          const ctx = self.loops.items[self.loops.items.len - 1];
          try self.emitScopeDropsDownTo(ctx.body_scope);
          try self.emit("  br label %{s}\n", .{ctx.cont});
          self.terminated = true;
        }
      },
    }
  }

  fn baseAddr(self: *Gen, e: *ast.Expr) anyerror![]const u8 {
    if (e.kind == .ident) {
      const vi = self.findVar(e.text) orelse return "null";
      return vi.reg;
    }
    if (e.kind == .field_access) return try self.emitFieldAddr(e);
    if (e.kind == .unary and e.op == .deref) {
      const pv = try self.emitExpr(e.operand.?);
      return pv.s;
    }
    if (e.kind == .index) {
      return try self.emitIndexAddr(e);
    }
    const v = try self.emitExpr(e);
    const tmp = try self.newTmp();
    const st = try self.llTy(e.resolved_ty orelse ast.tyInt);
    try self.emit("  {s} = alloca {s}\n", .{ tmp, st });
    try self.emit("  store {s} {s}, ptr {s}\n", .{ st, v.s, tmp });
    return tmp;
  }

  fn emitIndexAddr(self: *Gen, ix: *ast.Expr) anyerror![]const u8 {
    const base = ix.operand.?;
    const bty = base.resolved_ty orelse ast.tyInt;
    const is_array = bty.kind == .Array;
    const is_ptr = bty.ptr_depth > 0 and !(bty.kind == .Void and bty.ptr_depth == 1);
    if (!is_array and !is_ptr) return "null";
    const elem = if (is_array) (bty.elemOf() orelse ast.tyInt) else (ast.elemTy(bty) orelse ast.tyInt);
    var base_ptr: []const u8 = undefined;
    if (is_array) {
      base_ptr = try self.baseAddr(base);
    } else {
      const pv = try self.emitExpr(base);
      base_ptr = pv.s;
    }
    const idxv = try self.emitExpr(ix.rhs.?);
    const et = try self.llTy(elem);
    const it = try self.llTy(idxv.ty);
    const t = try self.newTmp();
    try self.emit("  {s} = getelementptr {s}, ptr {s}, {s} {s}\n", .{ t, et, base_ptr, it, idxv.s });
    return t;
  }

  fn emitFieldAddr(self: *Gen, fe: *ast.Expr) anyerror![]const u8 {
    const base = fe.operand.?;
    const bt = base.resolved_ty orelse ast.tyInt;
    const sname = if (bt.kind == .Struct) bt.name else "";
    const idx = self.fieldIndex(sname, fe.text) orelse 0;
    var base_ptr: []const u8 = "null";
    if (bt.kind == .Struct and bt.ptr_depth == 1) {
      const pv = try self.emitExpr(base);
      base_ptr = pv.s;
    } else {
      // struct value: address of lvalue
      if (base.kind == .ident) {
        const vi = self.findVar(base.text) orelse return "null";
        base_ptr = vi.reg;
      } else if (base.kind == .field_access) {
        base_ptr = try self.emitFieldAddr(base);
      } else if (base.kind == .unary and base.op == .deref) {
        const pv = try self.emitExpr(base.operand.?);
        base_ptr = pv.s;
      } else {
        const v = try self.emitExpr(base);
        const tmp = try self.newTmp();
        const st = try self.llTy(base.resolved_ty.?);
        try self.emit("  {s} = alloca {s}\n", .{ tmp, st });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ st, v.s, tmp });
        base_ptr = tmp;
      }
    }
    const st = try self.llTy(.{ .kind = .Struct, .name = sname });
    const t = try self.newTmp();
    try self.emit("  {s} = getelementptr inbounds {s}, ptr {s}, i32 0, i32 {d}\n", .{ t, st, base_ptr, idx });
    return t;
  }

  fn emitShortCircuit(self: *Gen, e: *ast.Expr) anyerror!Val {
    const is_and = e.op == .and_;
    const l = try self.emitExpr(e.lhs.?);
    const res = try self.newTmp();
    const rhs_lbl = try self.newLabel();
    const end_lbl = try self.newLabel();
    try self.emit("  {s} = alloca i1\n", .{res});
    if (is_and) {
      // false を既定値にし、lhs が真のときだけ rhs ブロックへ分岐する。
      try self.emit("  store i1 false, ptr {s}\n", .{res});
      try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ l.s, rhs_lbl, end_lbl });
    } else {
      // true を既定値にし、lhs が偽のときだけ rhs ブロックへ分岐する。
      try self.emit("  store i1 true, ptr {s}\n", .{res});
      try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ l.s, end_lbl, rhs_lbl });
    }
    try self.emit("{s}:\n", .{rhs_lbl});
    const r = try self.emitExpr(e.rhs.?);
    try self.emit("  store i1 {s}, ptr {s}\n", .{ r.s, res });
    try self.emit("  br label %{s}\n", .{end_lbl});
    try self.emit("{s}:\n", .{end_lbl});
    const v = try self.newTmp();
    try self.emit("  {s} = load i1, ptr {s}\n", .{ v, res });
    return .{ .s = v, .ty = ast.tyBool };
  }

  fn emitExpr(self: *Gen, e: *ast.Expr) anyerror!Val {
    switch (e.kind) {
      .int_lit => {
        const s = try std.fmt.allocPrint(self.alloc, "{d}", .{e.ival});
        return .{ .s = s, .ty = e.resolved_ty orelse ast.tyInt };
      },
      .float_lit => {
        const s = try std.fmt.allocPrint(self.alloc, "{d:.6}", .{e.fval});
        return .{ .s = s, .ty = ast.tyFloat };
      },
      .double_lit => {
        const s = try formatDouble(self.alloc, e.fval);
        return .{ .s = s, .ty = ast.tyDouble };
      },
      .bool_lit => {
        return .{ .s = if (e.bval) "true" else "false", .ty = ast.tyBool };
      },
      .char_lit => {
        const s = try std.fmt.allocPrint(self.alloc, "{d}", .{e.ival});
        return .{ .s = s, .ty = ast.tyChar };
      },
      .null_lit => {
        return .{ .s = "null", .ty = .{ .kind = .NullPtr } };
      },
      .string_lit => {
        const id = self.str_id;
        self.str_id += 1;
        const gname = try std.fmt.allocPrint(self.alloc, "@.str_{s}_{d}", .{ self.prefix, id });
        var buf = std.ArrayList(u8).init(self.alloc);
        var byte_len: usize = 0;
        var i: usize = 0;
        while (i < e.text.len) : (i += 1) {
          var ch: u8 = e.text[i];
          if (e.text[i] == '\\' and i + 1 < e.text.len) {
            i += 1;
            ch = switch (e.text[i]) {
              'n' => 10,
              't' => 9,
              'r' => 13,
              '0' => 0,
              '\\' => '\\',
              '\'' => 0x27,
              '"' => 0x22,
              else => e.text[i],
            };
          }
          if (ch >= 0x20 and ch < 0x7F and ch != '"' and ch != '\\') {
            try buf.append(ch);
          } else {
            try appendEscapedByte(&buf, ch);
          }
          byte_len += 1;
        }
        try buf.appendSlice("\\00");
        byte_len += 1;
        try self.emitGlobal("  {s} = private unnamed_addr constant [{d} x i8] c\"{s}\"\n", .{ gname, byte_len, buf.items });
        return .{ .s = gname, .ty = .{ .kind = .Char, .ptr_depth = 1 } };
      },
      .ident => {
        // Const: inline the stored value expression.
        if (self.consts.get(e.text)) |cd| {
          return try self.emitExpr(cd.value);
        }
        const vi = self.findVar(e.text) orelse return .{ .s = "0", .ty = ast.tyInt };
        const t = try self.newTmp();
        const ty = try self.llTy(vi.ty);
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, ty, vi.reg });
        return .{ .s = t, .ty = vi.ty };
      },
      .unary => {
        if (e.op == .addr) {
          const op = e.operand.?;
          if (op.kind == .ident) {
            if (self.findVar(op.text)) |vi| {
              return .{ .s = vi.reg, .ty = ast.ptrTo(vi.ty) };
            }
            if (self.sigs.contains(op.text)) {
              return .{
                .s = try std.fmt.allocPrint(self.alloc, "@{s}", .{op.text}),
                .ty = .{ .kind = .Void, .ptr_depth = 1 },
              };
            }
          }
          if (op.kind == .field_access) {
            const addr = try self.emitFieldAddr(op);
            const fty = op.resolved_ty orelse ast.tyInt;
            return .{ .s = addr, .ty = ast.ptrTo(fty) };
          }
          if (op.kind == .unary and op.op == .deref) {
            const pv = try self.emitExpr(op.operand.?);
            return .{ .s = pv.s, .ty = pv.ty };
          }
          if (op.kind == .index) {
            const addr = try self.emitIndexAddr(op);
            const fty = op.resolved_ty orelse ast.tyInt;
            return .{ .s = addr, .ty = ast.ptrTo(fty) };
          }
          return .{ .s = "null", .ty = .{ .kind = .Void, .ptr_depth = 1 } };
        }
        if (e.op == .deref) {
          const v = try self.emitExpr(e.operand.?);
          const elem = ast.elemTy(v.ty) orelse return .{ .s = "0", .ty = ast.tyInt };
          const t = try self.newTmp();
          const et = try self.llTy(elem);
          try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, et, v.s });
          return .{ .s = t, .ty = elem };
        }
        const v = try self.emitExpr(e.operand.?);
        const t = try self.newTmp();
        if (e.op == .neg) {
          if (v.ty.ptr_depth == 0 and (v.ty.kind == .Float or v.ty.kind == .Double)) {
            const fp: []const u8 = if (v.ty.kind == .Double) "double" else "float";
            try self.emit("  {s} = fsub {s} 0.0, {s}\n", .{ t, fp, v.s });
            return .{ .s = t, .ty = v.ty };
          }
          const vt = try self.llTy(v.ty);
          try self.emit("  {s} = sub {s} 0, {s}\n", .{ t, vt, v.s });
          return .{ .s = t, .ty = v.ty };
        }
        if (e.op == .bitnot) {
          const vt = try self.llTy(v.ty);
          try self.emit("  {s} = xor {s} {s}, -1\n", .{ t, vt, v.s });
          return .{ .s = t, .ty = v.ty };
        }
        try self.emit("  {s} = xor i1 {s}, true\n", .{ t, v.s });
        return .{ .s = t, .ty = ast.tyBool };
      },
      .binary => {
        if (e.op == .and_ or e.op == .or_) {
          return try self.emitShortCircuit(e);
        }
        const l = try self.emitExpr(e.lhs.?);
        const r = try self.emitExpr(e.rhs.?);
        const t = try self.newTmp();
        switch (e.op) {
          .add, .sub, .mul, .div, .mod => {
            const lptr = l.ty.ptr_depth > 0;
            const rptr = r.ty.ptr_depth > 0;
            if ((e.op == .add or e.op == .sub) and (lptr or rptr)) {
              const pv: Val = if (lptr) l else r;
              const iv: Val = if (lptr) r else l;
              const ptr_ty = pv.ty;
              const elem0 = ast.elemTy(ptr_ty) orelse ast.tyChar;
              var et = try self.llTy(elem0);
              if (std.mem.eql(u8, et, "void")) et = "i8";
              var idx64: []const u8 = undefined;
              if (iv.ty.kind == .Int64 or iv.ty.kind == .UInt64) {
                idx64 = iv.s;
              } else {
                const ext = try self.newTmp();
                const extop: []const u8 = if (isSignedIntKind(iv.ty)) "sext" else "zext";
                const ivt = try self.llTy(iv.ty);
                try self.emit("  {s} = {s} {s} {s} to i64\n", .{ ext, extop, ivt, iv.s });
                idx64 = ext;
              }
              var gep_idx = idx64;
              if (e.op == .sub) {
                const neg = try self.newTmp();
                try self.emit("  {s} = sub i64 0, {s}\n", .{ neg, idx64 });
                gep_idx = neg;
              }
              const q = try self.newTmp();
              try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ q, et, pv.s, gep_idx });
              return .{ .s = q, .ty = ptr_ty };
            }
            if (l.ty.ptr_depth == 0 and (l.ty.kind == .Float or l.ty.kind == .Double)) {
              const fp: []const u8 = if (l.ty.kind == .Double) "double" else "float";
              const ins: []const u8 = switch (e.op) {
                .add => "fadd",
                .sub => "fsub",
                .mul => "fmul",
                .div => "fdiv",
                else => "frem",
              };
              try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, ins, fp, l.s, r.s });
              return .{ .s = t, .ty = l.ty };
            }
            const ins: []const u8 = switch (e.op) {
              .add => "add",
              .sub => "sub",
              .mul => "mul",
              .div => if (ast.isUnsignedInt(l.ty)) "udiv" else "sdiv",
              else => if (ast.isUnsignedInt(l.ty)) "urem" else "srem",
            };
            const lt = try self.llTy(l.ty);
            try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, ins, lt, l.s, r.s });
            return .{ .s = t, .ty = l.ty };
          },
          .band, .bor, .bxor => {
            const ins: []const u8 = switch (e.op) {
              .band => "and",
              .bor => "or",
              else => "xor",
            };
            const lt = try self.llTy(l.ty);
            try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, ins, lt, l.s, r.s });
            return .{ .s = t, .ty = l.ty };
          },
          .shl, .shr => {
            const ins: []const u8 = if (e.op == .shl) "shl" else (if (ast.isUnsignedInt(l.ty)) "lshr" else "ashr");
            const lt = try self.llTy(l.ty);
            try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, ins, lt, l.s, r.s });
            return .{ .s = t, .ty = l.ty };
          },
          .eq, .ne, .lt, .le, .gt, .ge => {
            if (l.ty.ptr_depth == 0 and (l.ty.kind == .Float or l.ty.kind == .Double)) {
              const fp: []const u8 = if (l.ty.kind == .Double) "double" else "float";
              const pred: []const u8 = switch (e.op) {
                .eq => "oeq",
                .ne => "one",
                .lt => "olt",
                .le => "ole",
                .gt => "ogt",
                else => "oge",
              };
              try self.emit("  {s} = fcmp {s} {s} {s}, {s}\n", .{ t, pred, fp, l.s, r.s });
            } else if (l.ty.kind == .Bool) {
              const pred: []const u8 = if (e.op == .eq) "eq" else "ne";
              try self.emit("  {s} = icmp {s} i1 {s}, {s}\n", .{ t, pred, l.s, r.s });
            } else {
              const unsigned = ast.isUnsignedInt(l.ty);
              const pred: []const u8 = if (unsigned)
                switch (e.op) {
                  .eq => "eq",
                  .ne => "ne",
                  .lt => "ult",
                  .le => "ule",
                  .gt => "ugt",
                  else => "uge",
                }
              else
                switch (e.op) {
                  .eq => "eq",
                  .ne => "ne",
                  .lt => "slt",
                  .le => "sle",
                  .gt => "sgt",
                  else => "sge",
                };
              const lt = try self.llTy(l.ty);
              try self.emit("  {s} = icmp {s} {s} {s}, {s}\n", .{ t, pred, lt, l.s, r.s });
            }
            return .{ .s = t, .ty = ast.tyBool };
          },
          .and_, .or_ => unreachable,
          else => return .{ .s = "0", .ty = ast.tyInt },
        }
      },
      .struct_lit => {
        const si = self.structs.get(e.text) orelse return .{ .s = "zeroinitializer", .ty = .{ .kind = .Struct, .name = e.text } };
        const st = try self.llTy(.{ .kind = .Struct, .name = e.text });
        var acc: []const u8 = "undef";
        for (si.fields, 0..) |f, i| {
          var val: ?*ast.Expr = null;
          for (e.field_names.items, 0..) |fnm, k| {
            if (std.mem.eql(u8, fnm, f.name) and k < e.args.items.len) {
              val = e.args.items[k];
              break;
            }
          }
          if (val) |ve| {
            const v = try self.emitExpr(ve);
            const nt = try self.newTmp();
            const ft = try self.llTy(f.ty);
            try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, {d}\n", .{ nt, st, acc, ft, v.s, i });
            acc = nt;
          }
        }
        return .{ .s = acc, .ty = .{ .kind = .Struct, .name = e.text } };
      },
      .array_lit => {
        const arr_ty = e.resolved_ty orelse ast.tyInt;
        const st = try self.llTy(arr_ty);
        const elem = arr_ty.elemOf() orelse ast.tyInt;
        const et = try self.llTy(elem);
        var acc: []const u8 = "undef";
        for (e.args.items, 0..) |a, i| {
          const v = try self.emitExpr(a);
          const nt = try self.newTmp();
          try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, {d}\n", .{ nt, st, acc, et, v.s, i });
          acc = nt;
        }
        return .{ .s = acc, .ty = arr_ty };
      },
      .index => {
        const et = e.resolved_ty orelse ast.tyInt;
        const addr = try self.emitIndexAddr(e);
        const t = try self.newTmp();
        const ets = try self.llTy(et);
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, ets, addr });
        return .{ .s = t, .ty = et };
      },
      .cast => {
        const target = e.cast_ty orelse ast.tyInt;
        const v = try self.emitExpr(e.operand.?);
        return try self.emitCast(v, target);
      },
      .field_access => {
        if (e.enum_value) |ev| {
          const s = try std.fmt.allocPrint(self.alloc, "{d}", .{ev});
          return .{ .s = s, .ty = ast.tyInt };
        }
        const fty = e.resolved_ty orelse ast.tyInt;
        const addr = try self.emitFieldAddr(e);
        const t = try self.newTmp();
        const ft = try self.llTy(fty);
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, ft, addr });
        return .{ .s = t, .ty = fty };
      },
      .call => {
        if (std.mem.eql(u8, e.text, "print")) {
          const v = try self.emitExpr(e.args.items[0]);
          const id = self.fmt;
          self.fmt += 1;
          const gname = try self.fmtName(id);
          if (v.ty.kind == .Char and v.ty.ptr_depth == 1) {
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%s\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ self.prefix, id, gname, v.s });
          } else if (v.ty.kind == .Double) {
            try self.emitGlobal("  {s} = private unnamed_addr constant [6 x i8] c\"%.6f\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, double {s})\n", .{ self.prefix, id, gname, v.s });
          } else if (v.ty.kind == .UInt) {
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%u\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ self.prefix, id, gname, v.s });
          } else if (v.ty.kind == .Int64) {
            try self.emitGlobal("  {s} = private unnamed_addr constant [6 x i8] c\"%lld\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i64 {s})\n", .{ self.prefix, id, gname, v.s });
          } else if (v.ty.kind == .UInt64) {
            try self.emitGlobal("  {s} = private unnamed_addr constant [6 x i8] c\"%llu\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i64 {s})\n", .{ self.prefix, id, gname, v.s });
          } else if (v.ty.kind == .Float) {
            const dbl = try self.newTmp();
            try self.emit("  {s} = fpext float {s} to double\n", .{ dbl, v.s });
            try self.emitGlobal("  {s} = private unnamed_addr constant [6 x i8] c\"%.6f\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, double {s})\n", .{ self.prefix, id, gname, dbl });
          } else if (v.ty.kind == .Bool) {
            const z = try self.newTmp();
            try self.emit("  {s} = zext i1 {s} to i32\n", .{ z, v.s });
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ self.prefix, id, gname, z });
          } else if (v.ty.kind == .Char) {
            const z = try self.newTmp();
            try self.emit("  {s} = zext i8 {s} to i32\n", .{ z, v.s });
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ self.prefix, id, gname, z });
          } else if (v.ty.kind == .Short) {
            const z = try self.newTmp();
            try self.emit("  {s} = sext i16 {s} to i32\n", .{ z, v.s });
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ self.prefix, id, gname, z });
          } else if (v.ty.kind == .UShort) {
            const z = try self.newTmp();
            try self.emit("  {s} = zext i16 {s} to i32\n", .{ z, v.s });
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%u\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ self.prefix, id, gname, z });
          } else {
            try self.emitGlobal("  {s} = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\"\n", .{gname});
            try self.emit("  %tp_{s}_{d} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ self.prefix, id, gname, v.s });
          }
          return .{ .s = "0", .ty = ast.tyVoid };
        }
        const sig = self.sigs.get(e.text) orelse return .{ .s = "0", .ty = ast.tyInt };
        var arg_buf = std.ArrayList(u8).init(self.alloc);
        for (e.args.items, 0..) |a, i| {
          const v = try self.emitExpr(a);
          if (i > 0) try arg_buf.appendSlice(", ");
          const vt = try self.llTy(v.ty);
          try arg_buf.writer().print("{s} {s}", .{ vt, v.s });
        }
        const t = try self.newTmp();
        if (sig.retTy.kind == .Void and sig.retTy.ptr_depth == 0) {
          try self.emit("  call void @{s}({s})\n", .{ e.text, arg_buf.items });
          return .{ .s = "0", .ty = ast.tyVoid };
        }
        if (sig.retTy.kind == .Void and sig.retTy.ptr_depth > 0) {
          try self.emit("  {s} = call ptr @{s}({s})\n", .{ t, e.text, arg_buf.items });
          return .{ .s = t, .ty = sig.retTy };
        }
        const rt = try self.llTy(sig.retTy);
        try self.emit("  {s} = call {s} @{s}({s})\n", .{ t, rt, e.text, arg_buf.items });
        return .{ .s = t, .ty = sig.retTy };
      },
    }
  }

  fn collectLets(self: *Gen, stmts: []*ast.Stmt, fnVars: *const std.StringHashMap(ast.Ty)) anyerror!void {
    for (stmts) |s| {
      switch (s.kind) {
        .let => {
          if (self.let_regs.contains(@intFromPtr(s))) continue;
          const ty = s.ty orelse fnVars.get(s.name) orelse ast.tyInt;
          self.let_n += 1;
          const reg = try std.fmt.allocPrint(self.alloc, "%v_{s}_{d}", .{ s.name, self.let_n });
          const lt = try self.llTy(ty);
          try self.emit("  {s} = alloca {s}\n", .{ reg, lt });
          try self.let_regs.put(@intFromPtr(s), reg);
        },
        .if_ => {
          try self.collectLets(s.then.items, fnVars);
          if (s.else_body) |eb| try self.collectLets(eb.items, fnVars);
        },
        .while_ => try self.collectLets(s.then.items, fnVars),
        .for_ => {
          if (s.init_stmt) |ist| {
            var init_slice = [_]*ast.Stmt{ist};
            try self.collectLets(&init_slice, fnVars);
          }
          try self.collectLets(s.then.items, fnVars);
        },
        else => {},
      }
    }
  }

  fn emitFunction(self: *Gen, f: *ast.Function, fnVars: *const std.StringHashMap(ast.Ty)) anyerror![]const u8 {
    self.body.clearRetainingCapacity();
    self.scopes.clearRetainingCapacity();
    self.let_regs.clearRetainingCapacity();
    self.drop_scopes.clearRetainingCapacity();
    self.moved.clearRetainingCapacity();
    self.let_n = 0;
    self.tmp = 0;
    self.label = 0;
    self.terminated = false;

    if (f.is_extern) {
      const rt = try self.llTy(f.retTy);
      try self.emit("declare {s} @{s}(", .{ rt, f.name });
      for (f.params.items, 0..) |p, i| {
        if (i > 0) try self.emit(", ", .{});
        const pt = try self.llTy(p.ty);
        try self.emit("{s}", .{pt});
      }
      try self.emit(")\n", .{});
      return self.body.toOwnedSlice();
    }

    const ret_s = try self.llTy(f.retTy);
    if (f.is_export) {
      if (self.debug) {
        try self.emit("define dllexport {s} @{s}(", .{ ret_s, f.name });
      } else {
        try self.emit("define dllexport {s} @{s}(", .{ ret_s, f.name });
      }
    } else {
      try self.emit("define {s} @{s}(", .{ ret_s, f.name });
    }
    for (f.params.items, 0..) |p, i| {
      if (i > 0) try self.emit(", ", .{});
      const pt = try self.llTy(p.ty);
      try self.emit("{s} %p_{s}", .{ pt, p.name });
    }
     if (self.debug) {
       try self.emit(") !dbg !0 {{\n", .{});
     } else {
       try self.emit(") {{\n", .{});
     }
    try self.emit("entry:\n", .{});
    if (self.debug) {
      // debug info placeholder
    }
    try self.pushScope();
    for (f.params.items) |p| {
      const reg = try std.fmt.allocPrint(self.alloc, "%v_{s}", .{p.name});
      const pt = try self.llTy(p.ty);
      try self.emit("  {s} = alloca {s}\n", .{ reg, pt });
      try self.emit("  store {s} %p_{s}, ptr {s}\n", .{ pt, p.name, reg });
      try self.defineVar(p.name, .{ .reg = reg, .ty = p.ty });
      if (self.isDroppable(p.ty) and self.drop_scopes.items.len > 0) {
        const top = &self.drop_scopes.items[self.drop_scopes.items.len - 1];
        try top.append(.{ .name = p.name, .reg = reg, .ty = p.ty });
      }
    }

    for (f.body.items) |st| self.collectMovedStmt(st);

    try self.collectLets(f.body.items, fnVars);
    try self.emitStmtList(f.body.items);

    if (!self.terminated) try self.emitScopeDrops();

    if (!self.terminated) {
      if (f.retTy.kind == .Void and f.retTy.ptr_depth == 0) {
        try self.emit("  ret void\n", .{});
      } else if (ast.isPtr(f.retTy)) {
        try self.emit("  ret ptr null\n", .{});
      } else if (f.retTy.kind == .Float) {
        try self.emit("  ret float 0.0\n", .{});
      } else if (f.retTy.kind == .Double) {
        try self.emit("  ret double 0.0\n", .{});
      } else if (f.retTy.kind == .Int64 or f.retTy.kind == .UInt64) {
        try self.emit("  ret i64 0\n", .{});
      } else if (f.retTy.kind == .Bool) {
        try self.emit("  ret i1 false\n", .{});
      } else if (f.retTy.kind == .Char) {
        try self.emit("  ret i8 0\n", .{});
      } else if (f.retTy.kind == .Struct) {
        try self.emit("  ret {s} zeroinitializer\n", .{ret_s});
      } else {
        try self.emit("  ret i32 0\n", .{});
      }
    }
     try self.emit("}}\n", .{});
     if (self.debug) {
       const line = if (f.loc.line > 0) f.loc.line else 1;
       try self.emit("\n; debug info\n", .{});
       try self.emit("!llvm.dbg.cu = !{{!2}}\n", .{});
       try self.emit("!1 = !DIFile(filename: \"source.sk\", directory: \".\")\n", .{});
       try self.emit("!2 = distinct !DICompileUnit(language: DW_LANG_C99, file: !1, producer: \"shrike\", isOptimized: false, emissionKind: FullDebug)\n", .{});
       try self.emit("!0 = distinct !DISubprogram(name: \"{s}\", linkageName: \"{s}\", scope: !1, file: !1, line: {d}, type: !3, isLocal: false, isDefinition: true, scopeLine: {d}, flags: DIFlagPrototyped, isOptimized: false)\n", .{ f.name, f.name, line, line });
       try self.emit("!3 = !DISubroutineType(types: !{{}})\n", .{});
     }
    return self.body.toOwnedSlice();
  }
};

pub fn moduleHeader() []const u8 {
  return "; Shrike compiler: LLVM IR output\n" ++
    "target datalayout = \"e-m:w-p270:32:32-p271:32:64-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128\"\n" ++
    "target triple = \"x86_64-unknown-windows-gnu\"\n\n" ++
    "declare i32 @printf(ptr, ...)\n\n";
}

pub fn compileFunction(
  alloc: std.mem.Allocator,
  f: *ast.Function,
  checked: *const sema.Checked,
  idx: usize,
  prefix: []const u8,
  debug: bool,
) anyerror![]const u8 {
  var g = Gen.init(alloc, &checked.sigs, &checked.structs, &checked.consts);
  g.prefix = prefix;
  g.debug = debug;
  const body = try g.emitFunction(f, &checked.fnVars.items[idx]);
  var out = std.ArrayList(u8).init(alloc);
  try out.appendSlice(body);
  try out.appendSlice(g.globals.items);
  return out.toOwnedSlice();
}

pub fn generate(alloc: std.mem.Allocator, funcs: []ast.Function, checked: *const sema.Checked) anyerror![]u8 {
  var out = std.ArrayList(u8).init(alloc);
  try out.appendSlice(moduleHeader());
  for (funcs, 0..) |*f, idx| {
    const pfx = try std.fmt.allocPrint(alloc, "f{d}", .{idx});
    const text = try compileFunction(alloc, f, checked, idx, pfx);
    try out.appendSlice(text);
    try out.append('\n');
  }
  return out.toOwnedSlice();
}
