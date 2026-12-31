//! Stream one VCALENDAR. Keep only timezone IDs across event rows.
const std = @import("std");
const auth = @import("auth.zig");
const Store = @import("store.zig");
const eq = @import("dav").eq;
const Bytes = []const u8;
const Request = std.http.Server.Request;
fn denied(req: *Request) !void {
    return req.respond("", .{ .keep_alive = false, .status = .not_found });
}
const feed_headers = [_]std.http.Header{
    .{ .name = "Content-Type", .value = "text/calendar; charset=utf-8" },
    .{ .name = "Cache-Control", .value = "private, no-store" },
};
pub fn serve(a: std.mem.Allocator, db: Store, req: *Request, path: Bytes) !void {
    const prefix = "/feed/";
    const suffix = "/calendar.ics";
    if ((req.head.method != .GET and req.head.method != .HEAD) or !std.mem.endsWith(u8, path, suffix) or path.len <= prefix.len + suffix.len) return denied(req);
    const token = path[prefix.len .. path.len - suffix.len];
    // PHP issued 16 random bytes as unpadded base64url. Zig issues 24 bytes as hex.
    if (token.len != 22 and token.len != 48) return denied(req);
    const id = try db.value(a, "SELECT calendar FROM members WHERE feed=? AND blocked=0", &.{try auth.digest(a, token)}) orelse return denied(req);
    if (req.head.method == .HEAD) {
        var buf: [512]u8 = undefined;
        var response = try req.respondStreaming(&buf, .{ .respond_options = .{ .keep_alive = false, .extra_headers = &feed_headers } });
        return response.end();
    }
    return stream(a, db, req, id);
}
pub fn stream(a: std.mem.Allocator, db: Store, req: *Request, id: Bytes) !void {
    const title = (try db.value(a, "SELECT title FROM calendars WHERE id=?", &.{id})) orelse return denied(req);
    var buf: [8192]u8 = undefined;
    var response = try req.respondStreaming(&buf, .{ .respond_options = .{ .keep_alive = false, .extra_headers = &feed_headers } });
    const w = &response.writer;
    try w.writeAll("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Qualendar//EN\r\nX-WR-CALNAME:");
    for (title) |ch| {
        if (ch == ';' or ch == ',' or ch == '\\') try w.writeByte('\\');
        try w.writeByte(ch);
    }
    try w.writeAll("\r\n");
    var zones = std.StringHashMap(void).init(a);
    const rows = try db.scoped(id).changes(-1);
    defer rows.close();
    while (try rows.next()) {
        const bytes = rows.text(2) orelse continue;
        var lines = std.mem.tokenizeAny(u8, bytes, "\r\n");
        var event = false;
        var zone: ?usize = null;
        var tzid: Bytes = "";
        while (lines.next()) |line| {
            if (eq(line, "BEGIN:VTIMEZONE")) {
                zone = @intFromPtr(line.ptr) - @intFromPtr(bytes.ptr);
                tzid = "";
            }
            if (zone) |start| {
                if (std.mem.startsWith(u8, line, "TZID:")) tzid = line[5..];
                if (eq(line, "END:VTIMEZONE")) {
                    if (!zones.contains(tzid)) {
                        try zones.put(try a.dupe(u8, tzid), {});
                        var parts = std.mem.tokenizeAny(u8, bytes[start .. @intFromPtr(line.ptr) - @intFromPtr(bytes.ptr) + line.len], "\r\n");
                        while (parts.next()) |part| try w.print("{s}\r\n", .{part});
                    }
                    zone = null;
                }
                continue;
            }
            if (eq(line, "BEGIN:VEVENT")) event = true;
            if (event) try w.print("{s}\r\n", .{line});
            if (eq(line, "END:VEVENT")) event = false;
        }
    }
    try w.writeAll("END:VCALENDAR\r\n");
    try response.end();
}
