const std = @import("std");
const ast = @import("ast.zig");

fn writeExpr(alloc: std.mem.Allocator, e: *const ast.Expr, out: *std.ArrayList(u8)) anyerror!void {
  const w = out.writer();
  switch (e.kind) {
    .int_lit => try w.print("i{d};", .{e.ival}),
    .float_lit => try w.print("f{x};", .{@as(u64, @bitCast(e.fval))}),
    .double_lit => try w.print("d{x};", .{@as(u64, @bitCast(e.fval))}),
    .bool_lit => try w.print("b{d};", .{@as(u8, if (e.bval) 1 else 0)}),
    .char_lit => try w.print("c{d};", .{e.ival}),
    .string_lit => try w.print("str({d}:{s});", .{ e.text.len, e.text }),
    .null_lit => try out.appendSlice("null;"),
    .ident => try w.print("id({s});", .{e.text}),
    .unary => {
      try w.print("un({s},", .{@tagName(e.op)});
      try writeExpr(alloc, e.operand.?, out);
      try out.appendSlice(");");
    },
    .binary => {
      try w.print("bin({s},", .{@tagName(e.op)});
      try writeExpr(alloc, e.lhs.?, out);
      try out.append(',');
      try writeExpr(alloc, e.rhs.?, out);
      try out.appendSlice(");");
    },
    .call => {
      try w.print("call({s}[", .{e.text});
      for (e.args.items, 0..) |a, i| {
        if (i > 0) try out.append(',');
        try writeExpr(alloc, a, out);
      }
      try out.appendSlice("]);");
    },
    .struct_lit => {
      try w.print("structlit({s}[", .{e.text});
      for (e.field_names.items, 0..) |fnm, i| {
        if (i > 0) try out.append(',');
        try w.print("{s}=", .{fnm});
        if (i < e.args.items.len) try writeExpr(alloc, e.args.items[i], out);
      }
      try out.appendSlice("]);");
    },
    .field_access => {
      try out.appendSlice("field(");
      try writeExpr(alloc, e.operand.?, out);
      try w.print(").{s}", .{e.text});
    },
    .array_lit => {
      try out.appendSlice("arr[");
      for (e.args.items, 0..) |a, i| {
        if (i > 0) try out.append(',');
        try writeExpr(alloc, a, out);
      }
      try out.append(']');
    },
    .index => {
      try out.appendSlice("index(");
      try writeExpr(alloc, e.operand.?, out);
      try out.append(',');
      try writeExpr(alloc, e.rhs.?, out);
      try out.append(')');
    },
    .cast => {
      try out.appendSlice("cast(");
      if (e.cast_ty) |ct| try w.print("{s},", .{try ast.tyName(alloc, ct)});
      try writeExpr(alloc, e.operand.?, out);
      try out.append(')');
    },
  }
}

fn writeStmt(alloc: std.mem.Allocator, s: *const ast.Stmt, out: *std.ArrayList(u8)) anyerror!void {
  const w = out.writer();
  switch (s.kind) {
    .let => {
      try w.print("let {s}", .{s.name});
      if (s.ty) |t| try w.print(":{s}", .{try ast.tyName(alloc, t)});
      if (s.value) |v| {
        try out.append('=');
        try writeExpr(alloc, v, out);
      }
      try out.append(';');
    },
    .assign => {
      if (s.target) |tgt| {
        try out.appendSlice("assign(");
        try writeExpr(alloc, tgt, out);
        try out.appendSlice(")=");
      } else {
        try w.print("assign {s}=", .{s.name});
      }
      try writeExpr(alloc, s.value.?, out);
      try out.append(';');
    },
    .if_ => {
      try out.appendSlice("if(");
      try writeExpr(alloc, s.cond.?, out);
      try out.appendSlice("){");
      for (s.then.items) |st| try writeStmt(alloc, st, out);
      try out.appendSlice("}else{");
      if (s.else_body) |eb| {
        for (eb.items) |st| try writeStmt(alloc, st, out);
      }
      try out.appendSlice("};");
    },
    .while_ => {
      try out.appendSlice("while(");
      try writeExpr(alloc, s.cond.?, out);
      try out.appendSlice("){");
      for (s.then.items) |st| try writeStmt(alloc, st, out);
      try out.appendSlice("};");
    },
    .for_ => {
      try out.appendSlice("for(");
      if (s.init_stmt) |i| try writeStmt(alloc, i, out);
      try out.appendSlice(";");
      if (s.cond) |c| try writeExpr(alloc, c, out);
      try out.appendSlice(";");
      if (s.step_stmt) |st| try writeStmt(alloc, st, out);
      try out.appendSlice("){");
      for (s.then.items) |st| try writeStmt(alloc, st, out);
      try out.appendSlice("};");
    },
    .return_ => {
      try out.appendSlice("ret(");
      if (s.value) |v| try writeExpr(alloc, v, out);
      try out.appendSlice(");");
    },
    .expr_stmt => {
      try out.appendSlice("expr(");
      try writeExpr(alloc, s.value.?, out);
      try out.appendSlice(");");
    },
    .break_ => try out.appendSlice("break;"),
    .continue_ => try out.appendSlice("continue;"),
  }
}

