const std = @import("std");
const sodium = @cImport(@cInclude("sodium.h"));
const Store = @import("store.zig");
const Bytes = []const u8;
const Allocator = std.mem.Allocator;
const eq = @import("dav").eq;

pub fn secret(a: Allocator) !Bytes {
    var bytes: [24]u8 = undefined;
    std.crypto.random.bytes(&bytes);
    return try a.dupe(u8, &std.fmt.bytesToHex(bytes, .lower));
}
pub fn digest(a: Allocator, input: Bytes) !Bytes {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(input, &hash, .{});
    return try a.dupe(u8, &std.fmt.bytesToHex(hash, .lower));
}
pub fn passwordHash(a: Allocator, password: Bytes) !Bytes {
    if (password.len < 12 or password.len > 256) return error.Invalid;
    return argonHash(a, password);
}
// Rehashing an already verified credential is independent of new password policy.
fn argonHash(a: Allocator, password: Bytes) !Bytes {
    var out: [sodium.crypto_pwhash_STRBYTES]u8 = undefined;
    if (sodium.crypto_pwhash_str_alg(&out, password.ptr, password.len, 3, 19 * 1024 * 1024, sodium.crypto_pwhash_ALG_ARGON2ID13) != 0) return error.Hash;
    return try a.dupe(u8, std.mem.sliceTo(&out, 0));
}
pub fn verify(a: Allocator, db: Store, login: Bytes, password: Bytes) !void {
    const hash = try db.value(a, "SELECT password FROM users WHERE login=? AND (password LIKE '$argon2id$%' OR (verified=1 AND password LIKE '$2y$%'))", &.{login}) orelse return error.Unauthorized;
    if (std.mem.startsWith(u8, hash, "$2y$")) {
        // The 2y bcrypt variant uses the same encoding as 2b.
        if (hash.len != 60 or std.mem.indexOfScalar(u8, password, 0) != null) return error.Unauthorized;
        var encoded = hash[0..60].*;
        encoded[2] = 'b';
        std.crypto.pwhash.bcrypt.strVerify(&encoded, password, .{ .silently_truncate_password = true }) catch return error.Unauthorized;
        // Never bind a truncated password's unverified suffix to the account.
        if (password.len > 0 and password.len < 72)
            try db.execute("UPDATE users SET password=? WHERE login=? AND password=?", &.{ try argonHash(a, password), login, hash });
        return;
    }
    if (sodium.crypto_pwhash_str_verify(try a.dupeZ(u8, hash), password.ptr, password.len) != 0) return error.Unauthorized;
}
pub fn needsSetup(a: Allocator, db: Store) !bool {
    return try db.value(a, "SELECT 1 FROM sqlite_master WHERE type='table' AND name='first_run'", &.{}) != null;
}
pub fn checkSetup(a: Allocator, db: Store, key: Bytes) !void {
    const hash = try db.value(a, "SELECT hash FROM first_run WHERE NOT EXISTS(SELECT 1 FROM users)", &.{}) orelse return error.Forbidden;
    if (sodium.crypto_pwhash_str_verify(try a.dupeZ(u8, hash), key.ptr, key.len) != 0) return error.Unauthorized;
}
pub fn initialize(db: Store) !void {
    if (sodium.sodium_init() < 0) return error.Hash;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const version = (try db.value(a, "PRAGMA user_version", &.{})).?;
    if (eq(version, "5")) return;
    try db.exec("BEGIN IMMEDIATE");
    errdefer db.exec("ROLLBACK") catch {};
    if (!eq(version, "4")) {
        if (eq(version, "0")) {
            try db.exec(@embedFile("schema.sql"));
            if (std.posix.getenv("QUALENDAR_SETUP_KEY")) |key| {
                if (key.len < 24 or std.posix.getenv("QUALENDAR_PASSWORD") != null) return error.InvalidSetupKey;
                if (try db.value(a, "SELECT name FROM sqlite_master WHERE type='table' AND name='objects'", &.{}) != null) return error.InitialOwnerPasswordRequired;
                try db.exec("CREATE TABLE first_run (hash TEXT NOT NULL)");
                try db.execute("INSERT INTO first_run VALUES(?)", &.{try passwordHash(a, key)});
            } else {
                const password = std.posix.getenv("QUALENDAR_PASSWORD") orelse return error.InitialOwnerPasswordRequired;
                if (password.len < 16) return error.ShortPassword;
                const hash = try passwordHash(a, password);

                try db.execute("INSERT INTO users VALUES ('owner',?)", &.{hash});
                try db.exec("INSERT INTO members(calendar,login,role) VALUES('home','owner','owner')");
                // Retain prototype DAV credentials until the owner revokes this device.
                try db.execute("INSERT INTO devices VALUES ('initial',?,'Initial connection','owner')", &.{try digest(a, password)});
                if (try db.value(a, "SELECT name FROM sqlite_master WHERE type='table' AND name='objects'", &.{}) != null)
                    try db.exec("INSERT INTO events SELECT 'home',name,revision,data,uid FROM objects; DROP TABLE objects;");
            }
        } else if (!eq(version, "1") and !eq(version, "2") and !eq(version, "3")) return error.UnknownDatabaseVersion;
        if (!eq(version, "3")) {
            if (!eq(version, "2")) try db.exec(@embedFile("households.sql"));
            try db.exec(@embedFile("accounts.sql"));
        }
        try db.exec(@embedFile("pairing.sql"));
    }
    try db.exec(@embedFile("legacy.sql"));
    try db.exec("COMMIT");
}
pub const Device = struct { login: Bytes, hash: Bytes };
// Configured once before workers start. Account names outlive the migration key.
pub var qualified_names = false;
pub fn davUsername(a: Allocator, login: Bytes) !Bytes {
    if (!qualified_names) return login;
    return std.fmt.allocPrint(a, "{s}@qualendar.app", .{login});
}

