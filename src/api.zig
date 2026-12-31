//! Same-origin JSON API. Mutations require a custom header and a single transaction.
const std = @import("std");
const Store = @import("store.zig");
const auth = @import("auth.zig");
const eq = @import("dav").eq;
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const Request = std.http.Server.Request;
const accounts = @import("accounts.zig");
const mail = @import("mail.zig");
const Input = accounts.Input;
const Reply = accounts.Reply;
const validLogin = accounts.validLogin;
const validLabel = accounts.validLabel;
fn validColor(value: Bytes) bool {
    if (value.len != 7 or value[0] != '#') return false;
    for (value[1..]) |ch| if (!std.ascii.isHex(ch)) return false;
    return true;
}
fn validRole(role: Bytes) bool {
    return eq(role, "editor") or eq(role, "reader");
}
fn tokenReply(a: Allocator, token: Bytes) !Reply {
    return .{ .body = try std.json.Stringify.valueAlloc(a, .{ .token = token }, .{}) };
}
fn pairedDevice(a: Allocator, db: Store, login: Bytes, key: Bytes) !Reply {
    const principal = try db.value(a, "SELECT dav_uuid FROM users WHERE login=?", &.{login}) orelse login;
    return .{ .body = try std.json.Stringify.valueAlloc(a, .{
        .token = key,
        .login = login,
        .davUsername = try auth.davUsername(a, login),
        .principal = principal,
    }, .{}) };
}
fn session(a: Allocator, db: Store, login: Bytes) !Reply {
    const key = try auth.secret(a);
    try db.exec("DELETE FROM sessions WHERE expires<=unixepoch()");
    try db.execute("INSERT INTO sessions VALUES(?,?,unixepoch()+2592000)", &.{ try auth.digest(a, key), login });
    return .{ .cookie = key };
}
fn mutate(a: Allocator, db: Store, path: Bytes, in: Input, user: ?Bytes, hash: Bytes) !Reply {
    if (eq(path, "/api/setup")) {
        if (!try auth.needsSetup(a, db)) return error.Missing;
        try auth.checkSetup(a, db, in.token);
        if (!validLogin(in.login) or !validLabel(in.title) or !validLabel(in.display) or (in.email.len > 0 and !mail.valid(in.email))) return error.Invalid;
        try db.execute("INSERT INTO users(login,password,display,email,admin) VALUES(?,?,?,nullif(?,''),1)", &.{ in.login, try auth.passwordHash(a, in.password), in.display, in.email });
        try db.execute("UPDATE calendars SET title=? WHERE id='home'", &.{in.title});
        try db.execute("INSERT INTO members(calendar,login,role) VALUES('home',?,'owner')", &.{in.login});
        try db.exec("DROP TABLE first_run");
        var reply = try session(a, db, in.login);
        reply.message = try mail.issue(a, db, in.login, "verify");
        return reply;
    }
    if (eq(path, "/api/register") and try auth.needsSetup(a, db)) return error.Forbidden;
    if (try accounts.public(a, db, path, in)) |reply| return reply;
    if (eq(path, "/api/pair")) {
        const digest = try auth.digest(a, in.token);
        const account = try db.value(a, "SELECT login FROM pairings WHERE hash=? AND expires>unixepoch()", &.{digest}) orelse return error.Expired;
        const key = try auth.secret(a);
        try db.execute("INSERT INTO devices(id,hash,label,login) SELECT ?,?,label,login FROM pairings WHERE hash=?", &.{ try auth.secret(a), try auth.digest(a, key), digest });
        try db.execute("DELETE FROM pairings WHERE hash=?", &.{digest});
        return pairedDevice(a, db, account, key);
    }
    if (eq(path, "/api/claim")) {
        const digest = try auth.digest(a, in.token);
        const member = try db.value(a, "SELECT login FROM claims JOIN members USING(login) WHERE hash=? AND expires>unixepoch() AND blocked=0", &.{digest}) orelse return error.Expired;
        try db.execute("DELETE FROM claims WHERE login=?", &.{member});
        try db.execute("DELETE FROM devices WHERE login=?", &.{member});
        const key = try auth.secret(a);
        try db.execute("INSERT INTO devices(id,hash,label,login) VALUES(?,?,'Managed device',?)", &.{ try auth.secret(a), try auth.digest(a, key), member });
        return pairedDevice(a, db, member, key);
    }
    if (eq(path, "/api/login")) {
        const userLogin = if (std.mem.indexOfScalar(u8, in.login, '@') != null)
            try db.value(a, "SELECT login FROM users WHERE email=? AND verified=1", &.{in.login}) orelse return error.Unauthorized
        else
            in.login;
        try auth.verify(a, db, userLogin, in.password);
        var reply = try session(a, db, userLogin);
        reply.remember = in.remember;
        return reply;
    }
    if (eq(path, "/api/logout")) {
        try db.execute("DELETE FROM sessions WHERE hash=?", &.{hash});
        return .{ .cookie = "" };
    }
    if (user) |u| if (!eq(path, "/api/password") and try db.value(a, "SELECT 1 FROM users WHERE login=? AND must_change=1", &.{u}) != null) return error.Forbidden;
    if (eq(path, "/api/join")) {
        const key = try auth.digest(a, in.token);
        const id = try db.value(a, "SELECT calendar FROM invitations WHERE hash=? AND expires>unixepoch()", &.{key}) orelse return error.Expired;
        const login = user orelse in.login;
        if (user == null) {
            const display = std.mem.trim(u8, in.display, " ");
            if (!validLogin(login) or (in.display.len > 0 and !validLabel(display))) return error.Invalid;
            try db.execute("INSERT INTO users(login,password,display) VALUES(?,?,?)", &.{ login, try auth.passwordHash(a, in.password), display });
        }
        try db.execute("INSERT INTO members(calendar,login,role) SELECT calendar,?,role FROM invitations WHERE hash=?", &.{ login, key });
        try db.execute("DELETE FROM invitations WHERE hash=? AND reusable=0", &.{key});
        var reply = if (user == null) try session(a, db, login) else Reply{};
        reply.body = try std.json.Stringify.valueAlloc(a, .{ .id = id }, .{});
        return reply;
    }
    const login = user orelse return error.Unauthorized;
    if (try accounts.personal(a, db, path, in, login)) |reply| return reply;
    if (eq(path, "/api/password")) {
        try auth.verify(a, db, login, in.current);
        try db.execute("UPDATE users SET password=?,must_change=0 WHERE login=?", &.{ try auth.passwordHash(a, in.password), login });
        try db.execute("DELETE FROM email_tokens WHERE login=? AND purpose='reset'", &.{login});
        try db.execute("DELETE FROM sessions WHERE login=? AND hash<>?", &.{ login, hash });
        try db.execute("DELETE FROM devices WHERE login=? AND id='initial'", &.{login});
        return .{};
    }
    if (eq(path, "/api/pairing")) {
        if (!validLabel(in.title)) return error.Invalid;
        const token = try auth.secret(a);
        try db.exec("DELETE FROM pairings WHERE expires<=unixepoch()");
        try db.execute("INSERT INTO pairings VALUES(?,?,?,unixepoch()+900) ON CONFLICT(login) DO UPDATE SET hash=excluded.hash,label=excluded.label,expires=excluded.expires", &.{ login, try auth.digest(a, token), in.title });
        return tokenReply(a, token);
    }
    if (eq(path, "/api/device")) {
        if (!validLabel(in.title)) return error.Invalid;
        const key = try auth.secret(a);
        try db.execute("INSERT INTO devices(id,hash,label,login) VALUES(?,?,?,?)", &.{ try auth.secret(a), try auth.digest(a, key), in.title, login });
        return tokenReply(a, key);
    }
    if (eq(path, "/api/revoke-device")) {
        try db.execute("DELETE FROM devices WHERE login=? AND id=?", &.{ login, in.id });
        return .{};
    }
    if (eq(path, "/api/create")) {
        if (!validLabel(in.title) or !validColor(in.color)) return error.Invalid;
        const key = (try auth.secret(a))[0..16];
        try db.execute("INSERT INTO calendars VALUES(?,?,?)", &.{ key, in.title, in.color });
        try db.execute("INSERT INTO members(calendar,login,role) VALUES(?,?,'owner')", &.{ key, login });
        return .{ .body = try std.json.Stringify.valueAlloc(a, .{ .id = key }, .{}) };
    }
    const id = in.calendar;
    const role = try db.value(a, "SELECT role FROM members WHERE calendar=? AND login=? AND blocked=0", &.{ id, login }) orelse return error.Forbidden;
    if (eq(path, "/api/notifications")) {
        if (in.enabled and (!mail.enabled() or try db.value(a, "SELECT 1 FROM users WHERE login=? AND verified=1", &.{login}) == null)) return error.Forbidden;
        try db.execute("UPDATE members SET notify=? WHERE calendar=? AND login=?", &.{ if (in.enabled) "1" else "0", id, login });
        return .{};
    }
    if (eq(path, "/api/feed")) {
        const key = try auth.secret(a);
        try db.execute("UPDATE members SET feed=? WHERE calendar=? AND login=?", &.{ try auth.digest(a, key), id, login });
        return tokenReply(a, key);
    }
    if (eq(path, "/api/revoke-feed")) {
        try db.execute("UPDATE members SET feed=NULL WHERE calendar=? AND login=?", &.{ id, login });
        return .{};
    }
    if (!eq(role, "owner")) return error.Forbidden;
    if (eq(path, "/api/household")) {
        const token = try auth.secret(a);
        try db.execute("DELETE FROM invitations WHERE calendar=? AND reusable=1", &.{id});
        try db.execute("INSERT INTO invitations VALUES (?,?,?,'editor',253402300799,1)", &.{ try auth.secret(a), try auth.digest(a, token), id });
        return tokenReply(a, token);
    }
    if (eq(path, "/api/managed")) {
        if (!validLogin(in.login)) return error.Invalid;
        try db.execute("INSERT INTO users(login,password) VALUES(?,'')", &.{in.login});
        try db.execute("INSERT INTO members(calendar,login,role) VALUES(?,?,'reader')", &.{ id, in.login });
        try db.execute("INSERT INTO managed VALUES(?,?)", &.{ in.login, id });
        return .{};
    }
    const managed = try db.value(a, "SELECT login FROM managed WHERE calendar=? AND login=?", &.{ id, in.login }) != null;
    if (eq(path, "/api/issue") or eq(path, "/api/disconnect")) {
        if (!managed) return error.Forbidden;
        try db.execute("DELETE FROM claims WHERE login=?", &.{in.login});
        if (eq(path, "/api/disconnect")) {
            try db.execute("DELETE FROM devices WHERE login=?", &.{in.login});
            return .{};
        }
        const token = try auth.secret(a);
        try db.execute("INSERT INTO claims VALUES(?,?,unixepoch()+900)", &.{ try auth.digest(a, token), in.login });
        return tokenReply(a, token);
    }
    if (eq(path, "/api/invite")) {
        if (!validRole(in.role)) return error.Invalid;
        const key = try auth.secret(a);
        try db.execute("INSERT INTO invitations VALUES (?,?,?,?,unixepoch()+604800,0)", &.{ try auth.secret(a), try auth.digest(a, key), id, in.role });
        return tokenReply(a, key);
    }
    if (eq(path, "/api/rotate-invite")) {
        if (try db.value(a, "SELECT 1 FROM invitations WHERE calendar=? AND id=? AND reusable=0 AND expires>unixepoch()", &.{ id, in.id }) == null) return error.Expired;
        const key = try auth.secret(a);
        try db.execute("UPDATE invitations SET hash=?,expires=unixepoch()+604800 WHERE calendar=? AND id=?", &.{ try auth.digest(a, key), id, in.id });
        return tokenReply(a, key);
    }
    if (eq(path, "/api/revoke-invite")) {
        try db.execute("DELETE FROM invitations WHERE calendar=? AND id=?", &.{ id, in.id });
    } else if (eq(path, "/api/update")) {
        if (!validLabel(in.title) or !validColor(in.color)) return error.Invalid;
        try db.execute("UPDATE calendars SET title=?,color=? WHERE id=?", &.{ in.title, in.color, id });
    } else if (eq(path, "/api/block")) {
        if (managed) try db.execute("DELETE FROM claims WHERE login=?", &.{in.login});
        try db.execute("UPDATE members SET blocked=1,feed=NULL WHERE calendar=? AND login=? AND role<>'owner'", &.{ id, in.login });
    } else if (eq(path, "/api/unblock")) {
        try db.execute("UPDATE members SET blocked=0 WHERE calendar=? AND login=? AND role<>'owner'", &.{ id, in.login });
    } else if (eq(path, "/api/remove")) {
        if (managed) try db.execute("DELETE FROM users WHERE login=?", &.{in.login});
        try db.execute("DELETE FROM members WHERE calendar=? AND login=? AND role<>'owner'", &.{ id, in.login });
    } else if (eq(path, "/api/role")) {
        if (!validRole(in.role)) return error.Invalid;
        if (managed) return error.Forbidden;
        try db.execute("UPDATE members SET role=? WHERE calendar=? AND login=? AND role<>'owner'", &.{ in.role, id, in.login });
    } else return error.Invalid;
    return .{};
}
fn sessionKey(req: *Request) Bytes {
    var headers = req.iterateHeaders();
    var key: Bytes = "";
    while (headers.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "Cookie")) {
            var cookies = std.mem.tokenizeScalar(u8, h.value, ';');
            while (cookies.next()) |entry| {
                const item = std.mem.trim(u8, entry, " ");
                if (std.mem.startsWith(u8, item, "qualendar=")) key = item[10..];
            }
        }
    }
    return key;
}
fn dispatch(a: Allocator, db: Store, req: *Request, path: Bytes) !Reply {
    var custom = false;
    var headers = req.iterateHeaders();
    while (headers.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "X-Qualendar") and eq(h.value, "1")) custom = true;
        if (std.ascii.eqlIgnoreCase(h.name, "Sec-Fetch-Site") and !eq(h.value, "same-origin") and !eq(h.value, "none")) return error.Forbidden;
    }
    const key = sessionKey(req);
    const hash = try auth.digest(a, key);
    const sessionQuery = "SELECT login FROM sessions WHERE hash=? AND expires>unixepoch()";
    if (req.head.method == .GET) {
        const login = try db.value(a, sessionQuery, &.{hash});
        if (eq(path, "/api/admin")) {
            if (!try accounts.admin(a, db, login orelse return error.Unauthorized)) return error.Forbidden;
            return .{ .body = (try db.value(a, @embedFile("admin.sql"), &.{})).? };
        }
        if (eq(path, "/api/state")) {
            if (login) |u| return .{ .body = (try db.value(a, @embedFile("state.sql"), &.{ u, if (mail.enabled()) "1" else "0", try auth.davUsername(a, u) })).? };
            return .{ .body = try std.json.Stringify.valueAlloc(a, .{ .login = @as(?Bytes, null), .mail = mail.enabled(), .signup = mail.registration(), .setup = try auth.needsSetup(a, db) }, .{}) };
        }
    }
    if (req.head.method != .POST or !custom) return error.Forbidden;
    if ((req.head.content_length orelse 0) > 8192) return error.Invalid;
    var scratch: [1024]u8 = undefined;
    const body = try (try req.readerExpectContinue(&scratch)).allocRemaining(a, .limited(8192));
    const input = std.json.parseFromSliceLeaky(Input, a, body, .{}) catch return error.Invalid;
    try db.exec("BEGIN IMMEDIATE");
    errdefer db.exec("ROLLBACK") catch {};
    const login = try db.value(a, sessionQuery, &.{hash});
    const result = try mutate(a, db, path, input, login, hash);
    try db.exec("COMMIT");
    return result;
}
pub fn serve(a: Allocator, db: Store, req: *Request, path: Bytes, ip: u32) !void {
    if (req.head.method == .GET and std.mem.startsWith(u8, path, "/api/export/") and std.mem.endsWith(u8, path, ".ics")) {
        const id = path["/api/export/".len .. path.len - 4];
        const hash = try auth.digest(a, sessionKey(req));
        if (try db.value(a, "SELECT 1 FROM members JOIN sessions USING(login) JOIN users USING(login) WHERE must_change=0 AND hash=? AND calendar=? AND expires>unixepoch() AND blocked=0", &.{ hash, id }) == null)
            return req.respond("", .{ .keep_alive = false, .status = .not_found });
        return @import("feed.zig").stream(a, db, req, id);
    }
    if ((eq(path, "/api/register") or eq(path, "/api/forgot") or eq(path, "/api/resend") or eq(path, "/api/send-verification") or eq(path, "/api/profile")) and !auth.allowMail(ip)) return req.respond("{}", .{ .keep_alive = false, .status = .too_many_requests });
    if ((eq(path, "/api/setup") or eq(path, "/api/login") or eq(path, "/api/password")) and !auth.allowLogin(ip)) return req.respond("{}", .{ .keep_alive = false, .status = .too_many_requests });
    var status: std.http.Status = .ok;
    const result = dispatch(a, db, req, path) catch |err| blk: {
        if (err == error.Unauthorized) _ = auth.allowFailure(ip);
        status = switch (err) {
            error.Unauthorized => .unauthorized,
            error.Forbidden => .forbidden,
            error.LastOwner => .unprocessable_entity,
            error.Missing => .not_found,
            error.Expired => .gone,
            error.Conflict => .conflict,
            error.Invalid, error.StreamTooLong => .bad_request,
            else => .internal_server_error,
        };
        break :blk Reply{};
    };
    var headers = [_]std.http.Header{ .{ .name = "Content-Type", .value = "application/json" }, .{ .name = "Cache-Control", .value = "no-store" }, .{ .name = "Set-Cookie", .value = "" } };
    if (result.cookie) |cookie| {
        const secure = std.posix.getenv("QUALENDAR_SECURE_COOKIE") != null;
        headers[2].value = try std.fmt.allocPrint(a, "qualendar={s}; HttpOnly; Path=/; SameSite=Lax{s}{s}", .{ cookie, if (cookie.len == 0) @as(Bytes, "; Max-Age=0") else if (result.remember) @as(Bytes, "; Max-Age=2592000") else @as(Bytes, ""), if (secure) @as(Bytes, "; Secure") else "" });
    }
    try req.respond(result.body, .{ .status = status, .keep_alive = false, .extra_headers = headers[0..if (result.cookie == null) @as(usize, 2) else 3] });
    if (result.message) |message| message.send(a) catch std.log.warn("Account mail delivery failed", .{});
}
