const std = @import("std");
const selection = @import("selection.zig");
const ical = @import("ical.zig");
const dav = @import("dav");
const Store = @import("store.zig");
const Bytes = []const u8;
const Writer = std.Io.Writer;
const Request = std.http.Server.Request;
const eq = dav.eq;
const d = dav.d;
const c = dav.c;
const root = "/caldav/";
const View = @This();
const Allocator = std.mem.Allocator;
a: Allocator,
login: Bytes,
display: Bytes,
principal: Bytes,
home: Bytes,
calendar: Bytes = "",
id: Bytes = "",
title: Bytes = "",
color: Bytes = "",
writable: bool = false,
owner: bool = false,
prefix: Bytes = "",

pub fn init(a: Allocator, db: Store, login: Bytes) !View {
    const user = try db.query("SELECT dav_uuid,display FROM users WHERE login=?", &.{login});
    defer user.close();
    if (!try user.next()) return error.UnknownAccount;
    const principal_id = user.text(0) orelse login;
    const display = std.mem.trim(u8, user.text(1) orelse "", " ");
    return .{
        .a = a,
        .login = login,
        .display = if (display.len == 0) login else try a.dupe(u8, display),
        .principal = try std.fmt.allocPrint(a, root ++ "principals/{s}/", .{principal_id}),
        .home = try std.fmt.allocPrint(a, root ++ "calendars/{s}/", .{principal_id}),
    };
}
const membership = "SELECT c.id,c.title,c.color,m.role FROM members m JOIN calendars c ON c.id=m.calendar WHERE m.login=? AND m.blocked=0";
fn selected(self: View, row: Store.Rows) !View {
    var copy = self;
    copy.id = try self.a.dupe(u8, row.text(0).?);
    copy.title = try self.a.dupe(u8, row.text(1).?);
    copy.color = try self.a.dupe(u8, row.text(2).?);
    copy.owner = eq(row.text(3).?, "owner");
    copy.writable = !eq(row.text(3).?, "reader");
    copy.calendar = try std.fmt.allocPrint(self.a, "{s}{s}/", .{ self.home, copy.id });
    copy.prefix = if (eq(copy.id, "home")) "urn:qualendar:sync:" else try std.fmt.allocPrint(self.a, "urn:qualendar:sync:{s}:", .{copy.id});
    return copy;
}
pub fn resolve(self: *View, db: Store, path: Bytes) !?Bytes {
    if (eq(path, "/")) return root;
    for ([_]Bytes{ root, self.principal, self.home }) |url| if (eq(path, url) or eq(path, url[0 .. url.len - 1])) return url;
    if (!std.mem.startsWith(u8, path, self.home)) return null;
    const tail = path[self.home.len..];
    const id = tail[0 .. std.mem.indexOfScalar(u8, tail, '/') orelse tail.len];
    const rows = try db.query(membership ++ " AND c.id=?", &.{ self.login, id });
    defer rows.close();
    if (!try rows.next()) return null;
    self.* = try self.selected(rows);
    return if (tail.len == id.len) self.calendar else path;
}
pub fn objectName(self: View, path: Bytes) !?Bytes {
    if (self.calendar.len == 0) return null;
    if (!std.mem.startsWith(u8, path, self.calendar)) return null;
    // A client may escape a filename (e.g. @ as %40) on the next request.
    // Decode once after checking collection scope, then reject separators as usual.
    const raw = path[self.calendar.len..];
    if (raw.len > 3 * 255) return null;
    const name = if (std.mem.indexOfScalar(u8, raw, '%') != null)
        std.Uri.percentDecodeInPlace(try self.a.dupe(u8, raw))
    else
        raw;
    if (name.len <= 4 or name.len > 255 or !std.mem.endsWith(u8, name, ".ics")) return null;
    for (name) |ch| if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "-._~@", ch) == null) return null;
    return name;
}
fn reject(req: *Request, status: std.http.Status) !void {
    return req.respond("", .{ .status = status, .keep_alive = false });
}
pub fn run(self: View, req: *Request, db: Store, path: Bytes, find: bool, depth: usize, xml: ?*dav.Element) !void {
    // A report must describe the exact snapshot associated with its sync token.
    try db.exec("BEGIN");
    defer db.exec("ROLLBACK") catch {};
    const rev = try db.revision();
    var since: i64 = -1;
    var sync = false;
    var multi = false;
    var range: ?ical.Range = null;
    var zone: ical.ReportZone = .{};
    defer zone.deinit();
    var limit: usize = std.math.maxInt(usize);
    var cursor = rev;
    const requestedObject = try self.objectName(path);
    var single: ?Store.Rows = null;
    defer if (single) |row| row.close();
    if (find) {
        if (xml) |x| if (!eq(x.name, d ++ "propfind")) return reject(req, .bad_request);
        if (requestedObject) |name| {
            single = try db.get(name);
            if (!try single.?.next()) return reject(req, .not_found);
        } else if (!eq(path, root) and !eq(path, self.principal) and !eq(path, self.home) and !eq(path, self.calendar)) return reject(req, .not_found);
    } else {
        if (!eq(path, self.calendar)) return reject(req, .not_found);
        const x = xml orelse return reject(req, .bad_request);
        if (eq(x.name, d ++ "sync-collection")) {
            sync = true;
            const token = (x.child(d ++ "sync-token") orelse return reject(req, .bad_request)).value();
            if (token.len > 0) {
                const sabre = "http://sabre.io/ns/sync/";
                if (std.mem.startsWith(u8, token, sabre)) {
                    const last = try db.value(self.a, "SELECT token FROM legacy_sync WHERE calendar=?", &.{self.id}) orelse return invalidToken(req);
                    since = std.fmt.parseInt(i64, token[sabre.len..], 10) catch return invalidToken(req);
                    if (since < 1 or since > try std.fmt.parseInt(i64, last, 10)) return invalidToken(req);
                } else {
                    if (!std.mem.startsWith(u8, token, self.prefix)) return invalidToken(req);
                    since = std.fmt.parseInt(i64, token[self.prefix.len..], 10) catch return invalidToken(req);
                    if (since < 0 or since > rev) return invalidToken(req);
                }
            }
            if (x.child(d ++ "limit")) |l| {
                const count = l.child(d ++ "nresults") orelse return reject(req, .bad_request);
                limit = std.fmt.parseInt(usize, count.value(), 10) catch return reject(req, .bad_request);
                if (limit == 0) return reject(req, .bad_request);
            }
            if (x.child(d ++ "sync-level")) |level| if (!eq(level.value(), "1")) return reject(req, .forbidden);
        } else if (eq(x.name, c ++ "calendar-multiget")) {
            multi = true;
            var node = x.first;
            while (node) |n| : (node = n.next) if (eq(n.name, d ++ "href") and try self.objectName(n.value()) == null) return reject(req, .bad_request);
        } else if (eq(x.name, c ++ "calendar-query")) {
            if (x.child(c ++ "timezone")) |tz| {
                if (tz.first != null) return reject(req, .bad_request);
                zone = ical.ReportZone.parse(tz.value()) catch return reject(req, .bad_request);
            }
            if (x.child(c ++ "filter")) |filter| {
                const outer = filter.first orelse return reject(req, .bad_request);
                if (!component(outer, "VCALENDAR")) return reject(req, .not_implemented);
                if (outer.first) |inner| {
                    if (!component(inner, "VEVENT")) return reject(req, .not_implemented);
                    if (inner.first) |n| {
                        var filters: ?*dav.Element = n;
                        if (eq(n.name, c ++ "time-range")) {
                            range = ical.Range.init(n.start, n.end) catch return reject(req, .bad_request);
                            filters = n.next;
                        } else range = .{ .start = std.math.minInt(i64), .end = std.math.maxInt(i64) };
                        range.?.zone = zone.zone;
                        range.?.filters = filters;
                        var count: usize = 0;
                        while (filters) |f| : (filters = f.next) {
                            count += 1;
                            if (count > 32) return tooMany(req);
                            ical.validateFilter(f, false) catch |err| switch (err) {
                                error.Collation => return queryError(req, "supported-collation"),
                                error.Unsupported => return queryError(req, "supported-filter"),
                                else => return queryError(req, "valid-filter"),
                            };
                        }
                    }
                }
            }
        } else return reject(req, .not_implemented);
    }
    const props = if (xml) |x| x.child(d ++ "prop") else null;
    const data = if (props) |p| p.child(c ++ "calendar-data") else null;
    var output = Output{};
    defer output.cache.deinit();
    if (data) |n| {
        var part = n.first;
        if (part) |node| if (eq(node.name, c ++ "comp")) {
            if (!selection.valid(node) or !std.ascii.eqlIgnoreCase(node.component.?, "VCALENDAR")) return reject(req, .bad_request);
            output.fields = node;
            part = node.next;
        };
        // RFC 4791 §9.6: comp?, (expand | limit-recurrence-set)?, limit-freebusy-set?
        var freebusy = false;
        while (part) |node| : (part = node.next) {
            if (find or sync) return reject(req, .not_implemented);
            if (freebusy or node.first != null or node.value().len != 0 or node.start == null or node.end == null) return reject(req, .bad_request);
            const bounds = ical.Range.init(node.start, node.end) catch return reject(req, .bad_request);
            if (eq(node.name, c ++ "limit-freebusy-set")) {
                // VEVENT resources have no VFREEBUSY properties to trim.
                freebusy = true;
                continue;
            }
            if (output.window != null) return reject(req, .bad_request);
            output.limit = eq(node.name, c ++ "limit-recurrence-set");
            if (!output.limit and !eq(node.name, c ++ "expand")) return reject(req, .not_implemented);
            output.window = bounds;
            output.window.?.zone = zone.zone;
        }
    }
    if (multi and output.window != null) {
        var href = xml.?.first;
        while (href) |n| : (href = n.next) {
            if (!eq(n.name, d ++ "href")) continue;
            const row = try db.get((try self.objectName(n.value())).?);
            defer row.close();
            if (try row.next()) if (!try output.prepare(self.a, row)) return tooMany(req);
        }
    }
    // Validate filters and expansion limits before sending 207. Retain the
    // matching revisions and bounded expansion data from this read snapshot.
    var matches: std.ArrayList(i64) = .empty;
    defer matches.deinit(std.heap.c_allocator);
    if (range != null or (!multi and output.window != null)) {
        const rows = try db.changes(-1);
        defer rows.close();
        while (try rows.next()) {
            const hit = if (range) |r| r.matches(rows.text(2).?) catch |err| switch (err) {
                error.RecurrenceLimit => return tooMany(req),
                else => return err,
            } else true;
            if (hit) {
                if (!try output.prepare(self.a, rows)) return tooMany(req);
                if (matches.items.len == 100000) return tooMany(req);
                try matches.append(std.heap.c_allocator, rows.revision());
            }
        }
    }
    var buf: [8192]u8 = undefined;
    var body = try req.respondStreaming(&buf, .{ .respond_options = .{ .status = .multi_status, .keep_alive = false, .extra_headers = &.{.{ .name = "Content-Type", .value = "application/xml; charset=utf-8" }} } });
    const w = &body.writer;
    try w.writeAll("<d:multistatus xmlns:d='DAV:' xmlns:c='urn:ietf:params:xml:ns:caldav' xmlns:cs='http://calendarserver.org/ns/' xmlns:a='http://apple.com/ns/ical/'>");
    if (find) {
        if (single) |row| try self.object(w, row, props, &output) else try self.collection(w, path, rev, props);
        if (depth == 1 and eq(path, self.home)) {
            const rows = try db.query(membership ++ " ORDER BY c.rowid", &.{self.login});
            defer rows.close();
            while (try rows.next()) {
                const item = try self.selected(rows);
                try item.collection(w, item.calendar, try db.scoped(item.id).revision(), props);
            }
        }
    }
    if (multi) {
        var node = xml.?.first;
        while (node) |n| : (node = n.next) {
            if (!eq(n.name, d ++ "href")) continue;
            const name = (try self.objectName(n.value())).?;
            const row = try db.get(name);
            defer row.close();
            if (try row.next()) try self.object(w, row, props, &output) else try self.missing(w, name);
        }
    } else if (!find or (eq(path, self.calendar) and depth == 1)) {
        const rows = try db.changes(since);
        defer rows.close();
        var previous: i64 = 0;
        var index: usize = 0;
        while (try rows.next()) {
            if (range != null) {
                if (index == matches.items.len) break;
                if (rows.revision() != matches.items[index]) continue;
                index += 1;
            }
            if (limit == 0) {
                cursor = previous;
                try w.print("<d:response><d:href>{s}</d:href><d:status>HTTP/1.1 507 Insufficient Storage</d:status></d:response>", .{self.calendar});
                break;
            }
            limit -= 1;
            previous = rows.revision();
            try self.object(w, rows, props, &output);
        }
    }
    if (sync) try self.tokenElement(w, cursor);
    try w.writeAll("</d:multistatus>");
    try body.end();
}
fn component(n: *dav.Element, name: Bytes) bool {
    return eq(n.name, c ++ "comp-filter") and eq(n.component orelse "", name) and n.next == null;
}
fn queryError(req: *Request, comptime condition: Bytes) !void {
    return req.respond("<d:error xmlns:d='DAV:' xmlns:c='urn:ietf:params:xml:ns:caldav'><c:" ++ condition ++ "/></d:error>", .{ .status = .forbidden, .keep_alive = false, .extra_headers = &.{.{ .name = "Content-Type", .value = "application/xml" }} });
}
fn tooMany(req: *Request) !void {
    return req.respond("<d:error xmlns:d='DAV:'><d:number-of-matches-within-limits/></d:error>", .{ .status = .forbidden, .keep_alive = false, .extra_headers = &.{.{ .name = "Content-Type", .value = "application/xml" }} });
}
fn invalidToken(req: *Request) !void {
    return req.respond("<d:error xmlns:d='DAV:'><d:valid-sync-token/></d:error>", .{ .status = .forbidden, .keep_alive = false, .extra_headers = &.{.{ .name = "Content-Type", .value = "application/xml" }} });
}
fn tokenElement(self: View, w: *Writer, rev: i64) !void {
    try w.print("<d:sync-token>{s}{d}</d:sync-token>", .{ self.prefix, rev });
}
const success = "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>";
const cs = "http://calendarserver.org/ns/ ";
const apple = "http://apple.com/ns/ical/ ";
const sharedProperties = [_]Bytes{ d ++ "current-user-principal", d ++ "owner", d ++ "displayname", d ++ "resourcetype", d ++ "current-user-privilege-set" };
const principalProperties = [_]Bytes{ d ++ "principal-URL", c ++ "calendar-home-set", c ++ "calendar-user-address-set" };
const calendarProperties = [_]Bytes{ c ++ "supported-collation-set", c ++ "supported-calendar-component-set", d ++ "supported-report-set", d ++ "sync-token", cs ++ "getctag", apple ++ "calendar-color", apple ++ "calendar-order" };
fn available(self: View, path: Bytes, key: Bytes) bool {
    for (sharedProperties) |name| if (eq(name, key)) return true;
    if (eq(path, self.principal)) for (principalProperties) |name| {
        if (eq(name, key)) return true;
    };
    if (eq(path, self.calendar)) for (calendarProperties) |name| {
        if (eq(name, key)) return true;
    };
    return false;
}
fn collection(self: View, w: *Writer, path: Bytes, rev: i64, props: ?*dav.Element) !void {
    try w.print("<d:response><d:href>{s}</d:href><d:propstat><d:prop>", .{path});
    for (sharedProperties ++ principalProperties ++ calendarProperties) |name| {
        if (!self.available(path, name)) continue;
        if (props) |p| if (p.child(name) == null) continue;
        try self.property(w, path, rev, name);
    }
    try w.writeAll("</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>");
    if (props) |p| {
        var prop = p.first;
        var missingProps = false;
        while (prop) |n| : (prop = n.next) {
            if (self.available(path, n.name)) continue;
            if (!missingProps) try w.writeAll("<d:propstat><d:prop>");
            missingProps = true;
            try propertyName(w, n.name);
        }
        if (missingProps) try w.writeAll("</d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>");
    }
    try w.writeAll("</d:response>");
}
fn property(self: View, w: *Writer, path: Bytes, rev: i64, key: Bytes) !void {
    if (eq(key, d ++ "resourcetype")) {
        try w.writeAll("<d:resourcetype><d:collection/>");
        if (eq(path, self.principal)) try w.writeAll("<d:principal/>");
        if (eq(path, self.calendar)) try w.writeAll("<c:calendar/>");
        return w.writeAll("</d:resourcetype>");
    }
    if (eq(key, d ++ "displayname")) {
        try w.writeAll("<d:displayname>");
        try dav.escape(w, if (eq(path, self.calendar)) self.title else if (eq(path, self.principal)) self.display else "Qualendar");
        return w.writeAll("</d:displayname>");
    }
    if (eq(key, d ++ "current-user-principal")) return w.print("<d:current-user-principal><d:href>{s}</d:href></d:current-user-principal>", .{self.principal});
    if (eq(key, d ++ "principal-URL")) return w.print("<d:principal-URL><d:href>{s}</d:href></d:principal-URL>", .{self.principal});
    if (eq(key, d ++ "owner")) return w.print("<d:owner><d:href>{s}</d:href></d:owner>", .{self.principal});
    if (eq(key, c ++ "calendar-home-set")) return w.print("<c:calendar-home-set><d:href>{s}</d:href></c:calendar-home-set>", .{self.home});
    if (eq(key, c ++ "calendar-user-address-set")) return w.print("<c:calendar-user-address-set><d:href>{s}</d:href></c:calendar-user-address-set>", .{self.principal});
    if (eq(key, d ++ "current-user-privilege-set")) {
        try w.writeAll("<d:current-user-privilege-set><d:privilege><d:read/></d:privilege>");
        if (eq(path, self.calendar) and self.owner) try w.writeAll("<d:privilege><d:write-properties/></d:privilege>");
        if (eq(path, self.calendar) and self.writable) try w.writeAll("<d:privilege><d:write-content/></d:privilege><d:privilege><d:bind/></d:privilege><d:privilege><d:unbind/></d:privilege>");
        return w.writeAll("</d:current-user-privilege-set>");
    }
    if (eq(key, c ++ "supported-collation-set")) return w.writeAll("<c:supported-collation-set><c:supported-collation>i;ascii-casemap</c:supported-collation><c:supported-collation>i;octet</c:supported-collation></c:supported-collation-set>");
    if (eq(key, c ++ "supported-calendar-component-set")) return w.writeAll("<c:supported-calendar-component-set><c:comp name='VEVENT'/></c:supported-calendar-component-set>");
    if (eq(key, d ++ "supported-report-set")) {
        try w.writeAll("<d:supported-report-set>");
        inline for (.{ "d:sync-collection", "c:calendar-query", "c:calendar-multiget" }) |name|
            try w.writeAll("<d:supported-report><d:report><" ++ name ++ "/></d:report></d:supported-report>");
        return w.writeAll("</d:supported-report-set>");
    }
    if (eq(key, d ++ "sync-token")) return self.tokenElement(w, rev);
    if (eq(key, cs ++ "getctag")) return w.print("<cs:getctag>{d}</cs:getctag>", .{rev});
    if (eq(key, apple ++ "calendar-color")) return w.print("<a:calendar-color>{s}FF</a:calendar-color>", .{self.color});
    if (eq(key, apple ++ "calendar-order")) return w.writeAll("<a:calendar-order>1</a:calendar-order>");
    unreachable;
}
fn missing(self: View, w: *Writer, name: Bytes) !void {
    try w.print("<d:response><d:href>{s}{s}</d:href><d:status>HTTP/1.1 404 Not Found</d:status></d:response>", .{ self.calendar, name });
}
fn wants(props: ?*dav.Element, name: Bytes) bool {
    return if (props) |p| p.child(name) != null else true;
}
const Output = struct {
    fields: ?*dav.Element = null,
    window: ?ical.Range = null,
    limit: bool = false,
    budget: usize = 2 * 1024 * 1024,
    cache: std.AutoHashMap(i64, Bytes) = std.AutoHashMap(i64, Bytes).init(std.heap.c_allocator),
    fn prepare(self: *Output, a: Allocator, row: Store.Rows) !bool {
        const range = self.window orelse return true;
        if (self.cache.contains(row.revision())) return true;
        const transform = if (self.limit) &ical.limitRecurrences else &ical.expand;
        const transformed = transform(range, row.text(2).?, a, &self.budget) catch |err| switch (err) {
            error.RecurrenceLimit, error.InvalidTime => return false,
            else => return err,
        };
        try self.cache.put(row.revision(), transformed);
        return true;
    }
};
fn object(self: View, w: *Writer, row: Store.Rows, props: ?*dav.Element, output: *const Output) !void {
    const name = row.text(1).?;
    const bytes = row.text(2) orelse return self.missing(w, name);
    try w.print("<d:response><d:href>{s}{s}</d:href><d:propstat><d:prop>", .{ self.calendar, name });
    var tag: [32]u8 = undefined;
    if (wants(props, d ++ "getetag")) try w.print("<d:getetag>{s}</d:getetag>", .{row.etag(&tag)});
    if (wants(props, d ++ "resourcetype")) try w.writeAll("<d:resourcetype/>");
    if (wants(props, d ++ "getcontenttype")) try w.writeAll("<d:getcontenttype>text/calendar; charset=utf-8; component=VEVENT</d:getcontenttype>");
    if (wants(props, d ++ "getcontentlength")) try w.print("<d:getcontentlength>{d}</d:getcontentlength>", .{bytes.len});
    if (props != null and wants(props, c ++ "calendar-data")) {
        try w.writeAll("<c:calendar-data>");
        const content = if (output.window != null) output.cache.get(row.revision()).? else bytes;
        if (output.fields) |fields| try selection.write(w, content, fields) else try dav.escape(w, content);
        try w.writeAll("</c:calendar-data>");
    }
    try w.writeAll(success);
}

