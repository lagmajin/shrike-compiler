const std = @import("std");

pub const Bridge = struct {
    h: []const u8,
    cpp: []const u8,
};

fn baseName(path: []const u8) []const u8 {
    var i = path.len;
    while (i > 0) : (i -= 1) {
        const c = path[i - 1];
        if (c == '/' or c == '\\') return path[i..];
    }
    return path;
}

fn shrikeToC(alloc: std.mem.Allocator, t: []const u8) ![]const u8 {
    const tr = std.mem.trim(u8, t, " ");
    if (std.mem.eql(u8, tr, "int")) return "int";
    if (std.mem.eql(u8, tr, "uint")) return "unsigned int";
    if (std.mem.eql(u8, tr, "short")) return "short";
    if (std.mem.eql(u8, tr, "ushort")) return "unsigned short";
    if (std.mem.eql(u8, tr, "int64")) return "long long";
    if (std.mem.eql(u8, tr, "uint64")) return "unsigned long long";
    if (std.mem.eql(u8, tr, "float")) return "float";
    if (std.mem.eql(u8, tr, "double")) return "double";
    if (std.mem.eql(u8, tr, "bool")) return "int";
    if (std.mem.eql(u8, tr, "char")) return "char";
    if (std.mem.eql(u8, tr, "void")) return "void";
    if (std.mem.eql(u8, tr, "*void")) return "void*";
    if (tr.len > 0 and tr[0] == '*') {
        const inner = std.mem.trim(u8, tr[1..], " ");
        const cinner = try shrikeToC(alloc, inner);
        return try std.fmt.allocPrint(alloc, "{s}*", .{cinner});
    }
    return try std.fmt.allocPrint(alloc, "struct {s}", .{tr});
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t");
}

