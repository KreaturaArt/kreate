//! A story's files watched on disk (watcher.zig, spec §11.3.7): what a save gives and when,
//! and a dev build that links and reloads from it while its story plays. The tests take the
//! time themselves, so none of them waits.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const link_module = @import("link.zig");
const story_module = @import("story.zig");
const watcher_module = @import("watcher.zig");

const Change = watcher_module.Change;
const Watcher = watcher_module.Watcher;
const Story = story_module.Story;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);
const io = testing.io;

const script =
    \\var coins = 5
    \\area shop
    \\    cue stall again
    \\        | Welcome.
    \\        do again ? A moth for {cards.moth.cost}
    \\            coins - cards.moth.cost
    \\        do ? Leave
    \\    end cue
    \\end area
    \\
;
const schema =
    \\/// kreate: enum Card
    \\$ = {:}Entry
    \\struct Entry { cost: int }
    \\
;

/// A story in a temporary folder, a watcher on it, and the time.
const Desk = struct {
    temporary: testing.TmpDir,
    watcher: Watcher,
    now: std.Io.Timestamp,

    fn init(desk: *Desk) !void {
        desk.temporary = testing.tmpDir(.{});
        errdefer desk.temporary.cleanup();
        try desk.save("story.krt", script);
        try desk.save("cards.ziggy", "{ \"moth\": .{ .cost = 2 } }\n");
        try desk.save("cards.ziggy-schema", schema);
        desk.watcher = try .init(testing.allocator, io, desk.temporary.dir, "story", .{});
        desk.now = .now(io, .awake);
    }

    fn deinit(desk: *Desk) void {
        desk.watcher.deinit();
        desk.temporary.cleanup();
    }

    fn save(desk: *Desk, comptime path: []const u8, bytes: []const u8) !void {
        const full_path = "story/" ++ path;
        const folder = comptime std.fs.path.dirnamePosix(full_path).?;
        try desk.temporary.dir.createDirPath(io, folder);
        try desk.temporary.dir.writeFile(io, .{ .sub_path = full_path, .data = bytes });
    }

    /// What a poll gives `after_ms` after the one before.
    fn poll(desk: *Desk, after_ms: u32) !?Change {
        desk.now = desk.now.addDuration(.fromMilliseconds(after_ms));
        return desk.watcher.poll_at(desk.now);
    }

    /// The change that a save gives: nothing when it is seen, then, once it is quiet, all.
    fn settle(desk: *Desk) !?Change {
        try testing.expectEqual(null, try desk.poll(100));
        try testing.expectEqual(null, try desk.poll(50));
        return desk.poll(50);
    }
};

fn expect_paths(paths: []const []const u8, expected: []const []const u8) !void {
    try testing.expectEqual(expected.len, paths.len);
    for (paths, expected) |path, expected_path| {
        try testing.expectEqualStrings(expected_path, path);
    }
}

test "files saved one after another come as one change, once they are quiet" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    try testing.expectEqual(3, desk.watcher.files().len);
    try testing.expectEqual(null, try desk.poll(1000));

    try desk.save("story.krt", script ++ "// more\n");
    try testing.expectEqual(null, try desk.poll(100));
    try testing.expectEqual(null, try desk.poll(60));
    // Another save within the quiet time starts it again.
    try desk.save("cards.ziggy", "{ \"moth\": .{ .cost = 12 } }\n");
    try testing.expectEqual(null, try desk.poll(60));
    try testing.expectEqual(null, try desk.poll(60));
    const change = (try desk.poll(60)).?;
    try expect_paths(change.changed, &.{ "cards.ziggy", "story.krt" });
    try expect_paths(change.added, &.{});
    try expect_paths(change.removed, &.{});
    try testing.expectEqual(3, change.files.len);
    const cards = desk.watcher.bytes_of("cards.ziggy").?;
    try testing.expectEqualStrings("{ \"moth\": .{ .cost = 12 } }\n", cards);
    try testing.expectEqual(null, desk.watcher.bytes_of("deck.ziggy"));
    try testing.expectEqual(null, try desk.poll(1000));
}

test "a save by renaming, a new file and a removed one, and files that aren't the story's" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    // An editor's own files, and the save by renaming one of them.
    try desk.save(".story.krt.swp", "swap");
    try desk.save("story.krt~", script ++ "// more\n");
    try testing.expectEqual(null, try desk.poll(1000));
    const folder = desk.temporary.dir;
    try folder.rename("story/story.krt~", folder, "story/story.krt", io);
    try expect_paths((try desk.settle()).?.changed, &.{"story.krt"});

    try desk.save("town/town.krt", "var visits = 0\n");
    try folder.deleteFile(io, "story/cards.ziggy-schema");
    const change = (try desk.settle()).?;
    try expect_paths(change.changed, &.{});
    try expect_paths(change.added, &.{"town/town.krt"});
    try expect_paths(change.removed, &.{"cards.ziggy-schema"});
}