fn propertyName(w: *Writer, name: Bytes) !void {
    // Expat has validated the local XML name. Escape namespace URIs.
    if (std.mem.lastIndexOfScalar(u8, name, ' ')) |idx| {
        try w.print("<{s} xmlns='", .{name[idx + 1 ..]});
        try dav.escape(w, name[0..idx]);
        try w.writeAll("'/>");
    } else try w.print("<{s}/>", .{name});
}

fn acceptedProperty(p: *dav.Element) bool {
    if (!eq(p.parent.?.parent.?.name, d ++ "set") or p.first != null) return false;
    const value = p.value();
    if (eq(p.name, d ++ "displayname")) return @import("accounts.zig").validLabel(value);
    if (!eq(p.name, apple ++ "calendar-color")) return false;
    if (value.len != 7 and value.len != 9) return false;
    if (value[0] != '#' or (value.len == 9 and !std.ascii.eqlIgnoreCase(value[7..], "ff"))) return false;
    for (value[1..7]) |ch| if (!std.ascii.isHex(ch)) return false;
    return true;
}

pub fn patch(self: View, req: *Request, db: Store, hash: Bytes, xml: *dav.Element) !void {
    if (!self.owner) return reject(req, .forbidden);
    if (!eq(xml.name, d ++ "propertyupdate") or xml.first == null) return reject(req, .bad_request);
    var items: std.ArrayList(*dav.Element) = .empty;
    var title: Bytes = "";
    var color: Bytes = "";
    var valid = true;
    var op = xml.first;
    while (op) |action| : (op = action.next) {
        if (!eq(action.name, d ++ "set") and !eq(action.name, d ++ "remove")) return reject(req, .bad_request);
        const props = action.first orelse return reject(req, .bad_request);
        if (!eq(props.name, d ++ "prop") or props.next != null or props.first == null) return reject(req, .bad_request);
        var prop = props.first;
        while (prop) |p| : (prop = p.next) {
            try items.append(self.a, p);
            if (!acceptedProperty(p)) {
                valid = false;
                continue;
            }
            if (eq(p.name, d ++ "displayname")) title = p.value() else color = p.value()[0..7];
        }
    }
    if (valid) {
        // Authorization and changes share a single statement, even for slow uploads.
        const changed = try db.value(self.a, "UPDATE calendars SET title=coalesce(nullif(?,''),title),color=coalesce(nullif(?,''),color) WHERE id=? AND EXISTS(SELECT 1 FROM members JOIN devices USING(login) WHERE calendar=calendars.id AND hash=? AND role='owner' AND blocked=0) RETURNING id", &.{ title, color, self.id, hash });
        if (changed == null) return reject(req, .forbidden);
    }
    var buf: [4096]u8 = undefined;
    var body = try req.respondStreaming(&buf, .{ .respond_options = .{ .status = .multi_status, .keep_alive = false, .extra_headers = &.{.{ .name = "Content-Type", .value = "application/xml; charset=utf-8" }} } });
    const w = &body.writer;
    try w.print("<d:multistatus xmlns:d='DAV:'><d:response><d:href>{s}</d:href>", .{self.calendar});
    for (items.items) |p| {
        try w.writeAll("<d:propstat><d:prop>");
        try propertyName(w, p.name);
        const status: Bytes = if (valid) "200 OK" else if (acceptedProperty(p)) "424 Failed Dependency" else "403 Forbidden";
        try w.print("</d:prop><d:status>HTTP/1.1 {s}</d:status></d:propstat>", .{status});
    }
    try w.writeAll("</d:response></d:multistatus>");
    try body.end();
}