pub fn generate(alloc: std.mem.Allocator, header_path: []const u8, bindings: []const u8) !Bridge {
    // Collect class names.
    var classes = std.ArrayList([]const u8).init(alloc);
    var class_set = std.StringHashMap(void).init(alloc);
    var lines = std.mem.splitScalar(u8, bindings, '\n');
    while (lines.next()) |ln| {
        const t = trim(ln);
        if (std.mem.startsWith(u8, t, "struct ") and std.mem.indexOf(u8, t, "{") != null) {
            var it = std.mem.tokenizeAny(u8, t, " \t{");
            _ = it.next();
            if (it.next()) |name| {
                if (!class_set.contains(name)) {
                    try class_set.put(name, {});
                    try classes.append(name);
                }
            }
        }
    }

    // Collect methods.
    const MethodInfo = struct { name: []const u8, params: []const u8, ret: []const u8 };
    var methods = std.ArrayList(MethodInfo).init(alloc);
    lines = std.mem.splitScalar(u8, bindings, '\n');
    while (lines.next()) |ln| {
        const t = trim(ln);
        if (!std.mem.startsWith(u8, t, "extern fn ")) continue;
        const rest = t["extern fn ".len..];
        const lp = std.mem.indexOfScalar(u8, rest, '(') orelse continue;
        const name = trim(rest[0..lp]);
        const rp = std.mem.lastIndexOfScalar(u8, rest, ')') orelse continue;
        const params = trim(rest[lp + 1 .. rp]);
        var ret: []const u8 = "void";
        if (std.mem.indexOf(u8, rest, "->")) |arrow| {
            const after = trim(rest[arrow + 2 ..]);
            if (std.mem.endsWith(u8, after, ";")) {
                ret = trim(after[0 .. after.len - 1]);
            } else {
                ret = after;
            }
        }
        try methods.append(.{ .name = name, .params = params, .ret = ret });
    }

    // Build bridge.h
    var h = std.ArrayList(u8).init(alloc);
    const hw = h.writer();
    try hw.writeAll("#ifndef SHRIKE_BRIDGE_H\n#define SHRIKE_BRIDGE_H\n\n");
    try hw.writeAll("#ifdef __cplusplus\nextern \"C\" {\n#endif\n\n");
    for (classes.items) |cls| {
        try hw.print("struct {s};\n", .{cls});
        try hw.print("struct {s}* {s}_create(void);\n", .{ cls, cls });
        try hw.print("void {s}_destroy(struct {s}* self);\n", .{ cls, cls });
    }
    try hw.writeAll("\n");
    for (methods.items) |m| {
        var cls: ?[]const u8 = null;
        for (classes.items) |c| {
            const prefix = try std.fmt.allocPrint(alloc, "{s}_", .{c});
            if (std.mem.startsWith(u8, m.name, prefix)) { cls = c; break; }
        }
        if (cls == null) continue;
        var cparams = std.ArrayList(u8).init(alloc);
        var pit = std.mem.splitScalar(u8, m.params, ',');
        var first = true;
        while (pit.next()) |part| {
            const pt = trim(part);
            if (pt.len == 0) continue;
            var pname: []const u8 = "a";
            var ptype: []const u8 = pt;
            if (std.mem.indexOfScalar(u8, pt, ':')) |colon| {
                pname = trim(pt[0..colon]);
                ptype = trim(pt[colon + 1 ..]);
            }
            const ctype = try shrikeToC(alloc, ptype);
            if (!first) try cparams.appendSlice(", ");
            first = false;
            try cparams.writer().print("{s} {s}", .{ ctype, pname });
        }
        const cret = try shrikeToC(alloc, m.ret);
        try hw.print("{s} {s}({s});\n", .{ cret, m.name, cparams.items });
    }
    try hw.writeAll("\n#ifdef __cplusplus\n}\n#endif\n\n#endif\n");

    // Build bridge.cpp
    var cpp = std.ArrayList(u8).init(alloc);
    const cpw = cpp.writer();
    const hdr_base = baseName(header_path);
    try cpw.print("#include \"{s}\"\n", .{hdr_base});
    try cpw.writeAll("#include \"bridge.h\"\n\n");
    try cpw.writeAll("#include <cstdlib>\n#include <new>\n\n");
    try cpw.writeAll("extern \"C\" {\n\n");
    for (classes.items) |cls| {
        try cpw.print("{s}* {s}_create(void) {{\n", .{ cls, cls });
        try cpw.print("    void* mem = std::malloc(sizeof({s}));\n", .{cls});
        try cpw.writeAll("    if (!mem) return nullptr;\n");
        try cpw.print("    return reinterpret_cast<{s}*>(new (mem) {s}());\n", .{ cls, cls });
        try cpw.writeAll("}\n\n");
        try cpw.print("void {s}_destroy({s}* self) {{\n", .{ cls, cls });
        try cpw.writeAll("    if (!self) return;\n");
        try cpw.print("    reinterpret_cast<{s}*>(self)->~{s}();\n", .{ cls, cls });
        try cpw.writeAll("    std::free(self);\n}\n\n");
    }
    for (methods.items) |m| {
        var cls: ?[]const u8 = null;
        for (classes.items) |c| {
            const prefix = try std.fmt.allocPrint(alloc, "{s}_", .{c});
            if (std.mem.startsWith(u8, m.name, prefix)) { cls = c; break; }
        }
        if (cls == null) continue;
        const c = cls.?;
        const method = m.name[c.len + 1 ..];

        // detect self
        var has_self = false;
        var param_names = std.ArrayList([]const u8).init(alloc);
        var param_types = std.ArrayList([]const u8).init(alloc);
        var pit = std.mem.splitScalar(u8, m.params, ',');
        while (pit.next()) |part| {
            const pt = trim(part);
            if (pt.len == 0) continue;
            var pname: []const u8 = "a";
            var ptype: []const u8 = pt;
            if (std.mem.indexOfScalar(u8, pt, ':')) |colon| {
                pname = trim(pt[0..colon]);
                ptype = trim(pt[colon + 1 ..]);
            }
            if (std.mem.eql(u8, pname, "self")) has_self = true;
            try param_names.append(pname);
            try param_types.append(ptype);
        }

        // C param list (all params)
        var cparams = std.ArrayList(u8).init(alloc);
        for (param_names.items, 0..) |pn, idx| {
            if (idx > 0) try cparams.appendSlice(", ");
            const ctype = try shrikeToC(alloc, param_types.items[idx]);
            try cparams.writer().print("{s} {s}", .{ ctype, pn });
        }

        // forwarding arg list (non-self params only)
        var fwd = std.ArrayList(u8).init(alloc);
        for (param_names.items) |pn| {
            if (std.mem.eql(u8, pn, "self")) continue;
            if (fwd.items.len > 0) try fwd.appendSlice(", ");
            try fwd.appendSlice(pn);
        }

        const cret = try shrikeToC(alloc, m.ret);
        try cpw.print("{s} {s}({s}) {{\n", .{ cret, m.name, cparams.items });
        if (has_self) {
            if (std.mem.eql(u8, cret, "void")) {
                try cpw.print("    reinterpret_cast<{s}*>(self)->{s}({s});\n", .{ c, method, fwd.items });
            } else {
                try cpw.print("    return reinterpret_cast<{s}*>(self)->{s}({s});\n", .{ c, method, fwd.items });
            }
        } else {
            if (std.mem.eql(u8, cret, "void")) {
                try cpw.print("    {s}::{s}({s});\n", .{ c, method, fwd.items });
            } else {
                try cpw.print("    return {s}::{s}({s});\n", .{ c, method, fwd.items });
            }
        }
        try cpw.writeAll("}\n\n");
    }
    try cpw.writeAll("}\n");

    return Bridge{ .h = try h.toOwnedSlice(), .cpp = try cpp.toOwnedSlice() };
}