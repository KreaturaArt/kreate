//! Kreate, the app, in a release: an installer for each system, and the two files beside it by
//! which a Kreate that is installed finds its next version and fetches it.

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const Output = @import("output.zig").Output;
const Run = @import("run.zig").Run;

pub const System = struct {
    /// fizzy's name for it, which stands in the app too: it looks for the files that have it.
    channel: []const u8,
    /// The installer's public name, as of fizzy's own installers.
    name: []const u8,
    extension: []const u8,
};

pub const systems = [_]System{
    .{ .channel = "arm64-linux", .name = "linux_arm64", .extension = ".AppImage" },
    .{ .channel = "x86-64-linux", .name = "linux_x86_64", .extension = ".AppImage" },
    .{ .channel = "arm64-macos", .name = "macos_arm64", .extension = ".pkg" },
    .{ .channel = "x86-64-macos", .name = "macos_x86_64", .extension = ".pkg" },
    .{ .channel = "arm64-windows", .name = "windows_arm64", .extension = ".exe" },
    .{ .channel = "x86-64-windows", .name = "windows_x86_64", .extension = ".exe" },
};

const entries_max = 64;

pub fn gather(run: *Run, parts: Io.Dir, output: *Output) !void {
    for (systems) |system| {
        const path = try run.print("kreate-app-{s}", .{system.channel});
        const folder = parts.openDir(run.io, path, .{ .iterate = true }) catch |failure| {
            return run.refuse("can't open {s}: {t}", .{ path, failure });
        };
        defer folder.close(run.io);
        const installer = try find_installer(run, folder, path, system);
        try output.add(
            try run.print("kreate_{s}{s}", .{ system.name, system.extension }),
            try run.read(folder, installer),
        );

        // The app looks for these by the names that they have.
        const package = try run.print("kreate-{s}-{s}-full.nupkg", .{
            output.version, system.channel,
        });
        try output.add(package, try run.read(folder, package));
        const feed = try run.print("releases.{s}.json", .{system.channel});
        const text = try run.read(folder, feed);
        if (std.mem.indexOf(u8, text, package) == null) {
            return run.refuse("{s}/{s} doesn't have {s}", .{ path, feed, package });
        }
        try output.add(feed, text);
    }
}

/// The one file in the folder with the installers' ending.
fn find_installer(run: *Run, folder: Io.Dir, path: []const u8, system: System) ![]const u8 {
    assert(system.extension[0] == '.');
    var found: ?[]const u8 = null;
    var entries = folder.iterate();
    for (0..entries_max) |_| {
        const entry = entries.next(run.io) catch |failure| {
            return run.refuse("can't read {s}: {t}", .{ path, failure });
        } orelse break;
        if (!std.mem.endsWith(u8, entry.name, system.extension)) continue;
        if (found) |first| {
            return run.refuse("{s} has two installers, {s} and {s}", .{ path, first, entry.name });
        }
        found = try run.arena.dupe(u8, entry.name);
    }
    return found orelse run.refuse("{s} has no installer", .{path});
}
