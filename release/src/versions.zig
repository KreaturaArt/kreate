//! The one version of everything that is released, which each part's own files have, as their
//! tools ask for it: whether all say the same, and a new one for all at once.

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const Run = @import("run.zig").Run;

const Place = struct {
    path: []const u8,
    /// What stands before the version, in quotes.
    before: []const u8,
    /// How often the file has it: the first ones are ours, and any later ones of packages.
    count: u32 = 1,
};

const zon = ".version = \"";
const json = "\"version\": \"";

/// The grammars aren't among them: nothing is released of them alone, and their version stands in
/// what tree-sitter generates.
pub const places = [_]Place{
    .{ .path = "build.zig.zon", .before = zon },
    .{ .path = "kreate/build.zig.zon", .before = zon },
    .{ .path = "godot-kreate/build.zig.zon", .before = zon },
    .{ .path = "fizzy-kreate/build.zig.zon", .before = zon },
    .{ .path = "fizzy-kreate/plugin.zig.zon", .before = zon },
    .{ .path = "kreate-app/build.zig.zon", .before = zon },
    .{ .path = "editors/vscode/package.json", .before = json },
    .{ .path = "editors/vscode/package-lock.json", .before = json, .count = 2 },
};

/// The version, which has to be the same in every place.
pub fn current(run: *Run, folder: Io.Dir) ![]const u8 {
    var version: []const u8 = "";
    for (places) |place| {
        const text = try run.read(folder, place.path);
        var from: u64 = 0;
        for (0..place.count) |_| {
            const found = try find(run, place, text, from);
            from = found.end;
            const here = text[found.start..found.end];
            if (version.len == 0) version = here;
            if (!std.mem.eql(u8, version, here)) {
                return run.refuse("{s} has version {s}, but {s} has {s}", .{
                    places[0].path, version, place.path, here,
                });
            }
        }
    }
    if (!is_version(version)) {
        return run.refuse("the version is '{s}', not one as 1.2.3", .{version});
    }
    return version;
}

pub fn change(run: *Run, folder: Io.Dir, version: []const u8) ![]const u8 {
    if (!is_version(version)) return run.refuse("'{s}' is no version as 1.2.3", .{version});
    for (places) |place| {
        const text = try run.read(folder, place.path);
        var changed: std.ArrayList(u8) = .empty;
        var from: u64 = 0;
        for (0..place.count) |_| {
            const found = try find(run, place, text, from);
            try changed.print(run.arena, "{s}{s}", .{ text[from..found.start], version });
            from = found.end;
        }
        try changed.appendSlice(run.arena, text[from..]);
        try run.write(folder, place.path, changed.items);
    }
    return run.print("everything has version {s}", .{version});
}

const Found = struct { start: u64, end: u64 };

fn find(run: *Run, place: Place, text: []const u8, from: u64) !Found {
    assert(from <= text.len);
    if (std.mem.indexOfPos(u8, text, from, place.before)) |before| {
        const start = before + place.before.len;
        if (std.mem.indexOfScalarPos(u8, text, start, '"')) |end| {
            return .{ .start = start, .end = end };
        }
    }
    return run.refuse("{s} has no version", .{place.path});
}

/// Three numbers and nothing behind them: the tag is read by Ziggy's build too, by way of
/// `git describe`, and it can't take a `v1.2.3-beta`.
pub fn is_version(text: []const u8) bool {
    const version = std.SemanticVersion.parse(text) catch return false;
    return version.pre == null and version.build == null;
}
