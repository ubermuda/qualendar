const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dav = b.addModule("dav", .{ .root_source_file = b.path("src/dav.zig"), .target = target, .optimize = optimize, .link_libc = true });
    dav.linkSystemLibrary("expat", .{});
    const app = b.createModule(.{ .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize, .link_libc = true });
    app.addImport("dav", dav);
    app.linkSystemLibrary("sqlite3", .{});
    app.linkSystemLibrary("sodium", .{});
    app.linkSystemLibrary("curl", .{ .use_pkg_config = .no });
    app.linkSystemLibrary("ical", .{ .use_pkg_config = .no });
    const exe = b.addExecutable(.{ .name = "qualendar", .root_module = app });
    b.installArtifact(exe);
    const tests = b.step("test", "Run unit tests");
    for ([_]*std.Build.Module{ dav, app }) |mod| tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = mod })).step);
}
