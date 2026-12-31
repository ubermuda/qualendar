const std = @import("std");
const eq = @import("dav").eq;
const mail = @import("mail.zig");
const auth = @import("auth.zig");
const Store = @import("store.zig");
const Bytes = []const u8;
const Allocator = std.mem.Allocator;

pub const Input = struct {
    login: Bytes = "",
    password: Bytes = "",
    current: Bytes = "",
    calendar: Bytes = "",
    title: Bytes = "",
    color: Bytes = "#4078D0",
    role: Bytes = "",
    id: Bytes = "",
    token: Bytes = "",
    email: Bytes = "",
    display: Bytes = "",
    enabled: bool = false,
    remember: bool = false,
    admin: ?bool = null,
};
pub const Reply = struct { body: Bytes = "{}", cookie: ?Bytes = null, remember: bool = false, message: ?mail.Message = null };

pub fn validLabel(value: Bytes) bool {
    if (value.len > 100 or std.mem.trim(u8, value, " ").len == 0 or !std.unicode.utf8ValidateSlice(value)) return false;
    for (value) |ch| if (ch < 32) return false;
    return true;
}
pub fn validLogin(value: Bytes) bool {
    if (value.len < 2 or value.len > 32) return false;
    for (value) |ch| if (!std.ascii.isLower(ch) and !std.ascii.isDigit(ch) and ch != '-' and ch != '_') return false;
    return true;
}
pub fn admin(a: Allocator, db: Store, user: Bytes) !bool {
    return try db.value(a, "SELECT 1 FROM users WHERE login=? AND admin=1 AND must_change=0", &.{user}) != null;
}
fn profile(a: Allocator, db: Store, user: Bytes, in: Input) !Reply {
    if (!validLabel(in.display) or (in.email.len > 0 and !mail.valid(in.email))) return error.Invalid;
    const old = try db.value(a, "SELECT email FROM users WHERE login=?", &.{user}) orelse "";
    try db.execute("UPDATE users SET display=? WHERE login=?", &.{ in.display, user });
    if (std.ascii.eqlIgnoreCase(old, in.email)) return .{};
    try db.execute("UPDATE users SET email=nullif(?,''),verified=0 WHERE login=?", &.{ in.email, user });
    try db.execute("UPDATE members SET notify=0 WHERE login=?", &.{user});
    try db.execute("DELETE FROM email_tokens WHERE login=?", &.{user});
    return .{ .message = try mail.issue(a, db, user, "verify") };
}
pub fn public(a: Allocator, db: Store, path: Bytes, in: Input) !?Reply {
    if (eq(path, "/api/register")) {
        if (!mail.registration()) return error.Forbidden;
        if (!validLogin(in.login) or !validLabel(in.display) or !mail.valid(in.email)) return error.Invalid;
        // Password is chosen by the recipient, never by a third party starting signup.
        try db.execute("INSERT INTO users(login,password,display,email,pending) VALUES(?,'!',?,?,1)", &.{ in.login, in.display, in.email });
        return Reply{ .message = try mail.issue(a, db, in.login, "verify") };
    }
    if (eq(path, "/api/forgot") or eq(path, "/api/resend")) {
        const user = try db.value(a, "SELECT login FROM users WHERE email=?", &.{in.email}) orelse return Reply{};
        return Reply{ .message = try mail.issue(a, db, user, if (eq(path, "/api/forgot")) "reset" else "verify") };
    }
    const verify = eq(path, "/api/verify");
    if (!verify and !eq(path, "/api/reset")) return null;
    const token = try auth.digest(a, in.token);
    const user = try db.value(a, "SELECT login FROM email_tokens WHERE hash=? AND purpose=? AND expires>unixepoch()", &.{ token, if (verify) "verify" else "reset" }) orelse return error.Expired;
    const pending = try db.value(a, "SELECT 1 FROM users WHERE login=? AND pending=1", &.{user}) != null;
    if (pending or !verify) {
        try db.execute("UPDATE users SET password=?,must_change=0,pending=0 WHERE login=?", &.{ try auth.passwordHash(a, in.password), user });
        try db.execute("DELETE FROM sessions WHERE login=?", &.{user});
        if (!verify) try db.execute(if (in.enabled) "DELETE FROM devices WHERE login=?" else "DELETE FROM devices WHERE login=? AND id='initial'", &.{user});
    }
    if (verify) try db.execute("UPDATE users SET verified=1 WHERE login=?", &.{user});
    try db.execute("DELETE FROM email_tokens WHERE hash=?", &.{token});
    return Reply{};
}

