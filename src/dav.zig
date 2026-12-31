//! Namespace-aware DAV request parsing. All slices live in the caller's request arena.
const std = @import("std");
const xml = @cImport(@cInclude("expat.h"));
const Bytes = []const u8;
pub const d = "DAV: ";
pub const c = "urn:ietf:params:xml:ns:caldav ";
pub fn eq(a: Bytes, b: Bytes) bool {
    return std.mem.eql(u8, a, b);
}

pub const Element = struct {
    name: Bytes,
    parent: ?*Element = null,
    first: ?*Element = null,
    last: ?*Element = null,
    next: ?*Element = null,
    text: std.ArrayList(u8) = .empty,
    component: ?Bytes = null,
    start: ?Bytes = null,
    end: ?Bytes = null,
    collation: ?Bytes = null,
    negate: ?Bytes = null,
    novalue: ?Bytes = null,

    pub fn child(self: *const Element, name: Bytes) ?*Element {
        var node = self.first;
        while (node) |n| : (node = n.next) if (eq(n.name, name)) return n;
        return null;
    }
    pub fn value(self: *const Element) Bytes {
        return std.mem.trim(u8, self.text.items, " \r\n\t");
    }
};

const Parser = struct {
    arena: std.mem.Allocator,
    handle: xml.XML_Parser,
    root: ?*Element = null,
    current: ?*Element = null,
    depth: usize = 0,
    count: usize = 0,

    fn from(ptr: ?*anyopaque) *Parser {
        return @ptrCast(@alignCast(ptr.?));
    }
    fn stop(self: *Parser) void {
        _ = xml.XML_StopParser(self.handle, 0);
    }
    fn start(ctx: ?*anyopaque, raw: [*c]const u8, attrs: [*c]const [*c]const u8) callconv(.c) void {
        const self = from(ctx);
        self.depth += 1;
        self.count += 1;
        if (self.depth > 24 or self.count > 2048) return self.stop();
        const n = self.arena.create(Element) catch return self.stop();
        n.* = .{ .name = self.arena.dupe(u8, std.mem.span(raw)) catch return self.stop(), .parent = self.current };
        var i: usize = 0;
        while (attrs[i] != null) : (i += 2) {
            if (eq(std.mem.span(attrs[i]), "collation")) n.collation = self.arena.dupe(u8, std.mem.span(attrs[i + 1])) catch return self.stop();
            if (eq(std.mem.span(attrs[i]), "novalue")) n.novalue = self.arena.dupe(u8, std.mem.span(attrs[i + 1])) catch return self.stop();
            if (eq(std.mem.span(attrs[i]), "negate-condition")) n.negate = self.arena.dupe(u8, std.mem.span(attrs[i + 1])) catch return self.stop();
            if (eq(std.mem.span(attrs[i]), "name")) n.component = self.arena.dupe(u8, std.mem.span(attrs[i + 1])) catch return self.stop();
            if (eq(std.mem.span(attrs[i]), "start")) n.start = self.arena.dupe(u8, std.mem.span(attrs[i + 1])) catch return self.stop();
            if (eq(std.mem.span(attrs[i]), "end")) n.end = self.arena.dupe(u8, std.mem.span(attrs[i + 1])) catch return self.stop();
        }
        if (self.current) |parent| {
            if (parent.last) |last| last.next = n else parent.first = n;
            parent.last = n;
        } else self.root = n;
        self.current = n;
    }
    fn end(ctx: ?*anyopaque, _: [*c]const u8) callconv(.c) void {
        const self = from(ctx);
        self.depth -= 1;
        if (self.current) |n| self.current = n.parent;
    }
    fn data(ctx: ?*anyopaque, s: [*c]const u8, len: c_int) callconv(.c) void {
        const self = from(ctx);
        if (self.current) |n| n.text.appendSlice(self.arena, s[0..@intCast(len)]) catch self.stop();
    }
    fn doctype(ctx: ?*anyopaque, _: [*c]const u8, _: [*c]const u8, _: [*c]const u8, _: c_int) callconv(.c) void {
        from(ctx).stop();
    }
};

