//! Evaluate a VEVENT time range without rewriting the stored calendar.
const dav = @import("dav");
const std = @import("std");
const ical = @cImport(@cInclude("libical/ical.h"));
const Time = ical.struct_icaltimetype;
const Bytes = []const u8;
var timezone_lock: std.Thread.Mutex = .{};
const Component = *ical.icalcomponent;

const Zone = @TypeOf(@as(Time, undefined).zone);

// The VCALENDAR owns the custom zone and its transition data for this report.
pub const ReportZone = struct {
    owner: ?Component = null,
    zone: Zone = null,
    pub fn parse(data: Bytes) !ReportZone {
        timezone_lock.lock();
        defer timezone_lock.unlock();
        const text = try std.heap.c_allocator.dupeZ(u8, data);
        defer std.heap.c_allocator.free(text);
        const calendar = ical.icalparser_parse_string(text.ptr) orelse return error.InvalidTimezone;
        errdefer ical.icalcomponent_free(calendar);
        if (ical.icalcomponent_isa(calendar) != ical.ICAL_VCALENDAR_COMPONENT or
            ical.icalcomponent_count_components(calendar, ical.ICAL_VTIMEZONE_COMPONENT) != 1 or
            ical.icalcomponent_count_errors(calendar) != 0) return error.InvalidTimezone;
        const definition = ical.icalcomponent_get_first_component(calendar, ical.ICAL_VTIMEZONE_COMPONENT);
        const prop = ical.icalcomponent_get_first_property(definition, ical.ICAL_TZID_PROPERTY) orelse return error.InvalidTimezone;
        const id = ical.icalproperty_get_tzid(prop) orelse return error.InvalidTimezone;
        if (ical.icalcomponent_get_first_component(definition, ical.ICAL_XSTANDARD_COMPONENT) == null and
            ical.icalcomponent_get_first_component(definition, ical.ICAL_XDAYLIGHT_COMPONENT) == null) return error.InvalidTimezone;
        const zone = ical.icalcomponent_get_timezone(calendar, id) orelse return error.InvalidTimezone;
        return .{ .owner = calendar, .zone = zone };
    }
    pub fn deinit(self: ReportZone) void {
        if (self.owner) |cal| {
            timezone_lock.lock();
            defer timezone_lock.unlock();
            ical.icalcomponent_free(cal);
        }
    }
};

fn seconds(value: Time) i64 {
    var t = value;
    t.is_date = 0;
    return ical.icaltime_as_timet_with_zone(t, t.zone orelse ical.icaltimezone_get_utc_timezone());
}
fn date(event: Component, kind: ical.icalproperty_kind, zone: Zone) ?Time {
    const p = ical.icalcomponent_get_first_property(event, kind) orelse return null;
    var t = ical.icalproperty_get_datetime_with_component(p, event);
    if (ical.icaltime_is_null_time(t) != 0) return null;
    if (t.zone == null) {
        if (ical.icalproperty_get_first_parameter(p, ical.ICAL_TZID_PARAMETER)) |param| {
            const id = ical.icalparameter_get_tzid(param);
            t.zone = ical.icaltimezone_get_builtin_timezone(id);
        }
    }
    if (t.zone == null) t.zone = zone;
    return t;
}
fn instant(value: Bytes) !i64 {
    if (value.len != 16 or value[8] != 'T' or value[15] != 'Z') return error.InvalidTime;
    for (value, 0..) |ch, i| if (i != 8 and i != 15 and !std.ascii.isDigit(ch)) return error.InvalidTime;
    var buf: [16:0]u8 = @splat(0);
    @memcpy(buf[0..16], value);
    const t = ical.icaltime_from_string(&buf);
    if (ical.icaltime_is_null_time(t) != 0 or ical.icaltime_is_valid_time(t) == 0) return error.InvalidTime;
    const normalized = ical.icaltime_normalize(t);
    if (t.day != normalized.day or t.month != normalized.month or t.hour != normalized.hour or t.minute != normalized.minute or t.second != normalized.second) return error.InvalidTime;
    return seconds(t);
}

