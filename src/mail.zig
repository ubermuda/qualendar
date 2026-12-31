//! SMTP is optional. Never use request headers for the origin of account links.
const std = @import("std");
const curl = @cImport(@cInclude("curl/curl.h"));
const Store = @import("store.zig");
const template = @import("email_template.zig");
const auth = @import("auth.zig");
const eq = @import("dav").eq;
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const env = std.posix.getenv;
pub fn enabled() bool {
    return env("QUALENDAR_SMTP_URL") != null;
}
pub fn registration() bool {
    return enabled() and eq(env("QUALENDAR_SIGNUP") orelse "", "1");
}
pub fn valid(s: Bytes) bool {
    if (s.len > 254) return false;
    const at = std.mem.indexOfScalar(u8, s, '@') orelse return false;
    if (at == 0 or at > 64 or s.len <= at + 3 or s[0] == '.' or s[at - 1] == '.' or s[at + 1] == '.' or s[s.len - 1] == '.' or std.mem.indexOf(u8, s, "..") != null) return false;
    for (s[0..at]) |ch| if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "_.+-", ch) == null) return false;
    for (s[at + 1 ..]) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '.' and ch != '-') return false;
    return std.mem.indexOfScalar(u8, s[at + 1 ..], '.') != null;
}
// Never redirect another account's mail, especially verification and reset links.
fn allowed(to: Bytes) bool {
    const only = env("QUALENDAR_SMTP_ONLY_TO") orelse return true;
    return eq(to, only);
}
pub fn init() !void {
    if (!enabled()) return;
    const origin = env("QUALENDAR_URL") orelse return error.MissingPublicUrl;
    if (!std.mem.startsWith(u8, origin, "https://") and !std.mem.startsWith(u8, origin, "http://127.0.0.1:")) return error.InsecurePublicUrl;
    if (!valid(env("QUALENDAR_FROM") orelse "")) return error.InvalidFromAddress;
    if (env("QUALENDAR_SMTP_ONLY_TO")) |only| {
        if (!valid(only)) return error.InvalidMailRecipient;
    }
    if (curl.curl_global_init(curl.CURL_GLOBAL_DEFAULT) != curl.CURLE_OK) return error.Transport;
}
const Upload = struct {
    bytes: Bytes,
    fn read(ptr: [*c]u8, size: usize, count: usize, ctx: ?*anyopaque) callconv(.c) usize {
        const self: *Upload = @ptrCast(@alignCast(ctx.?));
        const n = @min(size * count, self.bytes.len);
        @memcpy(ptr[0..n], self.bytes[0..n]);
        self.bytes = self.bytes[n..];
        return n;
    }
};
fn check(code: curl.CURLcode) !void {
    if (code != curl.CURLE_OK) return error.Transport;
}
pub const Message = struct {
    to: Bytes,
    subject: Bytes,
    mime: Bytes,
    pub fn send(self: Message, a: Allocator) !void {
        if (!allowed(self.to)) return;
        if (!valid(self.to)) return error.Invalid;
        const url = env("QUALENDAR_SMTP_URL") orelse return error.MissingTransport;
        const from = env("QUALENDAR_FROM").?;
        const handle = curl.curl_easy_init() orelse return error.Transport;
        defer curl.curl_easy_cleanup(handle);
        const recipients = curl.curl_slist_append(null, try a.dupeZ(u8, self.to)) orelse return error.Transport;
        defer curl.curl_slist_free_all(recipients);
        var upload = Upload{ .bytes = try std.fmt.allocPrint(a, "From: Qualendar <{s}>\r\nTo: {s}\r\nSubject: {s}\r\nMIME-Version: 1.0\r\n{s}\r\n", .{ from, self.to, self.subject, self.mime }) };
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_PROTOCOLS_STR, "smtp,smtps"));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_URL, url.ptr));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_PROXY, ""));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_TIMEOUT, @as(c_long, 8)));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_NOSIGNAL, @as(c_long, 1)));
        if (!std.mem.startsWith(u8, url, "smtp://127.0.0.1:"))
            try check(curl.curl_easy_setopt(handle, curl.CURLOPT_USE_SSL, @as(c_long, curl.CURLUSESSL_ALL)));
        if (env("QUALENDAR_SMTP_USER")) |user| try check(curl.curl_easy_setopt(handle, curl.CURLOPT_USERNAME, user.ptr));
        if (env("QUALENDAR_SMTP_PASSWORD")) |pass| try check(curl.curl_easy_setopt(handle, curl.CURLOPT_PASSWORD, pass.ptr));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_MAIL_FROM, from.ptr));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_MAIL_RCPT, recipients));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_READFUNCTION, &Upload.read));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_READDATA, &upload));
        try check(curl.curl_easy_setopt(handle, curl.CURLOPT_UPLOAD, @as(c_long, 1)));
        try check(curl.curl_easy_perform(handle));
    }
};
pub fn issue(a: Allocator, db: Store, user: Bytes, purpose: Bytes) !?Message {
    if (!enabled()) return null;
    const verify = eq(purpose, "verify");
    const email = try db.value(a, "SELECT email FROM users WHERE login=? AND verified=?+0 AND password<>''", &.{ user, if (verify) "0" else "1" }) orelse return null;
    if (!allowed(email)) return null;
    const token = try auth.secret(a);
    try db.execute("INSERT OR REPLACE INTO email_tokens VALUES(?,?,?,unixepoch()+?)", &.{ user, purpose, try auth.digest(a, token), if (verify) "86400" else "3600" });
    const setup = verify and try db.value(a, "SELECT 1 FROM users WHERE login=? AND pending=1", &.{user}) != null;
    const origin = std.mem.trimEnd(u8, env("QUALENDAR_URL").?, "/");
    const link = try std.fmt.allocPrint(a, "{s}/#{s}={s}{s}", .{ origin, purpose, token, if (setup) @as(Bytes, "&setup=1") else "" });
    const action: template.Action = if (setup) .signup else if (verify) .verify else .reset;
    return .{
        .to = email,
        .subject = if (verify) "Verify your Qualendar email" else "Reset your Qualendar password",
        .mime = try template.account(a, action, link),
    };
}
pub fn notify(a: Allocator, db: Store, actor: Bytes, ics: Bytes) !void {
    if (!enabled()) return;
    const rows = try db.query("SELECT u.email,c.title FROM members m JOIN users u USING(login) JOIN calendars c ON m.calendar=c.id WHERE m.calendar=? AND m.login<>? AND m.notify=1 AND m.blocked=0 AND u.verified=1 AND u.email IS NOT NULL", &.{ db.calendar, actor });
    var recipients: std.ArrayList(Bytes) = .empty;
    var title: Bytes = "";
    {
        defer rows.close();
        while (try rows.next()) {
            if (!allowed(rows.text(0).?)) continue;
            if (recipients.items.len == 0) title = try a.dupe(u8, rows.text(1).?);
            try recipients.append(a, try a.dupe(u8, rows.text(0).?));
        }
    }
    if (recipients.items.len == 0) return;
    if (try db.value(a, "INSERT INTO mail_limits VALUES(?,unixepoch(),1) ON CONFLICT(calendar) DO UPDATE SET started=CASE WHEN started<=unixepoch()-3600 THEN unixepoch() ELSE started END,sent=CASE WHEN started<=unixepoch()-3600 THEN 1 ELSE sent+1 END WHERE started<=unixepoch()-3600 OR sent<10 RETURNING sent", &.{db.calendar}) == null) return;
    const name = try db.value(a, "SELECT nullif(trim(display),'') FROM users WHERE login=?", &.{actor}) orelse actor;
    const body = try template.eventNotice(a, name, title, try @import("ical.zig").eventInfo(a, ics));
    for (recipients.items) |to| {
        const message = Message{ .to = to, .subject = "New event on Qualendar", .mime = body };
        var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer scratch.deinit();
        message.send(scratch.allocator()) catch std.log.warn("Event notification failed", .{});
    }
}