pub fn principal(a: Allocator, db: Store, header: Bytes) !?Device {
    if (header.len > 600 or header.len < 7 or !std.ascii.eqlIgnoreCase(header[0..6], "Basic ")) return null;
    const decoder = std.base64.standard.Decoder;
    const decoded = try a.alloc(u8, decoder.calcSizeForSlice(header[6..]) catch return null);
    decoder.decode(decoded, header[6..]) catch return null;
    const colon = std.mem.indexOfScalar(u8, decoded, ':') orelse return null;
    const password = decoded[colon + 1 ..];
    const username = decoded[0..colon];
    const at = std.mem.indexOfScalar(u8, username, '@');
    const login = if (at) |i| blk: {
        if (!qualified_names or !std.ascii.eqlIgnoreCase(username[i..], "@qualendar.app")) return null;
        break :blk try std.ascii.allocLowerString(a, username[0..i]);
    } else username;
    const current = try digest(a, password);
    const lookupCurrent = "SELECT hash FROM devices WHERE login=? AND hash=?";
    const hash = try db.value(a, lookupCurrent, &.{ login, current }) orelse blk: {
        if (at == null) return null;
        const key = std.posix.getenv("QUALENDAR_LEGACY_APP_SECRET") orelse return null;
        if (key.len == 0) return null;
        const Hmac = std.crypto.auth.hmac.sha2.HmacSha256;
        var mac: [Hmac.mac_length]u8 = undefined;
        Hmac.create(&mac, password, key);
        const old = try std.fmt.allocPrint(a, "php:{s}", .{std.fmt.bytesToHex(mac, .lower)});
        // A concurrent first request may already have upgraded this device.
        const lookup = "SELECT hash FROM devices WHERE login=? AND hash IN (?,?)";
        const matched = try db.value(a, lookup, &.{ login, current, old }) orelse return null;
        if (eq(matched, old)) {
            // Never recreate a revoked device or overwrite a rotated password.
            // If the digest is already in use, retain the original grant.
            try db.execute("UPDATE OR IGNORE devices SET hash=?,last_used=unixepoch() WHERE login=? AND hash=?", &.{ current, login, old });
            break :blk try db.value(a, lookup, &.{ login, current, old }) orelse return null;
        }
        break :blk matched;
    };
    if (try db.value(a, "SELECT 1 FROM devices WHERE hash=? AND (last_used IS NULL OR last_used<unixepoch()-86400)", &.{hash}) != null)
        db.execute("UPDATE devices SET last_used=unixepoch() WHERE hash=? AND (last_used IS NULL OR last_used<unixepoch()-86400)", &.{hash}) catch {};
    return .{ .login = login, .hash = hash };
}

// Limit failed attempts per socket peer. Do not trust forwarded addresses.
const Counter = struct { ip: u32 = 0, start: i64 = 0, count: u32 = 0 };
var failures = [_]Counter{.{}} ** 256;
var lock: std.Thread.Mutex = .{};
fn check(ip: u32, increment: bool) bool {
    lock.lock();
    defer lock.unlock();
    const b = &failures[std.hash.Wyhash.hash(0, std.mem.asBytes(&ip)) % failures.len];
    const now = std.time.timestamp();
    if (b.ip != ip or b.start + 60 <= now) b.* = .{ .ip = ip, .start = now };
    if (b.count >= 40) return false;
    if (increment) b.count += 1;
    return true;
}
pub fn allowFailure(ip: u32) bool {
    return check(ip, true);
}
pub fn allowLogin(ip: u32) bool {
    return check(ip, false);
}
var mail_attempts = [_]Counter{.{}} ** 256;
pub fn allowMail(ip: u32) bool {
    lock.lock();
    defer lock.unlock();
    const b = &mail_attempts[std.hash.Wyhash.hash(0, std.mem.asBytes(&ip)) % mail_attempts.len];
    const now = std.time.timestamp();
    if (b.ip != ip or b.start + 60 <= now) b.* = .{ .ip = ip, .start = now };
    if (b.count >= 10) return false;
    b.count += 1;
    return true;
}