test "a touched file, and one changed and changed back, give nothing" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    try desk.temporary.dir.setTimestamps(io, "story/story.krt", .{
        .modify_timestamp = .{ .new = .fromNanoseconds(1_000_000_000) },
    });
    try testing.expectEqual(null, try desk.settle());
    try desk.save("story.krt", "// other\n");
    try testing.expectEqual(null, try desk.poll(1000));
    try desk.save("story.krt", script);
    try testing.expectEqual(null, try desk.settle());
    try testing.expectEqual(null, try desk.poll(1000));
}

test "a folder that is gone is an error once, and a change when it is back" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const folder = desk.temporary.dir;
    try folder.rename("story", folder, "away", io);
    // Gone for less than the quiet time, as when a checkout replaces it: no error.
    try testing.expectEqual(null, try desk.poll(100));
    try folder.rename("away", folder, "story", io);
    try testing.expectEqual(null, try desk.settle());

    try folder.rename("story", folder, "away", io);
    try testing.expectError(error.FileNotFound, desk.settle());
    try testing.expectEqual(null, try desk.poll(1000));
    try testing.expectEqual(3, desk.watcher.files().len);
    try folder.rename("away", folder, "story", io);
    try desk.save("story.krt", script ++ "// more\n");
    try expect_paths((try desk.settle()).?.changed, &.{"story.krt"});
}

test "a watcher on a script takes the Ziggy files beside it, and no story is an error" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const folder = desk.temporary.dir;
    var alone: Watcher = try .init(testing.allocator, io, folder, "story/story.krt", .{});
    defer alone.deinit();
    try testing.expectEqual(3, alone.files().len);
    // By the clock, not the test's own time.
    try testing.expectEqual(null, try alone.poll());
    const nothing = Watcher.init(testing.allocator, io, folder, "nowhere", .{});
    try testing.expectError(error.FileNotFound, nothing);
}

/// The link of `files` in memory of `arena`, as a host does it.
fn link(
    arena: std.mem.Allocator,
    files: []const link_module.File,
) !link_module.Linking {
    var needed: u64 = link_module.memory_bytes_before_link(files);
    for (0..2) |_| {
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        return link_module.link(files, memory, &needed) catch continue;
    }
    unreachable;
}

fn title(story: *const Story) []const u8 {
    const menu = &story.run.menu;
    return menu.text_of(menu.lines[story.offered()[0].title].text);
}

test "a half-typed script saved while a story plays: diagnostics, and the story plays on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const linked = (try link(arena, desk.watcher.files())).linked.?;
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try story.start(story.find_area("shop").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    const hash = try story.state_hash();

    try desk.save("story.krt", script ++ "area cellar\n    cue door\n        | {if coins >\n");
    const broken = (try desk.settle()).?;
    const failed = try link(arena, broken.files);
    try testing.expect(failed.failed());
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try failed.write_diagnostics(&writer);
    try testing.expectEqualStrings(
        \\story.krt:10:1: no 'end area' closes this area; it ends at 13:1
        \\story.krt:11:5: no 'end cue' closes this cue; it ends at 13:1
        \\story.krt:12:11: inline logic isn't closed with '}' on its line
        \\
    , writer.buffered());

    // Nothing of the story that plays changed, though the bytes it was linked from are gone.
    try testing.expectEqual(linked, story.linked);
    try testing.expectEqual(hash, try story.state_hash());
    try testing.expectEqualStrings("A moth for 2", title(story));
    try story.pick(0);
    _ = try story.step();
    try testing.expectEqual(3, kreate_testing.value_of(story, "coins").?.whole);

    // The script finished and a price changed, in one save: one change, and one reload.
    try desk.save("story.krt", script ++ "area cellar\nend area\n");
    try desk.save("cards.ziggy", "{ \"moth\": .{ .cost = 31 } }\n");
    const fixed = (try desk.settle()).?;
    const fixed_linked = (try link(arena, fixed.files)).linked.?;
    const memory_bytes = try story.reload_memory_bytes(fixed_linked);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(memory_bytes));
    const reloaded = try story.reload(fixed_linked, memory, &.{});
    try expect_paths(reloaded.changed_data, &.{"cards.ziggy"});
    try testing.expect(desk.watcher.bytes_of(reloaded.changed_data[0]) != null);
    try testing.expectEqual(3, kreate_testing.value_of(story, "coins").?.whole);
    try testing.expectEqualStrings("A moth for 31", title(story));
}