const Instance = struct {
    source: Component,
    id: i64,
    at: i64,
    duration: i64,
    fn earlier(_: void, a: Instance, b: Instance) bool {
        return a.at < b.at or (a.at == b.at and a.id < b.id);
    }
};
const Collector = struct {
    instances: std.ArrayList(Instance) = .empty,
    seen: std.AutoHashMap(i64, void),
    fn record(self: *Collector, instance: Instance) !void {
        if ((try self.seen.getOrPut(instance.id)).found_existing) return;
        if (self.instances.items.len >= 4096) return error.RecurrenceLimit;
        try self.instances.append(std.heap.c_allocator, instance);
    }
};
const Shift = struct {
    source: Component,
    rid: i64,
    delta: i64,
    duration: i64,
    cancelled: bool,
    accepted: bool,
    fn earlier(_: void, a: Shift, b: Shift) bool {
        return a.rid < b.rid;
    }
};
pub const Range = struct {
    start: i64,
    end: i64,
    zone: Zone = null,
    filters: ?*dav.Element = null,
    collector: ?*Collector = null,
    retained: ?*std.AutoHashMap(Component, void) = null,
    pub fn init(start: ?Bytes, end: ?Bytes) !Range {
        if (start == null and end == null) return error.InvalidTime;
        const r = Range{ .start = if (start) |s| try instant(s) else std.math.minInt(i64), .end = if (end) |s| try instant(s) else std.math.maxInt(i64) };
        if (r.start >= r.end) return error.InvalidTime;
        return r;
    }
    fn overlaps(self: Range, at: i64, duration: i64) bool {
        return at < self.end and (if (duration == 0) at >= self.start else at + duration > self.start);
    }
    fn include(self: Range, instance: Instance) !bool {
        if (!self.overlaps(instance.at, instance.duration)) return false;
        if (!timingMatches(instance, self.filters)) return false;
        if (self.collector) |out| {
            try out.record(instance);
            return false;
        }
        return true;
    }
    fn shifted(self: Range, source: Component, at: i64, duration: i64, shifts: []const Shift, accepted: bool) !bool {
        var lo: usize = 0;
        var hi = shifts.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (shifts[mid].rid <= at) lo = mid + 1 else hi = mid;
        }
        if (self.retained) |keep| {
            if (lo == 0) return false;
            const shift = shifts[lo - 1];
            if (self.overlaps(at, duration) or self.overlaps(at + shift.delta, shift.duration)) try keep.put(shift.source, {});
            return false;
        }
        if (lo == 0) return accepted and try self.include(.{ .source = source, .id = at, .at = at, .duration = duration });
        const shift = shifts[lo - 1];
        return shift.accepted and !shift.cancelled and try self.include(.{ .source = shift.source, .id = at, .at = at + shift.delta, .duration = shift.duration });
    }
    pub fn matches(self: Range, bytes: Bytes) !bool {
        timezone_lock.lock();
        defer timezone_lock.unlock();
        const allocator = std.heap.c_allocator;
        const raw = try allocator.dupeZ(u8, bytes);
        defer allocator.free(raw);
        const calendar = ical.icalparser_parse_string(raw.ptr) orelse return false;
        defer ical.icalcomponent_free(calendar);
        var search = self;
        try search.narrow(calendar);
        return search.scan(calendar);
    }

    // Seek relative alarm queries near the requested trigger rather than
    // iterating an unbounded series from its first occurrence.
    fn narrow(self: *Range, calendar: Component) !void {
        var f = self.filters;
        while (f) |filter| : (f = filter.next) {
            const node = filter.child(c ++ "time-range") orelse continue;
            const window = try Range.init(node.start, node.end);
            const name = filter.component.?;
            const alarms = eq(filter.name, c ++ "comp-filter");
            if (!alarms and !same(name, "DTSTART") and !same(name, "DTEND")) continue;
            var early: i64 = 0;
            var late: i64 = 0;
            var absolute = false;
            if (alarms) {
                var events = ical.icalcomponent_get_first_component(calendar, ical.ICAL_VEVENT_COMPONENT);
                while (events) |event| : (events = ical.icalcomponent_get_next_component(calendar, ical.ICAL_VEVENT_COMPONENT)) {
                    var children = ical.icalcomponent_get_first_component(event, ical.ICAL_VALARM_COMPONENT);
                    while (children) |alarm| : (children = ical.icalcomponent_get_next_component(event, ical.ICAL_VALARM_COMPONENT)) {
                        const trigger = Trigger.read(alarm) orelse continue;
                        if (trigger.absolute) {
                            absolute = true;
                            continue;
                        }
                        early = @min(early, trigger.offset);
                        late = @max(late, trigger.offset + trigger.count * trigger.interval);
                    }
                }
            }
            if (absolute) continue;
            // Include an event ending exactly on the lower trigger boundary.
            self.start = @max(self.start, window.start -| late -| 1);
            self.end = @min(self.end, window.end -| early);
        }
    }
    fn scan(self: Range, calendar: Component) !bool {
        const allocator = std.heap.c_allocator;
        var overrides = std.AutoHashMap(i64, void).init(allocator);
        defer overrides.deinit();
        var shifts: std.ArrayList(Shift) = .empty;
        defer shifts.deinit(allocator);
        var earliest: i64 = 0;
        var latest: i64 = 0;
        var master: ?Component = null;
        // An override can precede its master in the input. For limiting, compare
        // its RECURRENCE-ID against the unmodified duration, including RDATE periods.
        var originalSpan: i64 = 0;
        var periods = std.AutoHashMap(i64, i64).init(allocator);
        defer periods.deinit();
        if (self.retained != null) {
            var events = ical.icalcomponent_get_first_component(calendar, ical.ICAL_VEVENT_COMPONENT);
            while (events) |event| : (events = ical.icalcomponent_get_next_component(calendar, ical.ICAL_VEVENT_COMPONENT)) {
                if (ical.icalcomponent_get_first_property(event, ical.ICAL_RECURRENCEID_PROPERTY) != null) continue;
                const start = date(event, ical.ICAL_DTSTART_PROPERTY, self.zone) orelse continue;
                originalSpan = length(event, start);
                var additions = ical.icalcomponent_get_first_property(event, ical.ICAL_RDATE_PROPERTY);
                while (additions) |p| : (additions = ical.icalcomponent_get_next_property(event, ical.ICAL_RDATE_PROPERTY)) {
                    const item = readAddition(p, start, originalSpan) orelse continue;
                    try periods.put(item.at, item.span);
                }
                break;
            }
        }
        var it = ical.icalcomponent_get_first_component(calendar, ical.ICAL_VEVENT_COMPONENT);
        while (it) |event| : (it = ical.icalcomponent_get_next_component(calendar, ical.ICAL_VEVENT_COMPONENT)) {
            const accepted = propertiesMatch(event, self.filters) and fixedTimes(event, self.filters, self.zone);
            if (self.start == std.math.minInt(i64) and self.end == std.math.maxInt(i64)) {
                if (accepted) {
                    const start = date(event, ical.ICAL_DTSTART_PROPERTY, self.zone);
                    const at = if (start) |t| seconds(t) else 0;
                    if (timingMatches(.{ .at = at, .id = at, .duration = if (start) |t| length(event, t) else 0, .source = event }, self.filters)) return true;
                }
                continue;
            }
            if (date(event, ical.ICAL_RECURRENCEID_PROPERTY, self.zone)) |rid| {
                try overrides.put(seconds(rid), {});
                const cancelled = ical.icalcomponent_get_status(event) == ical.ICAL_STATUS_CANCELLED;
                const start = date(event, ical.ICAL_DTSTART_PROPERTY, self.zone) orelse if (cancelled) rid else continue;
                const span = length(event, start);
                const recurrence = ical.icalcomponent_get_first_property(event, ical.ICAL_RECURRENCEID_PROPERTY);
                if (ical.icalproperty_get_first_parameter(recurrence, ical.ICAL_RANGE_PARAMETER)) |param| {
                    if (ical.icalparameter_get_range(param) == ical.ICAL_RANGE_THISANDFUTURE) {
                        const delta = seconds(start) - seconds(rid);
                        earliest = @min(earliest, delta);
                        latest = @max(latest, delta + span);
                        try shifts.append(allocator, .{ .source = event, .rid = seconds(rid), .delta = delta, .duration = span, .cancelled = cancelled, .accepted = accepted });
                    }
                }
                if (self.retained) |keep| {
                    const id = seconds(rid);
                    if (self.overlaps(id, periods.get(id) orelse originalSpan) or self.overlaps(seconds(start), span)) try keep.put(event, {});
                    continue;
                }
                if (accepted and !cancelled and try self.include(.{ .source = event, .id = seconds(rid), .at = seconds(start), .duration = span })) return true;
            } else master = event;
        }
        if (self.retained != null and shifts.items.len == 0) return false;
        const event = master orelse return false;
        const masterAccepted = propertiesMatch(event, self.filters) and fixedTimes(event, self.filters, self.zone);
        if (!masterAccepted and shifts.items.len == 0) return false;
        const start = date(event, ical.ICAL_DTSTART_PROPERTY, self.zone) orelse return false;
        const duration = length(event, start);
        std.mem.sort(Shift, shifts.items, {}, Shift.earlier);
        latest = @max(latest, duration);
        var exclusions = ical.icalcomponent_get_first_property(event, ical.ICAL_EXDATE_PROPERTY);
        while (exclusions) |p| : (exclusions = ical.icalcomponent_get_next_property(event, ical.ICAL_EXDATE_PROPERTY)) {
            var t = ical.icalproperty_get_exdate(p);
            if (t.zone == null) t.zone = start.zone;
            try overrides.put(seconds(t), {});
        }
        var additions = ical.icalcomponent_get_first_property(event, ical.ICAL_RDATE_PROPERTY);
        while (additions) |p| : (additions = ical.icalcomponent_get_next_property(event, ical.ICAL_RDATE_PROPERTY)) {
            const item = readAddition(p, start, duration) orelse continue;
            if (!overrides.contains(item.at) and try self.shifted(event, item.at, item.span, shifts.items, masterAccepted)) return true;
        }
        if (!overrides.contains(seconds(start)) and try self.shifted(event, seconds(start), duration, shifts.items, masterAccepted)) return true;
        const ruleProp = ical.icalcomponent_get_first_property(event, ical.ICAL_RRULE_PROPERTY) orelse return false;
        const rule = ical.icalproperty_get_rrule(ruleProp);
        const iter = ical.icalrecur_iterator_new(rule, start) orelse return false;
        defer ical.icalrecur_iterator_free(iter);
        if (rule.count == 0 and self.start > seconds(start) + latest) {
            const from = ical.icaltime_from_timet_with_zone(self.start - latest, start.is_date, start.zone);
            _ = ical.icalrecur_iterator_set_start(iter, from);
        }
        for (0..100000) |_| {
            const t = ical.icalrecur_iterator_next(iter);
            if (ical.icaltime_is_null_time(t) != 0 or seconds(t) >= self.end -| earliest) return false;
            if (!overrides.contains(seconds(t)) and try self.shifted(event, seconds(t), duration, shifts.items, masterAccepted)) return true;
        }
        return error.RecurrenceLimit;
    }
};
const Addition = struct { at: i64, span: i64 };
fn readAddition(p: *ical.icalproperty, start: Time, duration: i64) ?Addition {
    const addition = ical.icalproperty_get_rdate(p);
    const period = ical.icaltime_is_null_time(addition.time) != 0;
    var t = if (period) addition.period.start else addition.time;
    if (ical.icaltime_is_null_time(t) != 0) return null;
    if (t.zone == null) t.zone = start.zone;
    var span = duration;
    if (period) {
        var end = addition.period.end;
        if (end.zone == null) end.zone = start.zone;
        span = if (ical.icaltime_is_null_time(end) != 0) ical.icaldurationtype_as_int(addition.period.duration) else seconds(end) - seconds(t);
    }
    return .{ .at = seconds(t), .span = span };
}
fn length(event: Component, start: Time) i64 {
    if (date(event, ical.ICAL_DTEND_PROPERTY, start.zone)) |end| return seconds(end) - seconds(start);
    if (ical.icalcomponent_get_first_property(event, ical.ICAL_DURATION_PROPERTY)) |p| return ical.icaldurationtype_as_int(ical.icalproperty_get_duration(p));
    if (start.is_date == 0) return 0;
    var tomorrow = start;
    ical.icaltime_adjust(&tomorrow, 1, 0, 0, 0);
    return seconds(tomorrow) - seconds(start);
}

