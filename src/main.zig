const std = @import("std");
const dav = @import("dav");
const Store = @import("store.zig");
const auth = @import("auth.zig");
const reports = @import("reports.zig");
const eq = dav.eq;
const Bytes = []const u8;
const Request = std.http.Server.Request;
const Header = std.http.Header;
const Status = std.http.Status;
const allow = "OPTIONS, PROPFIND, PROPPATCH, REPORT, GET, HEAD, PUT, DELETE";
const options = [_]Header{ .{ .name = "DAV", .value = "1, calendar-access, sync-collection" }, .{ .name = "Allow", .value = allow } };

// A client can key its saved HTTP Basic credentials by hostname and realm.
var challenge: Bytes = "Basic realm=\"Qualendar\"";
fn configureLegacy(db: Store) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const uuidHomes = try db.value(a, "SELECT 1 FROM users WHERE dav_uuid IS NOT NULL LIMIT 1", &.{}) != null;
    if (uuidHomes)
        challenge = "Basic realm=\"sabre/dav\", charset=\"UTF-8\"";
    auth.qualified_names = uuidHomes or std.posix.getenv("QUALENDAR_LEGACY_APP_SECRET") != null;
    if ((std.posix.getenv("QUALENDAR_LEGACY_APP_SECRET") orelse "").len == 0 and
        try db.value(a, "SELECT 1 FROM devices WHERE hash GLOB 'php:*' LIMIT 1", &.{}) != null)
        return error.MissingLegacyAppSecret;
}

pub fn main() !void {
    const file = std.posix.getenv("QUALENDAR_DB") orelse "qualendar.db";
    const db = try Store.open(file);
    defer db.close();
    try auth.initialize(db);
    var args = std.process.args();
    defer args.deinit();
    _ = args.skip();
    if (args.next()) |cmd| if (!eq(cmd, "serve")) return @import("commands.zig").execute(db, cmd, &args);
    try configureLegacy(db);
    try @import("mail.zig").init();
    if (std.posix.getenv("QUALENDAR_USER_QUOTA_BYTES")) |limit| Store.quota = try std.fmt.parseInt(u63, limit, 10);
    const port = try std.fmt.parseInt(u16, std.posix.getenv("QUALENDAR_PORT") orelse "8080", 10);
    const addr = try std.net.Address.parseIp4(std.posix.getenv("QUALENDAR_BIND") orelse "127.0.0.1", port);
    var listener = try addr.listen(.{ .reuse_address = true });
    defer listener.deinit();
    std.debug.print("Listening on http://{f}/caldav/\n", .{listener.listen_address});
    if (!eq(file, ":memory:")) {
        // Each worker owns a connection. Slow readers cannot hold the only socket.
        for (0..3) |_| {
            const workerDb = try Store.open(file);
            const thread = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, acceptLoop, .{ listener, workerDb });
            thread.detach();
        }
    }
    acceptLoop(listener, db);
}
fn acceptLoop(server: std.net.Server, db: Store) void {
    var listener = server;
    while (true) {
        const conn = listener.accept() catch {
            std.Thread.sleep(50 * std.time.ns_per_ms);
            continue;
        };
        defer conn.stream.close();
        serve(conn.stream, db, conn.address.in.sa.addr) catch |err| std.log.warn("request failed: {s}", .{@errorName(err)});
    }
}

