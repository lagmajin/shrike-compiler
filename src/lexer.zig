const std = @import("std");

pub const TokKind = enum {
  ident, int, float, bool, char, string,
  plus, minus, star, slash, percent,
  eq_eq, ne, not_eq, lt, le, gt, ge,
  not, assign, colon, dot, lparen, rparen, lbrace, rbrace, lbracket, rbracket, comma, semicolon,
  amp, amp_amp, pipe, pipe_pipe, caret, tilde, shl, shr,
  eof,
};

pub const Token = struct {
  kind: TokKind,
  text: []const u8,
  line: u32,
  col: u32,
};

pub fn tokenize(src: []const u8, allocator: std.mem.Allocator) !std.ArrayList(Token) {
  var toks = std.ArrayList(Token).init(allocator);
  var i: usize = 0;
  var line: u32 = 1;
  var col: u32 = 1;

  while (i < src.len) {
    const c = src[i];
    if (c == ' ' or c == '\t' or c == '\r') { i += 1; continue; }
    if (c == '\n') { i += 1; line += 1; col = 1; continue; }

    if (c == '/' and i + 1 < src.len and src[i + 1] == '/') {
      while (i < src.len and src[i] != '\n') i += 1;
      continue;
    }
    if (c == '/' and i + 1 < src.len and src[i + 1] == '*') {
      i += 2;
      while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) {
        if (src[i] == '\n') { line += 1; col = 1; } else { col += 1; }
        i += 1;
      }
      i += 2;
      continue;
    }

    const l = line;
    const cc = col;

    if (isAlpha(c)) {
      const start = i;
      while (i < src.len and (isAlpha(src[i]) or std.ascii.isDigit(src[i]))) i += 1;
      try toks.append(.{ .kind = .ident, .text = src[start..i], .line = l, .col = cc });
      continue;
    }

    if (std.ascii.isDigit(c)) {
      const start = i;
      if (c == '0' and i + 1 < src.len and src[i + 1] == 'x') {
        i += 2;
        while (i < src.len and ((src[i] >= '0' and src[i] <= '9') or (src[i] >= 'a' and src[i] <= 'f') or (src[i] >= 'A' and src[i] <= 'F'))) i += 1;
        try toks.append(.{ .kind = .int, .text = src[start..i], .line = l, .col = cc });
        continue;
      }
      while (i < src.len and std.ascii.isDigit(src[i])) i += 1;
      if (i < src.len and src[i] == '.' and i + 1 < src.len and std.ascii.isDigit(src[i + 1])) {
        i += 1;
        while (i < src.len and std.ascii.isDigit(src[i])) i += 1;
        if (i < src.len and (src[i] == 'd' or src[i] == 'D')) i += 1;
        try toks.append(.{ .kind = .float, .text = src[start..i], .line = l, .col = cc });
        continue;
      }
      try toks.append(.{ .kind = .int, .text = src[start..i], .line = l, .col = cc });
      continue;
    }

    if (c == '\'') {
      i += 1;
      const cstart = i;
      while (i < src.len and src[i] != '\'') i += 1;
      const content = src[cstart..i];
      if (i < src.len) i += 1;
      try toks.append(.{ .kind = .char, .text = content, .line = l, .col = cc });
      continue;
    }

    if (c == '"') {
      i += 1;
      const sstart = i;
      while (i < src.len and src[i] != '"') {
        if (src[i] == '\\' and i + 1 < src.len) i += 1;
        i += 1;
      }
      const content = src[sstart..i];
      if (i < src.len) i += 1;
      try toks.append(.{ .kind = .string, .text = content, .line = l, .col = cc });
      continue;
    }

    if (i + 1 < src.len) {
      const two = src[i .. i + 2];
      if (std.mem.eql(u8, two, "==")) { try toks.append(.{ .kind = .eq_eq, .text = "==", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, "!=")) { try toks.append(.{ .kind = .ne, .text = "!=", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, "<=")) { try toks.append(.{ .kind = .le, .text = "<=", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, ">=")) { try toks.append(.{ .kind = .ge, .text = ">=", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, "&&")) { try toks.append(.{ .kind = .amp_amp, .text = "&&", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, "||")) { try toks.append(.{ .kind = .pipe_pipe, .text = "||", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, "<<")) { try toks.append(.{ .kind = .shl, .text = "<<", .line = l, .col = cc }); i += 2; continue; }
      if (std.mem.eql(u8, two, ">>")) { try toks.append(.{ .kind = .shr, .text = ">>", .line = l, .col = cc }); i += 2; continue; }
    }
    const k: TokKind = blk: {
      break :blk switch (c) {
        '+' => .plus,
        '-' => .minus,
        '*' => .star,
        '/' => .slash,
        '%' => .percent,
        '!' => .not,
        '<' => .lt,
        '>' => .gt,
        '=' => .assign,
        '&' => .amp,
        '|' => .pipe,
        '^' => .caret,
        '~' => .tilde,
        ':' => .colon,
        '.' => .dot,
        '(' => .lparen,
        ')' => .rparen,
        '{' => .lbrace,
        '}' => .rbrace,
        '[' => .lbracket,
        ']' => .rbracket,
        ',' => .comma,
        ';' => .semicolon,
        else => .eof,
      };
    };
    if (k == .eof) { try toks.append(.{ .kind = .eof, .text = "", .line = l, .col = cc }); i += 1; continue; }
    try toks.append(.{ .kind = k, .text = src[i .. i + 1], .line = l, .col = cc });
    i += 1;
  }

  try toks.append(.{ .kind = .eof, .text = "end", .line = line, .col = col });
  return toks;
}

fn isAlpha(c: u8) bool {
  return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
}