const eq = dav.eq;
const c = dav.c;
pub fn validateFilter(node: *dav.Element, parameter: bool) error{ Invalid, Unsupported, Collation }!void {
    if (!parameter and eq(node.name, c ++ "comp-filter") and same(node.component orelse "", "VALARM")) {
        var part = node.first;
        while (part) |child| : (part = child.next) {
            if (eq(child.name, c ++ "is-not-defined")) {
                if (child != node.first or child.next != null or child.first != null) return error.Invalid;
            } else if (eq(child.name, c ++ "time-range")) {
                if (child != node.first or child.first != null) return error.Invalid;
                _ = Range.init(child.start, child.end) catch return error.Invalid;
            } else if (eq(child.name, c ++ "prop-filter") and child.child(c ++ "time-range") == null) try validateFilter(child, false) else return error.Unsupported;
        }
        return;
    }
    if (!eq(node.name, if (parameter) c ++ "param-filter" else c ++ "prop-filter")) return error.Unsupported;
    if ((node.component orelse "").len == 0) return error.Invalid;
    var child = node.first;
    var count: usize = 0;
    while (child) |n| : (child = n.next) {
        count += 1;
        if (count > 32) return error.Unsupported;
        if (eq(n.name, c ++ "is-not-defined")) {
            if (count != 1 or n.next != null or n.first != null) return error.Invalid;
        } else if (!parameter and eq(n.name, c ++ "time-range")) {
            if (count != 1 or n.first != null) return error.Invalid;
            if (timeKind(node.component.?) == null) return error.Unsupported;
            _ = Range.init(n.start, n.end) catch return error.Invalid;
        } else if (eq(n.name, c ++ "text-match")) {
            if (count != 1 or n.first != null) return error.Invalid;
            const collation = n.collation orelse "default";
            if (!eq(collation, "default") and !eq(collation, "i;ascii-casemap") and !eq(collation, "i;octet")) return error.Collation;
            if (n.negate) |value| if (!eq(value, "yes") and !eq(value, "no")) return error.Invalid;
        } else if (!parameter) try validateFilter(n, true) else return error.Unsupported;
    }
}
fn textMatch(node: *dav.Element, value: Bytes) bool {
    const text = node.text.items;
    const found = if (eq(node.collation orelse "", "i;octet")) std.mem.indexOf(u8, value, text) != null else std.ascii.indexOfIgnoreCase(value, text) != null;
    return found != eq(node.negate orelse "no", "yes");
}
fn missing(node: *dav.Element) bool {
    return node.first != null and eq(node.first.?.name, c ++ "is-not-defined");
}
fn parameterMatch(prop: *ical.icalproperty, node: *dav.Element) bool {
    var params = ical.icalproperty_get_first_parameter(prop, ical.ICAL_ANY_PARAMETER);
    while (params) |param| : (params = ical.icalproperty_get_next_parameter(prop, ical.ICAL_ANY_PARAMETER)) {
        const raw = ical.icalparameter_as_ical_string(param) orelse continue;
        const pair = std.mem.span(raw);
        const sep = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(pair[0..sep], node.component.?)) continue;
        if (missing(node)) return false;
        if (node.first == null or textMatch(node.first.?, std.mem.trim(u8, pair[sep + 1 ..], "\""))) return true;
    }
    return missing(node);
}
fn valueMatch(prop: *ical.icalproperty, node: *dav.Element) bool {
    const val = ical.icalproperty_get_value(prop) orelse return false;
    const raw = if (ical.icalvalue_isa(val) == ical.ICAL_TEXT_VALUE) ical.icalvalue_get_text(val) else ical.icalproperty_get_value_as_string(prop);
    return textMatch(node, std.mem.span(raw orelse return false));
}
fn propertyMatch(event: Component, filter: *dav.Element) bool {
    var props = ical.icalcomponent_get_first_property(event, ical.ICAL_ANY_PROPERTY);
    outer: while (props) |prop| : (props = ical.icalcomponent_get_next_property(event, ical.ICAL_ANY_PROPERTY)) {
        const name = ical.icalproperty_get_property_name(prop) orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.span(name), filter.component.?)) continue;
        if (missing(filter)) return false;
        var child = filter.first;
        while (child) |n| : (child = n.next) {
            if (eq(n.name, c ++ "time-range")) continue;
            if (eq(n.name, c ++ "text-match")) {
                if (!valueMatch(prop, n)) continue :outer;
            } else if (!parameterMatch(prop, n)) continue :outer;
        }
        return true;
    }
    return missing(filter);
}
fn propertiesMatch(event: Component, filters: ?*dav.Element) bool {
    var node = filters;
    while (node) |f| : (node = f.next) {
        if (eq(f.name, c ++ "time-range")) continue;
        if (eq(f.name, c ++ "comp-filter")) {
            if (!alarmMatches(event, f, null)) return false;
        } else if (!propertyMatch(event, f)) {
            if (same(f.component.?, "DTEND") and f.child(c ++ "time-range") != null and f.first.?.next == null and ical.icalcomponent_get_first_property(event, ical.ICAL_DURATION_PROPERTY) != null) continue;
            return false;
        }
    }
    return true;
}