fn serve(stream: std.net.Stream, database: Store, ip: u32) !void {
    const timeout = std.posix.timeval{ .sec = 10, .usec = 0 };
    for ([_]u32{ std.posix.SO.RCVTIMEO, std.posix.SO.SNDTIMEO }) |opt|
        try std.posix.setsockopt(stream.handle, std.posix.SOL.SOCKET, opt, std.mem.asBytes(&timeout));
    var rb: [16384]u8 = undefined;
    var wb: [8192]u8 = undefined;
    var in = stream.reader(&rb);
    var out = stream.writer(&wb);
    const reader = in.interface();
    var server = std.http.Server.init(reader, &out.interface);
    var message = try dav.receive(&server);
    const req = &message.request;
    const find = message.method == .propfind;
    const patch = message.method == .proppatch;
    const report = message.method == .report;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const target = try a.dupe(u8, req.head.target);
    if (!find and !patch and !report) {
        if (std.mem.startsWith(u8, target, "/api/")) return @import("api.zig").serve(a, database, req, target, ip);
        if (std.mem.startsWith(u8, target, "/feed/")) return @import("feed.zig").serve(a, database, req, target);
        if (req.head.method == .GET or req.head.method == .HEAD) {
            if (eq(target, "/login")) return req.respond("", .{ .status = .found, .keep_alive = false, .extra_headers = &.{.{ .name = "Location", .value = "/" }} });
            if (eq(target, "/healthz")) return req.respond("ok", .{ .keep_alive = false });
            const html = "text/html; charset=utf-8";
            const files = .{ .{ "/docs", "docs.html", html }, .{ "/docs/architecture", "docs-architecture.html", html }, .{ "/docs/open-source", "docs-open-source.html", html }, .{ "/docs/self-hosting", "docs-self-hosting.html", html }, .{ "/docs/contributing", "docs-contributing.html", html }, .{ "/ai-policy", "ai-policy.html", html }, .{ "/privacy", "privacy.html", html }, .{ "/terms", "terms.html", html }, .{ "/licenses.txt", "licenses.txt", "text/plain; charset=utf-8" }, .{ "/", "index.html", "text/html; charset=utf-8" }, .{ "/theme.js", "theme.js", "text/javascript" }, .{ "/app.js", "app.js", "text/javascript" }, .{ "/app.css", "app.css", "text/css" } };
            inline for (files) |file| {
                if (eq(target, file[0])) return req.respond(@embedFile("dist/" ++ file[1]), .{ .keep_alive = false, .extra_headers = &.{
                    .{ .name = "Content-Type", .value = file[2] },                                                                                                                                        .{ .name = "Referrer-Policy", .value = "no-referrer" },
                    .{ .name = "Content-Security-Policy", .value = "default-src 'self'; font-src data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'" },
                } });
            }
        }
    }
    const discovery = eq(target, "/.well-known/caldav") or eq(target, "/.well-known/caldav/");
    if (discovery) return req.respond("", .{ .status = .moved_permanently, .keep_alive = false, .extra_headers = &.{.{ .name = "Location", .value = "/caldav/" }} });
    if (req.head.method == .OPTIONS) return req.respond("", .{ .keep_alive = false, .extra_headers = &options });
    var headers = req.iterateHeaders();
    var user: ?auth.Device = null;
    var attempted = false;
    var cond = dav.Conditions{};
    var depth: usize = 0;
    while (headers.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "Authorization")) {
            attempted = true;
            user = try auth.principal(a, database, h.value);
        }
        if (std.ascii.eqlIgnoreCase(h.name, "If-Match")) cond.match = try a.dupe(u8, h.value);
        if (std.ascii.eqlIgnoreCase(h.name, "If-None-Match")) cond.none = try a.dupe(u8, h.value);
        if (find and std.ascii.eqlIgnoreCase(h.name, "Depth")) {
            if (!eq(h.value, "0") and !eq(h.value, "1")) return empty(req, .forbidden);
            depth = if (eq(h.value, "1")) 1 else 0;
        }
    }
    if (attempted and user == null and !auth.allowFailure(ip)) return empty(req, .too_many_requests);
    if (user == null) return req.respond("", .{ .status = .unauthorized, .keep_alive = false, .extra_headers = &.{.{ .name = "WWW-Authenticate", .value = challenge }} });
    const method = req.head.method;
    var view = try reports.init(a, database, user.?.login);
    const path = try view.resolve(database, target) orelse return empty(req, .not_found);
    const db = database.scoped(view.id);
    const name = try view.objectName(path);
    if ((method == .PUT or method == .DELETE) and !view.writable) return empty(req, .forbidden);
    if (!find and !patch and !report and name == null) return empty(req, .not_found);
    if (method == .GET or method == .HEAD) {
        const row = try db.get(name.?);
        defer row.close();
        if (!try row.next()) return empty(req, .not_found);
        var tag: [32]u8 = undefined;
        const current = row.etag(&tag);
        if (!(dav.Conditions{ .match = cond.match }).acceptsTag(current)) return empty(req, .precondition_failed);
        if (!cond.acceptsTag(current)) return empty(req, .not_modified);
        return req.respond(row.text(2).?, .{ .keep_alive = false, .extra_headers = &.{
            .{ .name = "Content-Type", .value = "text/calendar; charset=utf-8" }, .{ .name = "ETag", .value = current },
        } });
    }
    if (!find and !patch and !report and method != .PUT and method != .DELETE) return empty(req, .method_not_allowed);
    var scratch: [4096]u8 = undefined;
    const limit: usize = if (method == .PUT) 1048576 else 262144;
    if ((req.head.content_length orelse 0) > limit) return empty(req, .payload_too_large);
    const body = if (req.head.content_length != null or req.head.transfer_encoding == .chunked)
        (try req.readerExpectContinue(&scratch)).allocRemaining(a, .limited(limit)) catch |err| switch (err) {
            error.StreamTooLong => return empty(req, .payload_too_large),
            else => return err,
        }
    else
        "";
    if (patch) {
        if (!eq(path, view.calendar)) return empty(req, .forbidden);
        const xml = dav.parse(a, body) catch return empty(req, .bad_request);
        return view.patch(req, db, user.?.hash, xml);
    }
    if (find or report) {
        const root = if (body.len == 0 and find) null else dav.parse(a, body) catch return empty(req, .bad_request);
        return view.run(req, db, path, find, depth, root);
    }
    const put = method == .PUT;
    const uid = if (put) eventUid(body) orelse return empty(req, .bad_request) else null;
    const change = db.write(user.?.hash, name.?, if (put) body else null, uid, cond) catch |err| return empty(req, switch (err) {
        error.Forbidden => .forbidden,
        error.Precondition => .precondition_failed,
        error.Missing => .not_found,
        error.Quota => .insufficient_storage,
        error.Conflict => .conflict,
        else => .internal_server_error,
    });
    if (!put) return empty(req, .no_content);
    var tag: [32]u8 = undefined;
    try req.respond("", .{ .status = if (change.created) .created else .no_content, .keep_alive = false, .extra_headers = &.{.{ .name = "ETag", .value = dav.etag(&tag, change.revision) }} });
    if (change.created) @import("mail.zig").notify(a, db, user.?.login, body) catch std.log.warn("Event notification failed", .{});
}
fn empty(req: *Request, status: Status) !void {
    return req.respond("", .{ .status = status, .keep_alive = false });
}

