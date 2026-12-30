//! Every option of a linked story by its record (spec §11.1.1): a host that names the picks it
//! recorded lists each option's path and key when it loads the story, before anything runs.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;

const source =
    \\character pip
    \\    | Pip
    \\    cue offers side
    \\        do drink ? Offer a drink
    \\        do ? Say nothing
    \\    end cue
    \\end character
    \\
    \\area a
    \\    cue asked
    \\        ask
    \\            do yes ? Yes
    \\            do ? No
    \\            do ? No
    \\        end ask
    \\        go b
    \\    end cue
    \\end area
    \\
    \\area b
    \\    cue fog side
    \\        do ? Wait for the fog
    \\    end cue
    \\    cue pier
    \\        do haggle ? Haggle
    \\        do ? Leave
    \\            needs false
    \\        do ? Leave
    \\        do ? Leave
    \\            finish
    \\        with fog, pip.offers
    \\        do
    \\            finish
    \\    end cue
    \\end area
    \\
;

/// Adds the options of the menu that waits to `keys`, by their records.
fn take_offered(story: *const Story, keys: []?u64) !void {
    for (story.offered()) |offered| {
        try testing.expect(offered.option < keys.len);
        keys[offered.option] = offered.key;
    }
}

test "§11.1.1: every option's path and key, from a story that never started" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &.{.{ .path = "story.krt", .bytes = source }});
    const unstarted = try kreate_testing.story_of(arena, linked, .unbound);
    const count = unstarted.option_count();
    const keys = try arena.alloc(u64, count);
    var paths: std.StringHashMapUnmanaged(u32) = .empty;
    var written: std.Io.Writer.Allocating = .init(arena);
    for (keys, 0..) |*key, index| {
        const option: u32 = @intCast(index);
        var path: std.Io.Writer.Allocating = .init(arena);
        try unstarted.write_option_path(option, &path.writer);
        key.* = unstarted.option_key(option);
        // What a host works out that has only the path.
        try testing.expectEqual(std.hash.Wyhash.hash(0, path.written()), key.*);
        try testing.expectEqual(null, try paths.fetchPut(arena, path.written(), option));
        try written.writer.print("{s}\n", .{path.written()});
    }
    try testing.expectEqualStrings(
        \\pip.drink
        \\pip.offers.~c01bc0a9d46c29a1
        \\a.yes
        \\a.asked.~d78d1941ed3ab8b2
        \\a.asked.~d78d1941ed3ab8b2, 2
        \\b.fog.~ab0b0d919ce11430
        \\b.haggle
        \\b.pier.~220e355b62f36979
        \\b.pier.~220e355b62f36979, 2
        \\b.pier.~220e355b62f36979, 3
        \\b.pier, fallback 1
        \\
    , written.written());
    // Same titles in one cue are told apart by their place.
    for (keys, 0..) |key, index| {
        try testing.expectEqual(index, std.mem.indexOfScalar(u64, keys, key).?);
    }
    try testing.expect(unstarted.idle());

    // A menu that waits offers each with that key.
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    const offered = try arena.alloc(?u64, count);
    @memset(offered, null);
    try story.start(story.find_area("a").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    try take_offered(story, offered);
    try story.pick(0);
    _ = try story.step();
    try take_offered(story, offered);
    var offered_count: u32 = 0;
    for (offered, keys) |maybe_key, key| {
        offered_count += @intFromBool(maybe_key != null);
        if (maybe_key) |own| try testing.expectEqual(key, own);
    }
    // All but the one whose `needs` fails, and the fallback, which no menu shows.
    try testing.expectEqual(count - 2, offered_count);
}