// Keep the original content lines (including folds, alarms and VTIMEZONE).
// libical supplies the recurrence semantics, never the stored representation.
pub fn limitRecurrences(range: Range, bytes: Bytes, allocator: std.mem.Allocator, budget: *usize) !Bytes {
    timezone_lock.lock();
    defer timezone_lock.unlock();
    const a = std.heap.c_allocator;
    const raw = try a.dupeZ(u8, bytes);
    defer a.free(raw);
    const calendar = ical.icalparser_parse_string(raw.ptr) orelse return error.InvalidTime;
    defer ical.icalcomponent_free(calendar);
    var keep = std.AutoHashMap(Component, void).init(a);
    defer keep.deinit();
    var scan = range;
    scan.retained = &keep;
    _ = try scan.scan(calendar);

    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(a);
    var next = ical.icalcomponent_get_first_component(calendar, ical.ICAL_VEVENT_COMPONENT);
    var skip = false;
    var lines = std.mem.tokenizeAny(u8, bytes, "\r\n");
    while (lines.next()) |line| {
        if (eq(line, "BEGIN:VEVENT")) {
            const event = next orelse return error.InvalidTime;
            skip = ical.icalcomponent_get_first_property(event, ical.ICAL_RECURRENCEID_PROPERTY) != null and !keep.contains(event);
            next = ical.icalcomponent_get_next_component(calendar, ical.ICAL_VEVENT_COMPONENT);
        }
        if (!skip) {
            try append(&result, line, budget);
            try append(&result, "\r\n", budget);
        }
        if (eq(line, "END:VEVENT")) skip = false;
    }
    if (next != null) return error.InvalidTime;
    return allocator.dupe(u8, result.items);
}

