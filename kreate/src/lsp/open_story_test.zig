//! A story linked again and again (open_story.zig) is the one `kreate.link` gives.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Budget = @import("budget.zig").Budget;
const open_story = @import("open_story.zig");
const Reserved = @import("reserved.zig").Reserved;

const Entry = compiler.story_files.Entry;
const Link = open_story.Link;
const OpenStory = open_story.OpenStory;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const linked_image = compiler.linked_image;

const sample_stories = [_][]const u8{
    "00_showcase.krt", "01_last_ferry.krt", "02_market_days", "03_lighthouse_night",
    "cabin",           "cardgame-workflow", "road",           "stair",
    "story",
};

/// The image of the story that `kreate.link` links from the files.
fn image_of_files(arena: std.mem.Allocator, files: []const Entry) ![]const u8 {
    const memory = try arena.alignedAlloc(u8, alignment, 64 * 1024 * 1024);
    var needed: u64 = 0;
    const linking = try kreate.link(files, memory, &needed);
    return image_of(arena, linking.linked.?);
}

fn image_of(arena: std.mem.Allocator, linked: *const kreate.Linked) ![]const u8 {
    const bytes = try arena.alloc(u8, @intCast(linked_image.image_bytes(linked)));
    var writer: std.Io.Writer = .fixed(bytes);
    try linked_image.write(linked, &writer);
    return writer.buffered();
}

fn expect_link(arena: std.mem.Allocator, link: *const Link, files: []const Entry) !void {
    try testing.expectEqualStrings("", try said_of(arena, link));
    try testing.expect(link.worked());
    const image = try image_of(arena, &link.linking.?.story.?);
    try testing.expectEqualSlices(u8, try image_of_files(arena, files), image);
}

/// What a link says is wrong.
fn said_of(arena: std.mem.Allocator, link: *const Link) ![]const u8 {
    var writer: std.Io.Writer.Allocating = .init(arena);
    try link.imported.sink.write(&writer.writer);
    return writer.written();
}

/// A story at no place on the disk, whose files only the test gives.
fn open_nowhere(story: *OpenStory, reserved: *const Reserved, script: ?[]const u8) void {
    story.open(reserved.stories[0], .{ .root = "/none/", .script = script }, .{}, .zero);
}

test "after a change to one file, the story is the one its files link to" {
    var reserved: Reserved = try .init(64);
    defer reserved.deinit();
    const budget = reserved.budget();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    for (sample_stories) |path| {
        _ = arena_state.reset(.retain_capacity);
        const arena = arena_state.allocator();
        const walked = try compiler.story_walk.walk(testing.io, arena, samples, path);
        const files = try arena.dupe(Entry, walked);
        var story: OpenStory = undefined;
        const is_script = std.mem.endsWith(u8, path, ".krt");
        open_nowhere(&story, &reserved, if (is_script) path else null);
        defer story.close();
        try expect_link(arena, try story.relink(&budget.scratch, files, 1), files);
        const units_count = story.units.count();
        try testing.expect(units_count > 0);
        // Every file in its turn, and the links lie beside each other in the story's memory.
        for (files) |*file| {
            if (compiler.story_files.kind_of(file.path) != .script) continue;
            file.bytes = try std.mem.concat(arena, u8, &.{ file.bytes, "\n// Changed.\n" });
            var sink: compiler.story_diagnostics.Sink = .init(budget.scratch.diagnostics);
            story.read_script(&budget.scratch, file.*, &sink);
            try testing.expectEqual(0, sink.total());
            const before = story.linked.?;
            const link = try story.relink(&budget.scratch, files, 2);
            try testing.expect(link.start >= before.end or link.end <= before.start);
            try expect_link(arena, link, files);
            try testing.expectEqual(link, story.linked.?);
        }
        try testing.expectEqual(units_count, story.units.count());
    }
}

test "a story that doesn't link leaves the last one that did" {
    var reserved: Reserved = try .init(16);
    defer reserved.deinit();
    const budget = reserved.budget();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var story: OpenStory = undefined;
    open_nowhere(&story, &reserved, null);
    defer story.close();
    const good = [_]Entry{
        .{ .path = "story.krt", .bytes = "var a = 1\n" },
        .{ .path = "b/b.krt", .bytes = "var c = 1\n" },
    };
    const linked = try story.relink(&budget.scratch, &good, 3);
    try expect_link(arena_state.allocator(), linked, &good);
    try testing.expectEqual(2, story.units.count());
    const cases = [_]Entry{
        // A syntax error, and a name nothing has.
        .{ .path = "story.krt", .bytes = "var = 1\n" },
        .{ .path = "story.krt", .bytes = "area a\ncue d\n| Hi.\ngo gone\nend cue\nend area\n" },
    };
    for (cases) |bad| {
        const failed = try story.relink(&budget.scratch, &.{ bad, good[1] }, 4);
        try testing.expect(!failed.worked());
        try testing.expect(failed.imported.sink.total() > 0);
        try testing.expectEqual(linked, story.linked.?);
        try expect_link(arena_state.allocator(), linked, &good);
    }
    // The unit of a file that is gone goes too.
    const link = try story.relink(&budget.scratch, good[0..1], 5);
    try testing.expect(link.worked());
    try testing.expectEqual(1, story.units.count());
}

test "a story too big for two links keeps one, and too big for one isn't linked" {
    var reserved: Reserved = try .init(16);
    defer reserved.deinit();
    const budget = reserved.budget();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var story: OpenStory = undefined;
    open_nowhere(&story, &reserved, null);
    defer story.close();
    // What a comment takes is its bytes' copy alone, once its script is read.
    const long = try arena.alloc(u8, 1024 * 1024);
    @memset(long, '/');
    var files: [14]Entry = undefined;
    for (&files, 0..) |*file, index| {
        const path = try std.fmt.allocPrint(arena, "z{d}/z.krt", .{index});
        file.* = .{ .path = path, .bytes = long };
        var sink: compiler.story_diagnostics.Sink = .init(budget.scratch.diagnostics);
        story.read_script(&budget.scratch, file.*, &sink);
    }
    files[0] = .{ .path = "story.krt", .bytes = "var a = 1\n" };
    const first = try story.relink(&budget.scratch, files[0..8], 6);
    try testing.expect(first.worked());
    const second = try story.relink(&budget.scratch, files[0..8], 7);
    try testing.expect(second.worked());
    try testing.expectEqual(0, second.start);
    try testing.expectEqual(second, story.linked.?);
    const result = story.relink(&budget.scratch, &files, 8);
    // The whole result would be printed by `expectError`.
    try testing.expect(std.meta.isError(result));
    try testing.expect(story.needed_bytes > 13 * 1024 * 1024);
}