pub fn personal(a: Allocator, db: Store, path: Bytes, in: Input, user: Bytes) !?Reply {
    if (eq(path, "/api/profile")) {
        const old = try db.value(a, "SELECT email FROM users WHERE login=?", &.{user}) orelse "";
        if (!std.ascii.eqlIgnoreCase(old, in.email)) try auth.verify(a, db, user, in.current);
        return try profile(a, db, user, in);
    }
    if (eq(path, "/api/send-verification")) return Reply{ .message = try mail.issue(a, db, user, "verify") };
    if (eq(path, "/api/forget-device")) {
        try db.execute("DELETE FROM revoked_devices WHERE login=? AND id=?", &.{ user, in.id });
        return Reply{};
    }
    if (eq(path, "/api/cancel-pairing") or eq(path, "/api/revoke-all")) {
        try db.execute("DELETE FROM pairings WHERE login=?", &.{user});
        if (eq(path, "/api/cancel-pairing")) return Reply{};
        try db.execute("DELETE FROM devices WHERE login=?", &.{user});
        return Reply{};
    }
    if (eq(path, "/api/rotate-device")) {
        if (try db.value(a, "SELECT 1 FROM devices WHERE id=? AND login=?", &.{ in.id, user }) == null) return error.Forbidden;
        const key = try auth.secret(a);
        try db.execute("UPDATE devices SET hash=?,last_used=NULL WHERE id=? AND login=?", &.{ try auth.digest(a, key), in.id, user });
        return Reply{ .body = try std.json.Stringify.valueAlloc(a, .{ .token = key }, .{}) };
    }
    if (!std.mem.startsWith(u8, path, "/api/admin/")) return null;
    if (!try admin(a, db, user)) return error.Forbidden;
    return try administer(a, db, path["/api/admin/".len..], in, user);
}
fn administer(a: Allocator, db: Store, op: Bytes, in: Input, actor: Bytes) !Reply {
    const id = in.calendar;
    const login = in.login;
    if (eq(op, "rename")) {
        if (!validLabel(in.title)) return error.Invalid;
        try db.execute("UPDATE calendars SET title=? WHERE id=?", &.{ in.title, id });
    } else if (eq(op, "delete-calendar")) {
        try db.execute("DELETE FROM calendars WHERE id=?", &.{id});
    } else if (eq(op, "block") or eq(op, "remove") or eq(op, "unblock") or eq(op, "promote")) {
        if (try db.value(a, "SELECT 1 FROM members WHERE calendar=? AND login=?", &.{ id, login }) == null) return error.Missing;
        if (eq(op, "promote")) {
            if (try db.value(a, "SELECT 1 FROM managed WHERE login=?", &.{login}) != null) return error.Forbidden;
            try db.execute("UPDATE members SET role='owner' WHERE calendar=? AND login=? AND blocked=0", &.{ id, login });
        } else if (eq(op, "unblock")) {
            try db.execute("UPDATE members SET blocked=0 WHERE calendar=? AND login=?", &.{ id, login });
        } else {
            try db.execute("DELETE FROM claims WHERE login=?", &.{login});
            if (eq(op, "block")) {
                try db.execute("UPDATE members SET blocked=1,feed=NULL WHERE calendar=? AND login=?", &.{ id, login });
            } else {
                try db.execute("DELETE FROM users WHERE login=? AND login IN (SELECT login FROM managed WHERE calendar=?)", &.{ login, id });
                try db.execute("DELETE FROM members WHERE calendar=? AND login=?", &.{ id, login });
            }
            if (try db.value(a, "SELECT 1 FROM members WHERE calendar=? AND role='owner' AND blocked=0", &.{id}) == null) return error.LastOwner;
        }
    } else {
        if (try db.value(a, "SELECT 1 FROM users WHERE login=? AND password<>''", &.{login}) == null) return error.Missing;
        if (eq(op, "edit")) {
            if (in.admin) |grant| {
                if (eq(login, actor)) return error.Forbidden;
                if (try db.value(a, "SELECT 1 FROM users WHERE login=? AND pending=1", &.{login}) != null) return error.Invalid;
                try db.execute("UPDATE users SET admin=? WHERE login=?", &.{ if (grant) "1" else "0", login });
            }
            return profile(a, db, login, in);
        }
        if (eq(op, "resend")) return .{ .message = try mail.issue(a, db, login, "verify") };
        if (eq(op, "verify")) {
            if (try db.value(a, "SELECT 1 FROM users WHERE login=? AND email IS NOT NULL AND pending=0", &.{login}) == null) return error.Invalid;
            try db.execute("UPDATE users SET verified=1 WHERE login=?", &.{login});
            try db.execute("DELETE FROM email_tokens WHERE login=? AND purpose='verify'", &.{login});
        } else if (eq(login, actor)) return error.Forbidden else if (eq(op, "force-change")) {
            try db.execute("UPDATE users SET must_change=1 WHERE login=?", &.{login});
            try db.execute("DELETE FROM sessions WHERE login=?", &.{login});
        } else if (eq(op, "delete-user")) {
            if (try db.value(a, "SELECT 1 FROM members x WHERE x.login=? AND x.role='owner' AND x.blocked=0 AND EXISTS (SELECT 1 FROM members y WHERE y.calendar=x.calendar AND y.login<>x.login) AND NOT EXISTS (SELECT 1 FROM members z WHERE z.calendar=x.calendar AND z.role='owner' AND z.blocked=0 AND z.login<>x.login)", &.{login}) != null) return error.LastOwner;
            try db.execute("DELETE FROM calendars WHERE id IN (SELECT calendar FROM members WHERE login=?) AND NOT EXISTS (SELECT 1 FROM members WHERE calendar=calendars.id AND login<>?)", &.{ login, login });
            try db.execute("DELETE FROM users WHERE login=?", &.{login});
        } else return error.Invalid;
    }
    return .{};
}