pub fn serializeFunction(alloc: std.mem.Allocator, f: *const ast.Function) ![]const u8 {
  var out = std.ArrayList(u8).init(alloc);
  const w = out.writer();
  try w.print("fn e{d}x{d} {s}(", .{ @intFromBool(f.is_export), @intFromBool(f.is_extern), f.name });
  for (f.params.items, 0..) |p, i| {
    if (i > 0) try out.append(',');
    try w.print("{s}:{s}", .{ p.name, try ast.tyName(alloc, p.ty) });
  }
  try w.print(")->{s}{{", .{try ast.tyName(alloc, f.retTy)});
  for (f.body.items) |s| try writeStmt(alloc, s, &out);
  try out.append('}');
  return out.toOwnedSlice();
}

pub fn serializeStructs(alloc: std.mem.Allocator, structs: []ast.StructDecl) ![]const u8 {
  var out = std.ArrayList(u8).init(alloc);
  const w = out.writer();
  for (structs) |sd| {
    try w.print("struct {s}{{", .{sd.name});
    for (sd.fields.items) |f| {
      try w.print("{s}:{s};", .{ f.name, try ast.tyName(alloc, f.ty) });
    }
    try out.append('}');
  }
  return out.toOwnedSlice();
}

pub fn serializeEnums(alloc: std.mem.Allocator, enums: []ast.EnumDecl) ![]const u8 {
  var out = std.ArrayList(u8).init(alloc);
  const w = out.writer();
  for (enums) |ed| {
    try w.print("enum {s}{{", .{ed.name});
    for (ed.items.items) |it| {
      try w.print("{s}={d},", .{ it.name, it.value });
    }
    try out.append('}');
  }
  return out.toOwnedSlice();
}

fn collectExprCallees(alloc: std.mem.Allocator, e: *const ast.Expr, set: *std.StringHashMap(void)) anyerror!void {
  switch (e.kind) {
    .unary => try collectExprCallees(alloc, e.operand.?, set),
    .binary => {
      try collectExprCallees(alloc, e.lhs.?, set);
      try collectExprCallees(alloc, e.rhs.?, set);
    },
    .call => {
      if (!std.mem.eql(u8, e.text, "print") and e.text.len > 0) {
        try set.put(e.text, {});
      }
      for (e.args.items) |a| try collectExprCallees(alloc, a, set);
    },
    else => {},
  }
}

fn collectStmtCallees(alloc: std.mem.Allocator, s: *const ast.Stmt, set: *std.StringHashMap(void)) anyerror!void {
  switch (s.kind) {
    .let, .assign, .return_, .expr_stmt => {
      if (s.value) |v| try collectExprCallees(alloc, v, set);
    },
    .if_ => {
      try collectExprCallees(alloc, s.cond.?, set);
      for (s.then.items) |st| try collectStmtCallees(alloc, st, set);
      if (s.else_body) |eb| {
        for (eb.items) |st| try collectStmtCallees(alloc, st, set);
      }
    },
    .while_ => {
      try collectExprCallees(alloc, s.cond.?, set);
      for (s.then.items) |st| try collectStmtCallees(alloc, st, set);
    },
    .for_ => {
      if (s.init_stmt) |i| try collectStmtCallees(alloc, i, set);
      if (s.cond) |c| try collectExprCallees(alloc, c, set);
      if (s.step_stmt) |st| try collectStmtCallees(alloc, st, set);
      for (s.then.items) |st| try collectStmtCallees(alloc, st, set);
    },
    .break_, .continue_ => {},
  }
}

pub fn collectCallees(alloc: std.mem.Allocator, f: *const ast.Function, set: *std.StringHashMap(void)) !void {
  for (f.body.items) |s| try collectStmtCallees(alloc, s, set);
}

pub fn strLess(_: void, a: []const u8, b: []const u8) bool {
  return std.mem.order(u8, a, b) == .lt;
}
