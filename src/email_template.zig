// Inline CSS and a text alternative keep the notification usable in mail clients
// that suppress images or discard document styles.
const std = @import("std");
const escape = @import("dav").escape;
const Bytes = []const u8;
const EventInfo = @import("ical.zig").EventInfo;

fn part(w: *std.Io.Writer, kind: Bytes, content: Bytes) !void {
    try w.print("--=_Qualendar_mail\r\nContent-Type: text/{s}; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n", .{kind});
    // 57 bytes encode to 76 characters. The boundary cannot occur in base64.
    var it = std.mem.window(u8, content, 57, 57);
    while (it.next()) |chunk| {
        var buf: [76]u8 = undefined;
        try w.writeAll(std.base64.standard.Encoder.encode(&buf, chunk));
        try w.writeAll("\r\n");
    }
}

fn begin(w: *std.Io.Writer, badge: Bytes, heading: Bytes) !void {
    try w.writeAll(
        \\<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Qualendar</title></head>
        \\<body style="margin:0;background:#fff7ef;color:#33293b">
        \\<table role="presentation" width="100%" cellspacing="0" cellpadding="0" bgcolor="#fff7ef"><tr><td align="center" style="padding:32px 14px">
        \\<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:520px;text-align:left;font-family:'Trebuchet MS',Arial,sans-serif;color:#33293b">
        \\<tr><td style="padding:0 4px 20px;font-size:24px;font-weight:bold;letter-spacing:-1px">
        \\<span aria-hidden="true" style="display:inline-block;vertical-align:middle;background:#fffdfa;border:2px solid #33293b;border-top:7px solid #ff96b2;border-radius:8px;font: bold 16px/22px Arial;text-align:center;width:30px;letter-spacing:0">&#8226;&#8255;&#8226;</span>&nbsp; Qualendar</td></tr>
        \\<tr><td bgcolor="#fffdfa" style="padding:28px 24px;border:1px solid #e5d8d3;border-radius:24px;box-shadow:0 4px 0 #f1e5df;overflow-wrap:anywhere;word-break:break-word">
        \\<span style="display:inline-block;background:#ffe3eb;color:#813650;padding:6px 12px;border-radius:18px;font-size:13px;font-weight:bold">
    );
    try escape(w, badge);
    try w.writeAll(
        \\</span>
        \\<h1 style="margin:16px 0 8px;font-size:28px;line-height:1.2;letter-spacing:-0.6px">
    );
    try escape(w, heading);
    try w.writeAll("</h1>");
}

fn finish(a: std.mem.Allocator, html: *std.Io.Writer.Allocating, text: Bytes, footer: Bytes) !Bytes {
    const w = &html.writer;
    try w.writeAll("<p style=\"margin:22px 0 0;border-top:1px solid #e5d8d3;padding-top:18px;font-size:14px;line-height:1.5;color:#746576\">");
    try escape(w, footer);
    try w.writeAll("</p></td></tr></table></td></tr></table></body></html>");
    var mime: std.Io.Writer.Allocating = .init(a);
    try mime.writer.writeAll("Content-Type: multipart/alternative; boundary=\"=_Qualendar_mail\"\r\n\r\n");
    try part(&mime.writer, "plain", text);
    try part(&mime.writer, "html", html.written());
    try mime.writer.writeAll("--=_Qualendar_mail--");
    return mime.toOwnedSlice();
}

pub fn eventNotice(a: std.mem.Allocator, actor: Bytes, calendar: Bytes, event: EventInfo) !Bytes {
    const footer = "Open your calendar app for details.";
    const when = if (event.date.len == 0) "" else try std.fmt.allocPrint(a, "{s} · {s}", .{ event.date, event.time });
    const text = try std.fmt.allocPrint(a, "{s} added an event to {s}.\r\n\r\n{s}\r\n{s}\r\n\r\n{s}", .{ actor, calendar, event.summary, when, footer });
    var html: std.Io.Writer.Allocating = .init(a);
    defer html.deinit();
    const w = &html.writer;
    try begin(w, "New event", event.summary);
    if (when.len > 0) {
        try w.writeAll("<p style=\"margin:0 0 20px;color:#813650;font-size:17px;line-height:1.5;font-weight:bold\">");
        try escape(w, when);
        try w.writeAll("</p>");
    }
    try w.writeAll("<p style=\"font-size:16px;line-height:1.5;margin:16px 0 0\"><strong>");
    try escape(w, actor);
    try w.writeAll("</strong> added this event to <strong>");
    try escape(w, calendar);
    try w.writeAll("</strong>.</p>");
    return finish(a, &html, text, footer);
}

pub const Action = enum { signup, verify, reset };

pub fn account(a: std.mem.Allocator, action: Action, link: Bytes) !Bytes {
    const heading = switch (action) {
        .signup => "Finish signing up",
        .verify => "Verify your email",
        .reset => "Reset your password",
    };
    const description = switch (action) {
        .signup => "Confirm your email and choose a password to start using Qualendar.",
        .verify => "Confirm this email address for your Qualendar account.",
        .reset => "Choose a new password for your Qualendar account.",
    };
    const button = switch (action) {
        .signup => "Complete signup",
        .verify => "Verify email",
        .reset => "Choose a new password",
    };
    const expiry: Bytes = if (action == .reset) "This link expires in one hour." else "This link expires in 24 hours.";
    const footer = "If you didn’t request this, you can ignore this email.";
    const text = try std.fmt.allocPrint(a, "{s}\r\n\r\n{s} {s}\r\n\r\n{s}\r\n\r\n{s}", .{ heading, description, expiry, link, footer });
    var html: std.Io.Writer.Allocating = .init(a);
    defer html.deinit();
    const w = &html.writer;
    try begin(w, "Your account", heading);
    try w.print("<p style=\"font-size:16px;line-height:1.5;margin:12px 0 20px\">{s} {s}</p>", .{ description, expiry });
    try w.writeAll("<a style=\"display:inline-block;padding:12px 18px;border-radius:13px;border:2px solid #33293b;box-shadow:0 3px 0 #33293b;background:#ff96b2;color:#33293b;font-size:16px;font-weight:bold;text-decoration:none\" href=\"");
    try escape(w, link);
    try w.print("\">{s}</a>", .{button});
    return finish(a, &html, text, footer);
}
