const std = @import("std");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const sema = @import("sema.zig");
const codegen = @import("codegen.zig");

pub fn main() !void {
  var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
  defer arena.deinit();
  const alloc = arena.allocator();

  const args = try std.process.argsAlloc(alloc);
  defer std.process.argsFree(alloc, args);

  if (args.len < 2) {
    std.debug.print("usage: artifact_compiler <input.ac> [-o output.ll]\n", .{});
    return;
  }
  const input_path = args[1];
  var output_path: ?[]const u8 = null;
  var i: usize = 2;
  while (i < args.len) : (i += 1) {
    if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
      output_path = args[i + 1];
      i += 1;
    }
  }

  const src = std.fs.cwd().readFileAlloc(alloc, input_path, 64 * 1024 * 1024) catch |e| {
    std.debug.print("error: cannot read '{s}': {s}\n", .{ input_path, @errorName(e) });
    std.process.exit(1);
  };

  const toks = try lexer.tokenize(src, alloc);
  var p = parser.Parser.init(toks, alloc);
  var funcs = try p.parseProgram();

  var had_error = false;
  for (p.errors.items) |er| {
    std.debug.print("error: parse: {s}\n", .{er});
    had_error = true;
  }

  var checked = try sema.analyze(alloc, &funcs);
  for (checked.errors.items) |er| {
    std.debug.print("error: {s}\n", .{er});
    had_error = true;
  }

  if (had_error) std.process.exit(1);

  if (!checked.sigs.contains("main")) {
    std.debug.print("error: no 'main' function found\n", .{});
    std.process.exit(1);
  }

  const ir = try codegen.generate(alloc, funcs.items, &checked);

  if (output_path) |opath| {
    std.fs.cwd().writeFile(.{ .sub_path = opath, .data = ir }) catch |e| {
      std.debug.print("error: cannot write '{s}': {s}\n", .{ opath, @errorName(e) });
      std.process.exit(1);
    };
  } else {
    std.debug.print("{s}", .{ir});
  }
}