// Expand per object under the libical lock, retaining only the resulting bytes.
// Report callers supply a remaining byte budget shared by every resource.
pub fn expand(range: Range, bytes: Bytes, allocator: std.mem.Allocator, budget: *usize) !Bytes {
    timezone_lock.lock();
    defer timezone_lock.unlock();
    const a = std.heap.c_allocator;
    const raw = try a.dupeZ(u8, bytes);
    defer a.free(raw);
    const calendar = ical.icalparser_parse_string(raw.ptr) orelse return error.InvalidTime;
    defer ical.icalcomponent_free(calendar);
    var out: Collector = .{ .seen = std.AutoHashMap(i64, void).init(a) };
    defer out.seen.deinit();
    defer out.instances.deinit(a);
    var scan = range;
    scan.collector = &out;
    _ = try scan.scan(calendar);
    std.mem.sort(Instance, out.instances.items, {}, Instance.earlier);

    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(a);
    try append(&result, "BEGIN:VCALENDAR\r\n", budget);
    var props = ical.icalcomponent_get_first_property(calendar, ical.ICAL_ANY_PROPERTY);
    while (props) |p| : (props = ical.icalcomponent_get_next_property(calendar, ical.ICAL_ANY_PROPERTY)) {
        const value = ical.icalproperty_as_ical_string_r(p) orelse return error.InvalidTime;
        defer ical.icalmemory_free_buffer(value);
        try append(&result, std.mem.span(value), budget);
    }
    for (out.instances.items) |instance| {
        const source = instance.source;
        const start = date(source, ical.ICAL_DTSTART_PROPERTY, range.zone) orelse continue;
        const detached = ical.icalcomponent_get_first_property(source, ical.ICAL_RECURRENCEID_PROPERTY) != null;
        const hasEnd = ical.icalcomponent_get_first_property(source, ical.ICAL_DTEND_PROPERTY) != null;
        const copy = ical.icalcomponent_new_clone(source) orelse return error.OutOfMemory;
        defer ical.icalcomponent_free(copy);
        for ([_]ical.icalproperty_kind{ ical.ICAL_RRULE_PROPERTY, ical.ICAL_EXRULE_PROPERTY, ical.ICAL_RDATE_PROPERTY, ical.ICAL_EXDATE_PROPERTY, ical.ICAL_RECURRENCEID_PROPERTY, ical.ICAL_DTSTART_PROPERTY, ical.ICAL_DTEND_PROPERTY, ical.ICAL_DURATION_PROPERTY }) |kind| {
            while (ical.icalcomponent_get_first_property(copy, kind)) |p| {
                ical.icalcomponent_remove_property(copy, p);
                ical.icalproperty_free(p);
            }
        }
        ical.icalcomponent_set_dtstart(copy, outputTime(instance.at, start));
        if (hasEnd or instance.duration > 0) ical.icalcomponent_set_dtend(copy, outputTime(instance.at + instance.duration, start));
        if (detached or instance.id != seconds(start)) ical.icalcomponent_set_recurrenceid(copy, outputTime(instance.id, start));
        const value = ical.icalcomponent_as_ical_string_r(copy) orelse return error.InvalidTime;
        defer ical.icalmemory_free_buffer(value);
        try append(&result, std.mem.span(value), budget);
    }
    try append(&result, "END:VCALENDAR\r\n", budget);
    return allocator.dupe(u8, result.items);
}
fn append(out: *std.ArrayList(u8), bytes: Bytes, budget: *usize) !void {
    if (bytes.len > budget.*) return error.RecurrenceLimit;
    budget.* -= bytes.len;
    try out.appendSlice(std.heap.c_allocator, bytes);
}
fn outputTime(at: i64, source: Time) Time {
    if (source.is_date != 0) return ical.icaltime_from_timet_with_zone(at, 1, source.zone);
    return ical.icaltime_from_timet_with_zone(at, 0, ical.icaltimezone_get_utc_timezone());
}