pub fn parse(arena: std.mem.Allocator, body: Bytes) !*Element {
    if (body.len > 256 * 1024) return error.InvalidXml;
    const p = xml.XML_ParserCreateNS("UTF-8", ' ') orelse return error.OutOfMemory;
    defer xml.XML_ParserFree(p);
    var state: Parser = .{ .arena = arena, .handle = p };
    xml.XML_SetUserData(p, &state);
    xml.XML_SetElementHandler(p, Parser.start, Parser.end);
    xml.XML_SetCharacterDataHandler(p, Parser.data);
    xml.XML_SetStartDoctypeDeclHandler(p, Parser.doctype);
    if (xml.XML_Parse(p, body.ptr, @intCast(body.len), 1) != xml.XML_STATUS_OK) return error.InvalidXml;
    return state.root orelse error.InvalidXml;
}

pub fn escape(w: *std.Io.Writer, s: Bytes) !void {
    var pos: usize = 0;
    for (s, 0..) |ch, i| {
        const subst: Bytes = switch (ch) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '\r' => "&#13;",
            '"' => "&quot;",
            39 => "&apos;",
            else => continue,
        };
        try w.writeAll(s[pos..i]);
        try w.writeAll(subst);
        pos = i + 1;
    }
    try w.writeAll(s[pos..]);
}

test "namespace and text, no DTD" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const root = try parse(a.allocator(), "<sync-collection xmlns='DAV:'><href>a&amp;b</href></sync-collection>");
    try std.testing.expect(eq(root.child(d ++ "href").?.value(), "a&b"));
    try std.testing.expectError(error.InvalidXml, parse(a.allocator(), "<!DOCTYPE a><a/>"));
}

pub fn etag(buf: *[32]u8, rev: i64) Bytes {
    return std.fmt.bufPrint(buf, "\"{d}\"", .{rev}) catch unreachable;
}
pub const Conditions = struct {
    match: ?Bytes = null,
    none: ?Bytes = null,
    fn contains(list: Bytes, current: ?Bytes, weak: bool) bool {
        const tag = current orelse return false;
        var it = std.mem.splitScalar(u8, list, ',');
        while (it.next()) |part| {
            const val = std.mem.trim(u8, part, " \t");
            if (eq(val, "*") or eq(val, tag) or (weak and std.mem.startsWith(u8, val, "W/") and eq(val[2..], tag))) return true;
        }
        return false;
    }
    pub fn accepts(self: Conditions, rev: ?i64) bool {
        var buf: [32]u8 = undefined;
        return self.acceptsTag(if (rev) |r| etag(&buf, r) else null);
    }
    pub fn acceptsTag(self: Conditions, current: ?Bytes) bool {
        if (self.match) |m| if (!contains(m, current, false)) return false;
        if (self.none) |n| if (contains(n, current, true)) return false;
        return true;
    }
};

pub const Message = struct {
    method: enum { propfind, proppatch, report, http },
    request: std.http.Server.Request,
};

/// Call on a fresh connection. For .http, read the original method from request.head.
pub fn receive(server: *std.http.Server) !Message {
    const reader = server.reader.in;
    // std.http.Method has no DAV verbs. Use POST's body framing for these
    // exact DAV methods, leaving the request target and headers untouched.
    const verb = try reader.peekDelimiterExclusive(' ');
    const find = eq(verb, "PROPFIND");
    const report = eq(verb, "REPORT");
    const patch = eq(verb, "PROPPATCH");
    if (find or report or patch) {
        reader.toss(verb.len - 4);
        @memcpy(verb[verb.len - 4 ..], "POST");
    }

    return .{ .method = if (find) .propfind else if (report) .report else if (patch) .proppatch else .http, .request = try server.receiveHead() };
}

test "strong matches for updates and weak comparisons for cache validation" {
    try std.testing.expect(!(Conditions{ .match = "W/\"2\"" }).accepts(2));
    try std.testing.expect(!(Conditions{ .none = "W/\"2\"" }).accepts(2));
    try std.testing.expect((Conditions{ .match = "\"1\", \"2\"" }).accepts(2));
    try std.testing.expect(!(Conditions{ .match = "*" }).accepts(null));
    try std.testing.expect((Conditions{ .none = "*" }).accepts(null));
}
