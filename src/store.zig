//! Scoped calendar storage. Each URI keeps only its latest revision, including deletions.
const std = @import("std");
const sql = @cImport(@cInclude("sqlite3.h"));
const Bytes = []const u8;
const Store = @This();
db: *sql.sqlite3,
calendar: Bytes = "",

pub fn open(path: [:0]const u8) !Store {
    var db: ?*sql.sqlite3 = null;
    errdefer _ = sql.sqlite3_close(db);
    if (sql.sqlite3_open(path, &db) != sql.SQLITE_OK) return error.Open;
    const self = Store{ .db = db.? };
    try self.exec(
        \\PRAGMA journal_mode=WAL;
        \\PRAGMA synchronous=FULL;
        \\PRAGMA cache_size=-1024;
        \\PRAGMA foreign_keys=ON;
        \\PRAGMA busy_timeout=5000;
    );
    return self;
}
pub fn close(self: Store) void {
    _ = sql.sqlite3_close(self.db);
}
pub fn exec(self: Store, s: [:0]const u8) !void {
    if (sql.sqlite3_exec(self.db, s, null, null, null) != sql.SQLITE_OK) return error.Database;
}
pub const Rows = struct {
    stmt: *sql.sqlite3_stmt,
    pub fn close(self: Rows) void {
        _ = sql.sqlite3_finalize(self.stmt);
    }
    pub fn next(self: Rows) !bool {
        return switch (sql.sqlite3_step(self.stmt)) {
            sql.SQLITE_ROW => true,
            sql.SQLITE_DONE => false,
            sql.SQLITE_CONSTRAINT => error.Conflict,
            else => error.Database,
        };
    }
    pub fn text(self: Rows, col: c_int) ?Bytes {
        const p = sql.sqlite3_column_text(self.stmt, col) orelse return null;
        return p[0..@intCast(sql.sqlite3_column_bytes(self.stmt, col))];
    }
    pub fn etag(self: Rows, buf: *[32]u8) Bytes {
        return self.text(4) orelse @import("dav").etag(buf, self.revision());
    }
    pub fn revision(self: Rows) i64 {
        return sql.sqlite3_column_int64(self.stmt, 0);
    }
    // SQLITE_STATIC: the caller keeps the binding alive until close.
    pub fn bind(self: Rows, pos: c_int, s: Bytes) !void {
        if (sql.sqlite3_bind_text(self.stmt, pos, s.ptr, @intCast(s.len), null) != sql.SQLITE_OK) return error.Database;
    }
};
pub fn prepare(self: Store, s: [:0]const u8) !Rows {
    var stmt: ?*sql.sqlite3_stmt = null;
    if (sql.sqlite3_prepare_v2(self.db, s, -1, &stmt, null) != sql.SQLITE_OK) return error.Database;
    return .{ .stmt = stmt.? };
}
pub fn query(self: Store, statement: [:0]const u8, args: []const Bytes) !Rows {
    const rows = try self.prepare(statement);
    errdefer rows.close();
    for (args, 1..) |arg, index| try rows.bind(@intCast(index), arg);
    return rows;
}
pub fn execute(self: Store, statement: [:0]const u8, args: []const Bytes) !void {
    const rows = try self.query(statement, args);
    defer rows.close();
    _ = try rows.next();
}
pub fn value(self: Store, a: std.mem.Allocator, statement: [:0]const u8, args: []const Bytes) !?Bytes {
    const rows = try self.query(statement, args);
    defer rows.close();
    if (!try rows.next()) return null;
    return try a.dupe(u8, rows.text(0) orelse return null);
}
pub fn scoped(self: Store, id: Bytes) Store {
    return .{ .db = self.db, .calendar = id };
}
pub fn revision(self: Store) !i64 {
    const rows = try self.query("SELECT max(coalesce(max(revision),0),coalesce((SELECT token FROM legacy_sync WHERE calendar=?1),0)) FROM events WHERE calendar=?1", &.{self.calendar});
    defer rows.close();
    if (!try rows.next()) return error.Database;
    return rows.revision();
}
pub fn changes(self: Store, since: i64) !Rows {
    const rows = try self.query("SELECT revision,name,data,NULL,legacy_etag FROM events WHERE calendar=? AND revision>?2 AND (data IS NOT NULL OR ?2>=0) ORDER BY revision", &.{self.calendar});
    errdefer rows.close();
    if (sql.sqlite3_bind_int64(rows.stmt, 2, since) != sql.SQLITE_OK) return error.Database;
    return rows;
}
pub fn get(self: Store, name: Bytes) !Rows {
    const rows = try self.prepare("SELECT revision,name,data,uid,legacy_etag FROM events WHERE name=? AND calendar=? AND data IS NOT NULL");
    errdefer rows.close();
    try rows.bind(1, name);
    try rows.bind(2, self.calendar);
    return rows;
}
pub var quota: u63 = 50 * 1024 * 1024;
pub const Change = struct { revision: i64, created: bool };
pub fn write(self: Store, device_hash: Bytes, name: Bytes, body: ?Bytes, uid: ?Bytes, conditions: anytype) !Change {
    try self.exec("BEGIN IMMEDIATE");
    errdefer self.exec("ROLLBACK") catch {};
    // Reauthorize after the upload, inside the writer transaction.
    {
        const access = try self.query("SELECT 1 FROM members JOIN devices USING(login) WHERE calendar=? AND hash=? AND blocked=0 AND role IN ('owner','editor')", &.{ self.calendar, device_hash });
        defer access.close();
        if (!try access.next()) return error.Forbidden;
    }
    const existed = blk: {
        const old = try self.get(name);
        defer old.close();
        const found = try old.next();
        var tag: [32]u8 = undefined;
        if (!conditions.acceptsTag(if (found) old.etag(&tag) else null)) return error.Precondition;
        if (found and uid != null and !std.mem.eql(u8, uid.?, old.text(3).?)) return error.Conflict;
        if (!found and body == null) return error.Missing;
        if (body) |data| {
            const prior = if (found) old.text(2).?.len else 0;
            if (data.len > prior) {
                const usage = try self.query("SELECT coalesce(sum(bytes),0) FROM usage_bytes JOIN members USING(calendar) JOIN devices USING(login) WHERE hash=? AND blocked=0", &.{device_hash});
                defer usage.close();
                if (!try usage.next()) return error.Database;
                if (usage.revision() > @as(i64, quota) - @as(i64, @intCast(data.len - prior))) return error.Quota;
            }
        }
        break :blk found;
    };
    const rev = try self.revision() + 1;
    const rows = try self.prepare(
        \\INSERT INTO events(name,revision,data,uid,calendar) VALUES(?,?,?,?,?)
        \\ON CONFLICT(calendar,name) DO UPDATE SET revision=excluded.revision,data=excluded.data,uid=excluded.uid,legacy_etag=NULL
    );
    defer rows.close();
    try rows.bind(1, name);
    if (sql.sqlite3_bind_int64(rows.stmt, 2, rev) != sql.SQLITE_OK) return error.Database;
    try rows.bind(5, self.calendar);
    if (body) |data| try rows.bind(3, data);
    if (uid) |id| try rows.bind(4, id);
    _ = try rows.next();
    try self.exec("COMMIT");
    return .{ .revision = rev, .created = !existed };
}