const same = std.ascii.eqlIgnoreCase;
fn timeKind(name: Bytes) ?ical.icalproperty_kind {
    if (same(name, "DTSTAMP")) return ical.ICAL_DTSTAMP_PROPERTY;
    if (same(name, "CREATED")) return ical.ICAL_CREATED_PROPERTY;
    if (same(name, "LAST-MODIFIED")) return ical.ICAL_LASTMODIFIED_PROPERTY;
    if (same(name, "DTSTART")) return ical.ICAL_DTSTART_PROPERTY;
    if (same(name, "DTEND")) return ical.ICAL_DTEND_PROPERTY;
    return null;
}
fn fixedTimes(event: Component, filters: ?*dav.Element, zone: Zone) bool {
    var node = filters;
    while (node) |f| : (node = f.next) {
        const bounds = f.child(c ++ "time-range") orelse continue;
        const kind = timeKind(f.component.?) orelse continue;
        if (kind == ical.ICAL_DTSTART_PROPERTY or kind == ical.ICAL_DTEND_PROPERTY) continue;
        const t = date(event, kind, zone) orelse return false;
        const range = Range.init(bounds.start, bounds.end) catch return false;
        if (!range.overlaps(seconds(t), 0)) return false;
    }
    return true;
}
fn timingMatches(instance: Instance, filters: ?*dav.Element) bool {
    var node = filters;
    while (node) |f| : (node = f.next) {
        const bounds = f.child(c ++ "time-range") orelse continue;
        if (eq(f.name, c ++ "comp-filter")) {
            if (!alarmMatches(instance.source, f, instance)) return false;
            continue;
        }
        const name = f.component.?;
        const range = Range.init(bounds.start, bounds.end) catch return false;
        if (same(name, "DTSTART") and !range.overlaps(instance.at, 0)) return false;
        if (same(name, "DTEND") and !range.overlaps(instance.at + instance.duration, 0)) return false;
    }
    return true;
}
const Trigger = struct {
    offset: i64,
    absolute: bool,
    end: bool = false,
    interval: i64 = 0,
    count: i64 = 0,
    fn read(alarm: Component) ?Trigger {
        const p = ical.icalcomponent_get_first_property(alarm, ical.ICAL_TRIGGER_PROPERTY) orelse return null;
        const trigger = ical.icalproperty_get_trigger(p);
        const absolute = ical.icaltime_is_null_time(trigger.time) == 0;
        var result = Trigger{ .absolute = absolute, .offset = if (absolute) seconds(trigger.time) else ical.icaldurationtype_as_int(trigger.duration) };
        if (ical.icalproperty_get_first_parameter(p, ical.ICAL_RELATED_PARAMETER)) |param| result.end = ical.icalparameter_get_related(param) == ical.ICAL_RELATED_END;
        if (ical.icalcomponent_get_first_property(alarm, ical.ICAL_REPEAT_PROPERTY)) |repeat| {
            if (ical.icalcomponent_get_first_property(alarm, ical.ICAL_DURATION_PROPERTY)) |duration| {
                result.interval = @max(0, ical.icaldurationtype_as_int(ical.icalproperty_get_duration(duration)));
                result.count = @max(0, ical.icalproperty_get_repeat(repeat));
            }
        }
        return result;
    }
    fn hits(self: Trigger, instance: Instance, window: Range) bool {
        const first = self.offset + if (self.absolute) @as(i64, 0) else instance.at + if (self.end) instance.duration else @as(i64, 0);
        if (first >= window.start) return first < window.end;
        if (self.interval == 0) return false;
        const step = @divFloor(window.start - first - 1, self.interval) + 1;
        return step <= self.count and first + step * self.interval < window.end;
    }
};
fn alarmMatches(event: Component, filter: *dav.Element, instance: ?Instance) bool {
    var alarms = ical.icalcomponent_get_first_component(event, ical.ICAL_VALARM_COMPONENT);
    if (missing(filter)) return alarms == null;
    while (alarms) |alarm| : (alarms = ical.icalcomponent_get_next_component(event, ical.ICAL_VALARM_COMPONENT)) {
        if (!propertiesMatch(alarm, filter.first)) continue;
        if (instance) |current| {
            const bounds = filter.child(c ++ "time-range") orelse return true;
            const window = Range.init(bounds.start, bounds.end) catch return false;
            const trigger = Trigger.read(alarm) orelse continue;
            if (!trigger.hits(current, window)) continue;
        }
        return true;
    }
    return false;
}

