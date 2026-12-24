const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const TokKind = lexer.TokKind;
const Token = lexer.Token;

const eofToken = Token{ .kind = .eof, .text = "end", .line = 0, .col = 0 };

const ParseErr = error{OutOfMemory};

fn isTypeName(text: []const u8) bool {
  return std.mem.eql(u8, text, "int") or std.mem.eql(u8, text, "float") or
    std.mem.eql(u8, text, "bool") or std.mem.eql(u8, text, "char") or
    std.mem.eql(u8, text, "void");
}

fn isControlStart(text: []const u8) bool {
  return std.mem.eql(u8, text, "if") or std.mem.eql(u8, text, "while") or
    std.mem.eql(u8, text, "for") or std.mem.eql(u8, text, "return") or
    std.mem.eql(u8, text, "break") or std.mem.eql(u8, text, "continue");
}

pub const Parser = struct {
  toks: std.ArrayList(Token),
  pos: usize = 0,
  alloc: std.mem.Allocator,
  errors: std.ArrayList([]const u8),
  imports: std.ArrayList([]const u8),
  structs: std.ArrayList(ast.StructDecl),
  enums: std.ArrayList(ast.EnumDecl),
  consts: std.ArrayList(ast.ConstDecl),

  pub fn init(toks: std.ArrayList(Token), alloc: std.mem.Allocator) Parser {
    return .{
      .toks = toks,
      .alloc = alloc,
      .errors = std.ArrayList([]const u8).init(alloc),
      .imports = std.ArrayList([]const u8).init(alloc),
      .structs = std.ArrayList(ast.StructDecl).init(alloc),
      .enums = std.ArrayList(ast.EnumDecl).init(alloc),
      .consts = std.ArrayList(ast.ConstDecl).init(alloc),
    };
  }

  fn err(self: *Parser, msg: []const u8) void {
    self.errors.append(msg) catch {};
  }

  fn peek(self: *Parser) Token {
    if (self.pos >= self.toks.items.len) return eofToken;
    return self.toks.items[self.pos];
  }

  fn peekAt(self: *Parser, n: usize) Token {
    const idx = self.pos + n;
    if (idx >= self.toks.items.len) return eofToken;
    return self.toks.items[idx];
  }

  fn advance(self: *Parser) Token {
    const t = self.peek();
    if (t.kind != .eof) self.pos += 1;
    return t;
  }

  fn checkKind(self: *Parser, k: TokKind) bool {
    return self.peek().kind == k;
  }

  fn checkText(self: *Parser, t: []const u8) bool {
    return std.mem.eql(u8, self.peek().text, t);
  }

  fn eatKind(self: *Parser, k: TokKind) bool {
    if (self.checkKind(k)) {
      _ = self.advance();
      return true;
    }
    return false;
  }

  fn eatText(self: *Parser, t: []const u8) bool {
    if (self.checkText(t)) {
      _ = self.advance();
      return true;
    }
    return false;
  }

  pub fn parseProgram(self: *Parser) ParseErr!std.ArrayList(ast.Function) {
    var funcs = std.ArrayList(ast.Function).init(self.alloc);
    while (self.peek().kind != .eof) {
      if (self.peek().kind == .ident and std.mem.eql(u8, self.peek().text, "import")) {
        _ = self.advance();
        if (self.peek().kind != .string) {
          self.err("expected string literal after 'import'");
          while (self.peek().kind != .eof and !self.checkKind(.semicolon)) _ = self.advance();
          if (self.checkKind(.semicolon)) _ = self.advance();
          continue;
        }
        const path = self.advance().text;
        if (!self.eatKind(.semicolon)) self.err("expected ';' after import");
        try self.imports.append(path);
        continue;
      }
      if (self.peek().kind == .ident and std.mem.eql(u8, self.peek().text, "struct")) {
        _ = self.advance();
        try self.parseStruct();
        continue;
      }
      if (self.peek().kind == .ident and std.mem.eql(u8, self.peek().text, "enum")) {
        _ = self.advance();
        try self.parseEnum();
        continue;
      }
      if (self.peek().kind == .ident and std.mem.eql(u8, self.peek().text, "const")) {
        _ = self.advance();
        try self.parseConst();
        continue;
      }
      const before = self.pos;
      try self.parseFn(&funcs);
      if (self.pos == before) _ = self.advance();
    }
    return funcs;
  }

  fn mkExpr(self: *Parser, e: ast.Expr) ParseErr!*ast.Expr {
    const n = try self.alloc.create(ast.Expr);
    n.* = e;
    return n;
  }

  fn mkStmt(self: *Parser, s: ast.Stmt) ParseErr!*ast.Stmt {
    const n = try self.alloc.create(ast.Stmt);
    n.* = s;
    return n;
  }

  fn parseFn(self: *Parser, funcs: *std.ArrayList(ast.Function)) ParseErr!void {
    const fn_loc = ast.Loc{ .line = self.peek().line, .col = self.peek().col };
    var is_extern = false;
    var is_export = false;
    while (true) {
      if (self.eatText("extern")) {
        is_extern = true;
      } else if (self.eatText("export")) {
        is_export = true;
      } else {
        break;
      }
    }
    if (self.peek().kind != .ident or !std.mem.eql(u8, self.peek().text, "fn")) {
      self.err("expected 'fn'");
      return;
    }
    _ = self.advance(); // 'fn'
    if (self.peek().kind != .ident) {
      self.err("expected function name");
      return;
    }
    const name = self.advance().text;
    if (!self.eatKind(.lparen)) {
      self.err("expected '('");
      return;
    }
    var params = std.ArrayList(ast.Param).init(self.alloc);
    if (!self.eatKind(.rparen)) {
      while (true) {
        if (self.peek().kind != .ident) {
          self.err("expected parameter name");
          break;
        }
        const pname = self.advance().text;
        if (!self.eatKind(.colon)) {
          self.err("expected ':' in parameter");
          break;
        }
        const ty = self.parseType() orelse {
          self.err("expected type in parameter");
          break;
        };
        try params.append(.{ .name = pname, .ty = ty });
        if (!self.eatKind(.comma)) break;
      }
      if (!self.eatKind(.rparen)) self.err("expected ')'");
    }
    var retTy = ast.tyInt;
    if (self.checkKind(.minus) and self.peekAt(1).kind == .gt) {
      _ = self.advance();
      _ = self.advance();
      retTy = self.parseType() orelse {
        self.err("expected return type");
        return;
      };
    }
    if (is_extern and self.checkKind(.semicolon)) {
      _ = self.advance();
      try funcs.append(.{
        .name = name,
        .params = params,
        .body = std.ArrayList(*ast.Stmt).init(self.alloc),
        .retTy = retTy,
        .is_extern = true,
      });
      return;
    }
    const body = try self.parseBlock();
    try funcs.append(.{ .name = name, .params = params, .body = body, .retTy = retTy, .is_extern = is_extern, .is_export = is_export, .loc = fn_loc });
  }

  fn parseStruct(self: *Parser) ParseErr!void {
    if (self.peek().kind != .ident) {
      self.err("expected struct name");
      return;
    }
    const sname = self.advance().text;
    if (!self.eatKind(.lbrace)) {
      self.err("expected '{' in struct declaration");
      return;
    }
    var fields = std.ArrayList(ast.Field).init(self.alloc);
    while (!self.checkKind(.rbrace) and !self.checkKind(.eof)) {
      if (self.peek().kind != .ident) {
        self.err("expected field name in struct");
        _ = self.advance();
        continue;
      }
      const fname = self.advance().text;
      if (!self.eatKind(.colon)) {
        self.err("expected ':' in struct field");
        break;
      }
      const fty = self.parseType() orelse {
        self.err("expected field type in struct");
        break;
      };
      if (!self.eatKind(.semicolon)) self.err("expected ';' after struct field");
      try fields.append(.{ .name = fname, .ty = fty });
    }
    _ = self.advance();
    _ = self.eatKind(.semicolon);
    try self.structs.append(.{ .name = sname, .fields = fields });
  }

  fn parseEnum(self: *Parser) ParseErr!void {
    if (self.peek().kind != .ident) {
      self.err("expected enum name");
      return;
    }
    const ename = self.advance().text;
    if (!self.eatKind(.lbrace)) {
      self.err("expected '{' in enum declaration");
      return;
    }
    var items = std.ArrayList(ast.Enumerator).init(self.alloc);
    var next_val: i64 = 0;
    while (!self.checkKind(.rbrace) and !self.checkKind(.eof)) {
      if (self.eatKind(.comma)) continue;
      if (self.peek().kind != .ident) {
        self.err("expected enumerator name");
        _ = self.advance();
        continue;
      }
      const iname = self.advance().text;
      var val = next_val;
      if (self.eatKind(.assign)) {
        var neg = false;
        if (self.eatKind(.minus)) neg = true;
        if (self.peek().kind != .int) {
          self.err("expected integer value for enumerator");
          _ = self.advance();
        } else {
          const lit = self.advance().text;
          const base: u8 = if (lit.len > 2 and lit[0] == '0' and (lit[1] == 'x' or lit[1] == 'X')) 16 else 10;
          const numtxt = if (base == 16) lit[2..] else lit;
          const parsed = std.fmt.parseInt(i64, numtxt, base) catch 0;
          val = if (neg) -parsed else parsed;
        }
      }
      try items.append(.{ .name = iname, .value = val });
      next_val = val + 1;
      _ = self.eatKind(.comma);
    }
    _ = self.advance();
    _ = self.eatKind(.semicolon);
    try self.enums.append(.{ .name = ename, .items = items });
  }

   fn parseConst(self: *Parser) ParseErr!void {
     if (self.peek().kind != .ident) {
       self.err("expected const name");
       return;
     }
     const cname = self.advance().text;
     var cty: ?ast.Ty = null;
     if (self.eatKind(.colon)) {
       cty = self.parseType();
       if (cty == null) {
         self.err("expected type after ':' in const");
         return;
       }
     }
     if (!self.eatKind(.assign)) {
       self.err("expected '=' in const declaration");
       return;
     }
     const val = try self.parseExpr();
     if (!self.eatKind(.semicolon)) self.err("expected ';' after const");
     const ty = cty orelse val.resolved_ty orelse ast.tyInt;
     try self.consts.append(.{ .name = cname, .ty = ty, .value = val });
   }

   fn tryCastType(self: *Parser) ?ast.Ty {
     var stars: usize = 0;
     while (self.eatKind(.star)) stars += 1;
     if (self.peek().kind != .ident) return null;
    const t = self.peek().text;
    var base: ast.Ty = undefined;
    if (std.mem.eql(u8, t, "int")) {
      base = ast.tyInt;
    } else if (std.mem.eql(u8, t, "uint")) {
      base = ast.tyUInt;
    } else if (std.mem.eql(u8, t, "short")) {
      base = ast.tyShort;
    } else if (std.mem.eql(u8, t, "ushort")) {
      base = ast.tyUShort;
    } else if (std.mem.eql(u8, t, "int64")) {
      base = ast.tyInt64;
    } else if (std.mem.eql(u8, t, "uint64")) {
      base = ast.tyUInt64;
    } else if (std.mem.eql(u8, t, "float")) {
      base = ast.tyFloat;
    } else if (std.mem.eql(u8, t, "double")) {
      base = ast.tyDouble;
    } else if (std.mem.eql(u8, t, "bool")) {
      base = ast.tyBool;
    } else if (std.mem.eql(u8, t, "char")) {
      base = ast.tyChar;
    } else if (std.mem.eql(u8, t, "void")) {
      base = ast.tyVoid;
    } else if (stars > 0) {
      // Pointer cast target may name a struct type (e.g. (*Point)p). Value casts
      // to a struct name stay ambiguous with parenthesized expressions and are rejected.
      base = .{ .kind = .Struct, .name = t };
    } else {
      return null;
    }
    _ = self.advance();
    if (!self.checkKind(.rparen)) return null;
    _ = self.advance();
    if (stars > 7) {
      self.err("pointer depth is too large");
      return null;
    }
    base.ptr_depth = @intCast(stars);
    return base;
  }

  fn parseType(self: *Parser) ?ast.Ty {
    var stars: usize = 0;
    while (self.eatKind(.star)) stars += 1;
    if (stars > 7) {
      self.err("pointer depth is too large");
      return null;
    }
    if (self.checkKind(.lbracket)) {
      _ = self.advance();
      if (self.peek().kind != .int) {
        self.err("expected array length integer");
        return null;
      }
      const len_tok = self.advance().text;
      const n = std.fmt.parseInt(usize, len_tok, 10) catch 0;
      if (!self.eatKind(.rbracket)) {
        self.err("expected ']' in array type");
        return null;
      }
      if (stars > 0) {
        self.err("pointer to array is not supported");
        return null;
      }
      const elem = self.parseType() orelse {
        self.err("expected array element type");
        return null;
      };
      const ep = self.alloc.create(ast.Ty) catch return null;
      ep.* = elem;
      return .{
        .kind = .Array,
        .array_len = n,
        .elem = ep,
      };
    }
    if (self.peek().kind != .ident) return null;
    const t = self.advance().text;
    var base: ast.Ty = undefined;
    if (std.mem.eql(u8, t, "int")) {
      base = ast.tyInt;
    } else if (std.mem.eql(u8, t, "uint")) {
      base = ast.tyUInt;
    } else if (std.mem.eql(u8, t, "short")) {
      base = ast.tyShort;
    } else if (std.mem.eql(u8, t, "ushort")) {
      base = ast.tyUShort;
    } else if (std.mem.eql(u8, t, "int64")) {
      base = ast.tyInt64;
    } else if (std.mem.eql(u8, t, "uint64")) {
      base = ast.tyUInt64;
    } else if (std.mem.eql(u8, t, "float")) {
      base = ast.tyFloat;
    } else if (std.mem.eql(u8, t, "double")) {
      base = ast.tyDouble;
    } else if (std.mem.eql(u8, t, "bool")) {
      base = ast.tyBool;
    } else if (std.mem.eql(u8, t, "char")) {
      base = ast.tyChar;
    } else if (std.mem.eql(u8, t, "void")) {
      base = ast.tyVoid;
    } else {
      base = .{ .kind = .Struct, .name = t };
    }
    base.ptr_depth = @intCast(stars);
    return base;
  }

  fn parseBlock(self: *Parser) ParseErr!std.ArrayList(*ast.Stmt) {
    if (!self.eatKind(.lbrace)) {
      self.err("expected '{'");
      return std.ArrayList(*ast.Stmt).init(self.alloc);
    }
    var stmts = std.ArrayList(*ast.Stmt).init(self.alloc);
    while (!self.checkKind(.rbrace) and !self.checkKind(.eof)) {
      try self.parseStmt(&stmts);
    }
    _ = self.advance();
    return stmts;
  }

  fn parseStmt(self: *Parser, stmts: *std.ArrayList(*ast.Stmt)) ParseErr!void {
    if (self.eatText("let")) {
      if (self.peek().kind != .ident) {
        self.err("expected identifier after 'let'");
        return;
      }
      const name = self.advance().text;
      var type_ann: ?ast.Ty = null;
      if (self.eatKind(.colon)) {
        type_ann = self.parseType() orelse {
          self.err("expected type annotation in let");
          return;
        };
      }
      if (!self.eatKind(.assign)) {
        // Valueless declaration: `let x: Type;` (definite assignment checked
        // by sema). Requires an explicit type annotation and a semicolon.
        if (type_ann != null and self.eatKind(.semicolon)) {
          const s = try self.mkStmt(.{ .kind = .let, .name = name, .ty = type_ann });
          try stmts.append(s);
          return;
        }
        self.err("expected '=' in let");
        return;
      }
      const value = try self.parseExpr();
      if (!self.eatKind(.semicolon)) self.err("expected ';'");
      const s = try self.mkStmt(.{ .kind = .let, .name = name, .value = value, .ty = type_ann });
      try stmts.append(s);
      return;
    }
    // assignment: IDENT, *lv, or field chain '=' expr ';'
    if ((self.peek().kind == .ident or self.peek().kind == .star) and !isControlStart(self.peek().text)) {
      const save = self.pos;
      const lhs = try self.parseUnary();
      if (self.eatKind(.assign)) {
        if (isAssignable(lhs)) {
          const value = try self.parseExpr();
          if (!self.eatKind(.semicolon)) self.err("expected ';'");
          if (lhs.kind == .ident) {
            const s = try self.mkStmt(.{ .kind = .assign, .name = lhs.text, .value = value });
            try stmts.append(s);
          } else {
            const s = try self.mkStmt(.{ .kind = .assign, .target = lhs, .value = value });
            try stmts.append(s);
          }
          return;
        }
        self.err("invalid assignment target");
        const value = try self.parseExpr();
        if (!self.eatKind(.semicolon)) self.err("expected ';'");
        const s = try self.mkStmt(.{ .kind = .expr_stmt, .value = value });
        try stmts.append(s);
        return;
      }
      self.pos = save;
    }
    if (self.eatText("if")) {
      if (!self.eatKind(.lparen)) {
        self.err("expected '(' after 'if'");
        return;
      }
      const cond = try self.parseExpr();
      if (!self.eatKind(.rparen)) self.err("expected ')'");
      const then = try self.parseBlock();
      var else_body: ?std.ArrayList(*ast.Stmt) = null;
      if (self.eatText("else")) {
        else_body = try self.parseBlock();
      }
      const s = try self.mkStmt(.{ .kind = .if_, .cond = cond, .then = then, .else_body = else_body });
      try stmts.append(s);
      return;
    }
    if (self.eatText("while")) {
      if (!self.eatKind(.lparen)) {
        self.err("expected '(' after 'while'");
        return;
      }
      const cond = try self.parseExpr();
      if (!self.eatKind(.rparen)) self.err("expected ')'");
      const body = try self.parseBlock();
      const s = try self.mkStmt(.{ .kind = .while_, .cond = cond, .then = body });
      try stmts.append(s);
      return;
    }
    if (self.eatText("for")) {
      if (!self.eatKind(.lparen)) {
        self.err("expected '(' after 'for'");
        return;
      }
      var init_stmt: ?*ast.Stmt = null;
      if (self.checkKind(.semicolon)) {
        _ = self.advance();
      } else {
        var tmp = std.ArrayList(*ast.Stmt).init(self.alloc);
        try self.parseStmt(&tmp);
        if (tmp.items.len > 0) init_stmt = tmp.items[0];
      }
      var cond: ?*ast.Expr = null;
      if (self.checkKind(.semicolon)) {
        _ = self.advance();
      } else {
        cond = try self.parseExpr();
        if (!self.eatKind(.semicolon)) self.err("expected ';' after for condition");
      }
      var step_stmt: ?*ast.Stmt = null;
      if (!self.checkKind(.rparen)) {
        const save = self.pos;
        const lhs = try self.parseUnary();
        if (self.eatKind(.assign)) {
          if (isAssignable(lhs)) {
            const value = try self.parseExpr();
            if (lhs.kind == .ident) {
              step_stmt = try self.mkStmt(.{ .kind = .assign, .name = lhs.text, .value = value });
            } else {
              step_stmt = try self.mkStmt(.{ .kind = .assign, .target = lhs, .value = value });
            }
          } else {
            self.err("invalid assignment target in for step");
          }
        } else {
          self.pos = save;
          const e = try self.parseExpr();
          step_stmt = try self.mkStmt(.{ .kind = .expr_stmt, .value = e });
        }
      }
      if (!self.eatKind(.rparen)) self.err("expected ')' after for");
      const body = try self.parseBlock();
      const s = try self.mkStmt(.{
        .kind = .for_,
        .cond = cond,
        .then = body,
        .init_stmt = init_stmt,
        .step_stmt = step_stmt,
      });
      try stmts.append(s);
      return;
    }
    if (self.eatText("return")) {
      if (self.checkKind(.semicolon)) {
        _ = self.advance();
        const s = try self.mkStmt(.{ .kind = .return_, .value = null });
        try stmts.append(s);
        return;
      }
      const value = try self.parseExpr();
      if (!self.eatKind(.semicolon)) self.err("expected ';'");
      const s = try self.mkStmt(.{ .kind = .return_, .value = value });
      try stmts.append(s);
      return;
    }
    if (self.eatText("break")) {
      if (!self.eatKind(.semicolon)) self.err("expected ';' after break");
      try stmts.append(try self.mkStmt(.{ .kind = .break_ }));
      return;
    }
    if (self.eatText("continue")) {
      if (!self.eatKind(.semicolon)) self.err("expected ';' after continue");
      try stmts.append(try self.mkStmt(.{ .kind = .continue_ }));
      return;
    }
    const value = try self.parseExpr();
    if (!self.eatKind(.semicolon)) self.err("expected ';'");
    const s = try self.mkStmt(.{ .kind = .expr_stmt, .value = value });
    try stmts.append(s);
  }

  fn parseExpr(self: *Parser) ParseErr!*ast.Expr {
    return self.parseLogicalOr();
  }

  fn parseLogicalOr(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseLogicalAnd();
    while (self.eatKind(.pipe_pipe)) {
      const rhs = try self.parseLogicalAnd();
      const n = try self.mkExpr(.{ .kind = .binary, .op = .or_, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseLogicalAnd(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseBitOr();
    while (self.eatKind(.amp_amp)) {
      const rhs = try self.parseBitOr();
      const n = try self.mkExpr(.{ .kind = .binary, .op = .and_, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseBitOr(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseBitXor();
    while (self.eatKind(.pipe)) {
      const rhs = try self.parseBitXor();
      const n = try self.mkExpr(.{ .kind = .binary, .op = .bor, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseBitXor(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseBitAnd();
    while (self.eatKind(.caret)) {
      const rhs = try self.parseBitAnd();
      const n = try self.mkExpr(.{ .kind = .binary, .op = .bxor, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseBitAnd(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseComparison();
    while (self.eatKind(.amp)) {
      const rhs = try self.parseComparison();
      const n = try self.mkExpr(.{ .kind = .binary, .op = .band, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseShift(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseAdditive();
    while (self.checkKind(.shl) or self.checkKind(.shr)) {
      const op: ast.Op = if (self.checkKind(.shl)) .shl else .shr;
      _ = self.advance();
      const rhs = try self.parseAdditive();
      const n = try self.mkExpr(.{ .kind = .binary, .op = op, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseComparison(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseShift();
    while (true) {
      const k = self.peek().kind;
      if (k != .eq_eq and k != .ne and k != .lt and k != .le and k != .gt and k != .ge) break;
      const op: ast.Op = blk: {
        break :blk switch (k) {
          .eq_eq => .eq,
          .ne => .ne,
          .lt => .lt,
          .le => .le,
          .gt => .gt,
          .ge => .ge,
          else => unreachable,
        };
      };
      _ = self.advance();
      const rhs = try self.parseShift();
      const n = try self.mkExpr(.{ .kind = .binary, .op = op, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseAdditive(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseMultiplicative();
    while (self.checkKind(.plus) or self.checkKind(.minus)) {
      const op: ast.Op = if (self.checkKind(.plus)) .add else .sub;
      _ = self.advance();
      const rhs = try self.parseMultiplicative();
      const n = try self.mkExpr(.{ .kind = .binary, .op = op, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseMultiplicative(self: *Parser) ParseErr!*ast.Expr {
    var lhs = try self.parseUnary();
    while (self.checkKind(.star) or self.checkKind(.slash) or self.checkKind(.percent)) {
      const op: ast.Op = blk: {
        break :blk switch (self.peek().kind) {
          .star => .mul,
          .slash => .div,
          .percent => .mod,
          else => unreachable,
        };
      };
      _ = self.advance();
      const rhs = try self.parseUnary();
      const n = try self.mkExpr(.{ .kind = .binary, .op = op, .lhs = lhs, .rhs = rhs });
      lhs = n;
    }
    return lhs;
  }

  fn parseUnary(self: *Parser) ParseErr!*ast.Expr {
    if (self.checkKind(.minus)) {
      _ = self.advance();
      const operand = try self.parseUnary();
      const n = try self.mkExpr(.{ .kind = .unary, .op = .neg, .operand = operand });
      return n;
    }
    if (self.checkKind(.not)) {
      _ = self.advance();
      const operand = try self.parseUnary();
      const n = try self.mkExpr(.{ .kind = .unary, .op = .not, .operand = operand });
      return n;
    }
    if (self.checkKind(.tilde)) {
      _ = self.advance();
      const operand = try self.parseUnary();
      const n = try self.mkExpr(.{ .kind = .unary, .op = .bitnot, .operand = operand });
      return n;
    }
    if (self.checkKind(.amp)) {
      _ = self.advance();
      const operand = try self.parseUnary();
      const n = try self.mkExpr(.{ .kind = .unary, .op = .addr, .operand = operand });
      return n;
    }
    if (self.checkKind(.star)) {
      _ = self.advance();
      const operand = try self.parseUnary();
      const n = try self.mkExpr(.{ .kind = .unary, .op = .deref, .operand = operand });
      return n;
    }
    return self.parsePostfix();
  }

  fn parsePostfix(self: *Parser) ParseErr!*ast.Expr {
    var e = try self.parsePrimary();
    while (true) {
      if (self.eatKind(.lparen)) {
        var args = std.ArrayList(*ast.Expr).init(self.alloc);
        if (!self.checkKind(.rparen)) {
          while (true) {
            try args.append(try self.parseExpr());
            if (!self.eatKind(.comma)) break;
          }
        }
        if (!self.eatKind(.rparen)) {
          self.err("expected ')'");
          continue;
        }
        const callee = calleeOf(e);
        const n = try self.mkExpr(.{ .kind = .call, .text = callee, .args = args });
        e = n;
        continue;
      }
      if (self.eatKind(.dot)) {
        if (self.peek().kind != .ident) {
          self.err("expected field name after '.'");
          break;
        }
        const fname = self.advance().text;
        const n = try self.mkExpr(.{ .kind = .field_access, .text = fname, .operand = e });
        e = n;
        continue;
      }
      if (self.eatKind(.lbracket)) {
        const idx = try self.parseExpr();
        if (!self.eatKind(.rbracket)) self.err("expected ']'");
        const n = try self.mkExpr(.{ .kind = .index, .operand = e, .rhs = idx });
        e = n;
        continue;
      }
      break;
    }
    return e;
  }

  fn parsePrimary(self: *Parser) ParseErr!*ast.Expr {
    const t = self.peek();
    switch (t.kind) {
      .int => {
        _ = self.advance();
        const v = std.fmt.parseInt(i64, t.text, 10) catch 0;
        return try self.mkExpr(.{ .kind = .int_lit, .text = t.text, .ival = v });
      },
      .float => {
        _ = self.advance();
        if (t.text.len > 0 and (t.text[t.text.len - 1] == 'd' or t.text[t.text.len - 1] == 'D')) {
          const body = t.text[0 .. t.text.len - 1];
          const v = std.fmt.parseFloat(f64, body) catch 0;
          return try self.mkExpr(.{ .kind = .double_lit, .text = body, .fval = v });
        }
        const v = std.fmt.parseFloat(f64, t.text) catch 0;
        return try self.mkExpr(.{ .kind = .float_lit, .text = t.text, .fval = v });
      },
      .char => {
        _ = self.advance();
        var v: i64 = 0;
        if (t.text.len > 0) {
          if (t.text[0] == '\\' and t.text.len > 1) {
            v = switch (t.text[1]) {
              'n' => 10,
              't' => 9,
              'r' => 13,
              '0' => 0,
              '\\' => 92,
              '\'' => 39,
              else => t.text[1],
            };
          } else {
            v = t.text[0];
          }
        }
        return try self.mkExpr(.{ .kind = .char_lit, .text = t.text, .ival = v });
      },
      .string => {
        _ = self.advance();
        return try self.mkExpr(.{ .kind = .string_lit, .text = t.text });
      },
      .ident => {
        _ = self.advance();
        if (std.mem.eql(u8, t.text, "true")) {
          return try self.mkExpr(.{ .kind = .bool_lit, .bval = true });
        }
        if (std.mem.eql(u8, t.text, "false")) {
          return try self.mkExpr(.{ .kind = .bool_lit, .bval = false });
        }
        if (std.mem.eql(u8, t.text, "null")) {
          return try self.mkExpr(.{ .kind = .null_lit });
        }
        if (self.checkKind(.lbrace)) {
          _ = self.advance();
          var args = std.ArrayList(*ast.Expr).init(self.alloc);
          var fnames = std.ArrayList([]const u8).init(self.alloc);
          if (!self.checkKind(.rbrace)) {
            while (true) {
              if (self.peek().kind != .ident) {
                self.err("expected field name in struct literal");
                break;
              }
              const fname = self.advance().text;
              if (!self.eatKind(.colon)) {
                self.err("expected ':' in struct literal");
                break;
              }
              const val = try self.parseExpr();
              try fnames.append(fname);
              try args.append(val);
              if (!self.eatKind(.comma)) break;
            }
          }
          if (!self.eatKind(.rbrace)) self.err("expected '}' in struct literal");
          return try self.mkExpr(.{ .kind = .struct_lit, .text = t.text, .args = args, .field_names = fnames });
        }
        return try self.mkExpr(.{ .kind = .ident, .text = t.text });
      },
      .lparen => {
        const save = self.pos;
        _ = self.advance();
        if (self.tryCastType()) |cast_ty| {
          const operand = try self.parseUnary();
          return try self.mkExpr(.{ .kind = .cast, .operand = operand, .cast_ty = cast_ty });
        }
        self.pos = save;
        _ = self.advance();
        const e = try self.parseExpr();
        if (!self.eatKind(.rparen)) self.err("expected ')'");
        return e;
      },
      .lbracket => {
        _ = self.advance();
        var args = std.ArrayList(*ast.Expr).init(self.alloc);
        if (!self.checkKind(.rbracket)) {
          while (true) {
            try args.append(try self.parseExpr());
            if (!self.eatKind(.comma)) break;
          }
        }
        if (!self.eatKind(.rbracket)) self.err("expected ']' in array literal");
        return try self.mkExpr(.{ .kind = .array_lit, .args = args });
      },
      else => {
        self.err("unexpected token");
        _ = self.advance();
        return try self.mkExpr(.{ .kind = .int_lit, .text = "" });
      },
    }
  }
};

fn calleeOf(e: *ast.Expr) []const u8 {
  if (e.kind == .ident) return e.text;
  return "";
}

fn isAssignable(e: *ast.Expr) bool {
  if (e.kind == .ident) return true;
  if (e.kind == .unary and e.op == .deref) return true;
  if (e.kind == .field_access) return true;
  if (e.kind == .index) return true;
  return false;
}