// Narrow acceptance profile for the prototype. Preserve bytes on GET.
fn eventUid(body: Bytes) ?Bytes {
    if (!std.unicode.utf8ValidateSlice(body)) return null;
    for (body) |ch| if (ch < 32 and ch != '\t' and ch != '\r' and ch != '\n') return null;
    var lines = std.mem.tokenizeAny(u8, body, "\r\n");
    if (!eq(lines.next() orelse return null, "BEGIN:VCALENDAR")) return null;
    var uid: ?Bytes = null;
    var event = false;
    var seen = false;
    var version = false;
    while (lines.next()) |line| {
        if (eq(line, "VERSION:2.0")) version = true;
        if (std.ascii.eqlIgnoreCase(line, "BEGIN:VFREEBUSY") or std.ascii.eqlIgnoreCase(line, "BEGIN:VTODO") or std.ascii.eqlIgnoreCase(line, "BEGIN:VJOURNAL")) return null;
        if (eq(line, "BEGIN:VEVENT")) {
            if (event) return null;
            event = true;
            seen = false;
        } else if (eq(line, "END:VEVENT")) {
            if (!event or !seen) return null;
            event = false;
        } else if (eq(line, "END:VCALENDAR")) {
            if (!event and version and lines.next() == null) return uid;
            return null;
        } else if (event and std.mem.startsWith(u8, line, "UID:")) {
            if (seen or line.len == 4 or (uid != null and !eq(uid.?, line[4..]))) return null;
            uid = line[4..];
            seen = true;
        }
    }
    return null;
}