// Read the VEVENT itself so folded text, escaped punctuation and alarm summaries
// are handled correctly. Keep the wall time and zone supplied by the calendar.
pub const EventInfo = struct {
    summary: Bytes = "Untitled event",
    date: Bytes = "",
    time: Bytes = "",
};
pub fn eventInfo(a: std.mem.Allocator, bytes: Bytes) !EventInfo {
    timezone_lock.lock();
    defer timezone_lock.unlock();
    const raw = try std.heap.c_allocator.dupeZ(u8, bytes);
    defer std.heap.c_allocator.free(raw);
    const calendar = ical.icalparser_parse_string(raw.ptr) orelse return .{};
    defer ical.icalcomponent_free(calendar);
    const first = ical.icalcomponent_get_first_component(calendar, ical.ICAL_VEVENT_COMPONENT) orelse return .{};
    var event = first;
    while (ical.icalcomponent_get_first_property(event, ical.ICAL_RECURRENCEID_PROPERTY) != null) {
        event = ical.icalcomponent_get_next_component(calendar, ical.ICAL_VEVENT_COMPONENT) orelse {
            event = first;
            break;
        };
    }
    var info = EventInfo{};
    if (ical.icalcomponent_get_summary(event)) |summary| {
        const text = std.mem.trim(u8, std.mem.span(summary), " \r\n\t");
        if (text.len > 0 and text.len <= 512) info.summary = try a.dupe(u8, text);
    }
    const prop = ical.icalcomponent_get_first_property(event, ical.ICAL_DTSTART_PROPERTY) orelse return info;
    const t = ical.icalproperty_get_dtstart(prop);
    const months = [_]Bytes{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
    if (t.month < 1 or t.month > 12 or ical.icaltime_is_valid_time(t) == 0) return info;
    info.date = try std.fmt.allocPrint(a, "{s} {d}, {d}", .{ months[@intCast(t.month - 1)], t.day, t.year });
    if (t.is_date != 0) {
        info.time = "All day";
    } else {
        var zone: Bytes = if (ical.icaltime_is_utc(t) != 0) "UTC" else "";
        if (ical.icalproperty_get_first_parameter(prop, ical.ICAL_TZID_PARAMETER)) |param| {
            if (ical.icalparameter_get_tzid(param)) |id| {
                const name = std.mem.span(id);
                if (name.len <= 128) zone = name;
            }
        }
        info.time = try std.fmt.allocPrint(a, "{d}:{d:0>2} {s}{s}{s}", .{ @mod(t.hour - 1, 12) + 1, @abs(t.minute), if (t.hour < 12) @as(Bytes, "AM") else "PM", if (zone.len > 0) @as(Bytes, " ") else "", zone });
    }
    return info;
}
