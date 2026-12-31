const std = @import("std");
const Store = @import("store.zig");
const auth = @import("auth.zig");
const eq = @import("dav").eq;

pub fn execute(db: Store, command: []const u8, args: *std.process.ArgIterator) !void {
    const target = args.next() orelse return error.MissingArgument;
    if (args.next() != null) return error.UnexpectedArgument;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    if (eq(command, "make-admin")) {
        try db.execute("UPDATE users SET admin=1 WHERE login=? AND password<>'' AND pending=0", &.{target});
        if (try db.value(a, "SELECT 1 FROM users WHERE login=? AND admin=1", &.{target}) == null) return error.UnknownAccount;
    } else if (eq(command, "backup")) {
        const file = try std.fs.cwd().createFile(target, .{ .exclusive = true, .mode = 0o600 });
        file.close();
        errdefer std.fs.cwd().deleteFile(target) catch {};
        try db.execute("VACUUM INTO ?", &.{target});
    } else if (eq(command, "reset-password")) {
        const password = std.posix.getenv("QUALENDAR_NEW_PASSWORD") orelse return error.MissingNewPassword;
        const hash = try auth.passwordHash(a, password);
        try db.exec("BEGIN IMMEDIATE");
        errdefer db.exec("ROLLBACK") catch {};
        if (try db.value(a, "SELECT login FROM users WHERE login=? AND password<>'' AND pending=0", &.{target}) == null) return error.UnknownAccount;
        try db.execute("UPDATE users SET password=?,must_change=0 WHERE login=?", &.{ hash, target });
        try db.execute("DELETE FROM email_tokens WHERE login=?", &.{target});
        try db.execute("DELETE FROM sessions WHERE login=?", &.{target});
        try db.execute("DELETE FROM devices WHERE login=?", &.{target});
        try db.execute("UPDATE members SET feed=NULL WHERE login=?", &.{target});
        try db.exec("COMMIT");
    } else return error.UnknownCommand;
}
