//! Which script's story a story test is of (spec §11.2.1): the test stands in the folder `tests`
//! of the story's folder, or of the folder of a story of one file, whose name its own begins with.

const std = @import("std");
const assert = std.debug.assert;
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Dir = std.Io.Dir;

const extension = ".krtest";
const root_scripts = [_][]const u8{ "story.krt", "story.kreate" };
/// More files than a story has: one beside many others is found among the first.
const entries_max = 4 * 4096;

pub const Buffer = [path_bytes_max]u8;

pub fn is_test(path: []const u8) bool {
    return std.mem.endsWith(u8, path, extension);
}

/// The path of a script of the story of the test at `path`, or null where there is none.
pub fn find(io: std.Io, path: []const u8, buffer: *Buffer) ?[]const u8 {
    if (!is_test(path)) return null;
    const folder = std.fs.path.dirname(path) orelse return null;
    if (!std.mem.eql(u8, std.fs.path.basename(folder), "tests")) return null;
    const root = std.fs.path.dirname(folder) orelse return null;
    var dir = Dir.cwd().openDir(io, root, .{ .iterate = true }) catch return null;
    defer dir.close(io);
    for (root_scripts) |name| {
        const stat = dir.statFile(io, name, .{}) catch continue;
        if (stat.kind != .directory) return join(buffer, root, name);
    }
    return longest(io, dir, root, std.fs.path.basename(path), buffer);
}

/// Of the scripts whose names the test's begins with, the one with the longest: `fair_night.krt`
/// rather than `fair.krt` for `fair_night_haggled.krtest`.
fn longest(io: std.Io, dir: Dir, root: []const u8, name: []const u8, buffer: *Buffer) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_len: usize = 0;
    var iterator = dir.iterate();
    for (0..entries_max) |_| {
        const child = (iterator.next(io) catch null) orelse break;
        if (child.kind == .directory) continue;
        const stem = std.fs.path.stem(child.name);
        const is_script = std.mem.endsWith(u8, child.name, ".krt") or
            std.mem.endsWith(u8, child.name, ".kreate");
        if (!is_script or stem.len <= best_len or !std.mem.startsWith(u8, name, stem)) continue;
        best = join(buffer, root, child.name) orelse continue;
        best_len = stem.len;
    }
    return best;
}

fn join(buffer: *Buffer, root: []const u8, name: []const u8) ?[]const u8 {
    assert(name.len > 0);
    return std.fmt.bufPrint(buffer, "{s}{c}{s}", .{ root, std.fs.path.sep, name }) catch null;
}

const testing = std.testing;

test "the script of a story test" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    for ([_][]const u8{ "one/tests", "many/tests" }) |path| {
        try temporary.dir.createDirPath(testing.io, path);
    }
    for ([_][]const u8{
        "one/fair.krt", "one/fair_night.krt", "one/fair_night_x.txt", "many/story.krt",
        "many/a.krt",
    }) |path| try temporary.dir.writeFile(testing.io, .{ .sub_path = path, .data = "" });
    const root = try temporary.dir.realPathFileAlloc(testing.io, ".", arena);
    const cases = [_]struct { []const u8, ?[]const u8 }{
        .{ "one/tests/fair_x.krtest", "one/fair.krt" },
        .{ "one/tests/fair_night_x.krtest", "one/fair_night.krt" },
        .{ "one/tests/market.krtest", null },
        .{ "many/tests/a.krtest", "many/story.krt" },
        .{ "many/a.krtest", null },
        .{ "many/tests/a.ziggy", null },
        .{ "none/tests/a.krtest", null },
    };
    for (cases) |case| {
        var buffer: Buffer = undefined;
        const path = try std.fs.path.join(arena, &.{ root, case[0] });
        const found = find(testing.io, path, &buffer);
        const wanted = case[1] orelse {
            try testing.expectEqual(null, found);
            continue;
        };
        const expected = try std.fs.path.join(arena, &.{ root, wanted });
        try testing.expectEqualStrings(expected, found.?);
    }
}
