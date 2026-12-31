// Project requested iCalendar fields without normalizing the saved object.
// Folded continuation lines follow the visibility of the preceding value.
const std = @import("std");
const dav = @import("dav");
const c = dav.c;
const eq = dav.eq;
const Bytes = []const u8;
const Node = *dav.Element;

pub fn valid(node: Node) bool {
    if (!eq(node.name, c ++ "comp") or (node.component orelse "").len == 0) return false;
    var child = node.first;
    var props = false;
    var comps = false;
    while (child) |n| : (child = n.next) {
        if (eq(n.name, c ++ "comp")) {
            if (node.child(c ++ "allcomp") != null or !valid(n)) return false;
            comps = true;
        } else if (eq(n.name, c ++ "prop")) {
            if (comps or n.first != null or node.child(c ++ "allprop") != null or (n.component orelse "").len == 0) return false;
            if (n.novalue) |v| if (!eq(v, "yes") and !eq(v, "no")) return false;
            props = true;
        } else if (eq(n.name, c ++ "allprop")) {
            if (props or comps or n.first != null) return false;
            props = true;
        } else if (eq(n.name, c ++ "allcomp")) {
            if (comps or n.first != null) return false;
            comps = true;
        } else return false;
    }
    return true;
}
fn named(parent: Node, kind: Bytes, name: Bytes) ?Node {
    var child = parent.first;
    while (child) |n| : (child = n.next) if (eq(n.name, kind) and std.ascii.eqlIgnoreCase(n.component.?, name)) return n;
    return null;
}
const Scope = union(enum) { all, skip, fields: Node };
fn nested(scope: Scope, name: Bytes) Scope {
    if (scope != .fields) return scope;
    const parent = scope.fields;
    if (parent.child(c ++ "allcomp") != null) return .all;
    if (named(parent, c ++ "comp", name)) |n| return .{ .fields = n };
    return .skip;
}
fn emit(w: *std.Io.Writer, line: Bytes) !void {
    try dav.escape(w, line);
    try dav.escape(w, "\r\n");
}
pub fn write(w: *std.Io.Writer, bytes: Bytes, root: Node) !void {
    var stack: [25]Scope = undefined;
    var depth: usize = 0;
    var visible = false;
    var lines = std.mem.tokenizeAny(u8, bytes, "\r\n");
    while (lines.next()) |line| {
        if (line[0] == ' ' or line[0] == '\t') {
            if (visible) try emit(w, line);
            continue;
        }
        visible = false;
        const split = std.mem.indexOfAny(u8, line, ":;") orelse continue;
        const key = line[0..split];
        if (std.ascii.eqlIgnoreCase(key, "BEGIN")) {
            if (depth < stack.len) stack[depth] = if (depth == 0) .{ .fields = root } else nested(stack[depth - 1], line[split + 1 ..]);
            depth += 1;
            if (depth <= stack.len and stack[depth - 1] != .skip) try emit(w, line);
            continue;
        }
        if (depth == 0) continue;
        if (std.ascii.eqlIgnoreCase(key, "END")) {
            depth -= 1;
            if (depth < stack.len and stack[depth] != .skip) try emit(w, line);
            continue;
        }
        if (depth > stack.len) continue;
        const scope = stack[depth - 1];
        if (scope == .skip) continue;
        if (scope == .fields and scope.fields.child(c ++ "allprop") == null) {
            const field = named(scope.fields, c ++ "prop", key) orelse continue;
            if (eq(field.novalue orelse "no", "yes")) {
                var quoted = false;
                for (line, 0..) |ch, i| {
                    if (ch == '"') quoted = !quoted;
                    if (ch == ':' and !quoted) {
                        try emit(w, line[0 .. i + 1]);
                        break;
                    }
                }
                continue;
            }
        }
        try emit(w, line);
        visible = true;
    }
}
