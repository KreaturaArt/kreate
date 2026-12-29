//! The visits that histories count (state.zig, spec §8.1.3, §8.3.3–4): a character's side cue
//! has no area and counts each area's it joins, across a reset, a save and a patch.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const state_module = @import("state.zig");
const story_module = @import("story.zig");

const Entry = compiler.story_files.Entry;
const Story = story_module.Story;
const Visit = state_module.Visit;

const people: Entry = .{ .path = "people/people.krt", .bytes =
    \\character pip
    \\    | Pip
    \\    cue wave side
    \\        | Pip waves.
    \\        do back ? Wave back
    \\    end cue
    \\end character
    \\
};
const counts =
    \\        | {@this_visit(people.pip.wave)} of {@times(people.pip.wave)}
    \\        with people.pip.wave
    \\        do again ? Wait
    \\    end cue
    \\end area
    \\
;
const story_file: Entry = .{ .path = "story.krt", .bytes = "var kept = 0\n" };
const mill = "area mill\n    cue wheel again\n" ++ counts;
const both: Entry = .{
    .path = "map/map.krt",
    .bytes = "area dock\n    cue quay again\n" ++ counts ++ mill,
};

fn story_of(arena: std.mem.Allocator, map: Entry) !*Story {
    const entries = try arena.dupe(Entry, &.{ people, map, story_file });
    return kreate_testing.story_of(arena, try kreate_testing.link(arena, entries), .unbound);
}

/// A run from `area` with `picks`, as a transcript; the run before it is stopped.
fn expect_visit(
    arena: std.mem.Allocator,
    story: *Story,
    area: []const u8,
    picks: []const u32,
    expected: []const u8,
) !void {
    if (!story.idle()) try story.stop();
    const text = try kreate_testing.transcript(arena, story, area, picks);
    try testing.expectEqualStrings(expected, text);
}

/// After the counts: a visit in which the side cue's rows and its option are new.
const new_visit =
    \\
    \\Pip waves.
    \\= menu
    \\  1. Wave back
    \\  2. Wait
    \\
;

test "a character's side cue counts each area's visits, two of the same number apart" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of(arena, both);
    try expect_visit(arena, story, "map.dock", &.{1}, "0 of 0" ++ new_visit ++
        \\> 1
        \\1 of 1
        \\= menu
        \\  1. Wait
        \\
    );
    // The mill's first visit isn't the dock's, which the cue joined last.
    try expect_visit(arena, story, "map.mill", &.{ 1, 1 }, "2 of 2" ++ new_visit ++
        \\> 1
        \\1 of 3
        \\= menu
        \\  1. Wait
        \\> 1
        \\2 of 4
        \\= menu
        \\  1. Wait
        \\
    );
    // The dock's second.
    try expect_visit(arena, story, "map.dock", &.{}, "3 of 5" ++ new_visit);
}

test "a reset of the area forgets the visit, not the counts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of(arena, both);
    try expect_visit(arena, story, "map.dock", &.{}, "0 of 0" ++ new_visit);
    try story.stop();
    try story.reset(&.{"map"});
    // The dock's first visit again, and another than the one before the reset.
    try expect_visit(arena, story, "map.dock", &.{}, "0 of 1" ++ new_visit);
    try testing.expectEqual(1, story.state.areas[story.state.area].visits);

    // A reset of the character's folder clears its cue, whichever area it joined.
    try story.stop();
    try story.reset(&.{"people"});
    try expect_visit(arena, story, "map.mill", &.{}, "0 of 0" ++ new_visit);
}

fn saved(arena: std.mem.Allocator, story: *const Story) ![]const u8 {
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try story.save_state(&bytes.writer);
    return bytes.written();
}

test "a save names the joined area; one that a patch removed is forgotten" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of(arena, both);
    _ = try kreate_testing.transcript(arena, story, "map.dock", &.{1});
    const bytes = try saved(arena, story);
    const loaded = try story_of(arena, both);
    try testing.expectEqual(0, (try loaded.load_state(bytes, &.{})).dropped_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    const dock = loaded.find_area("map.dock").?;
    const visit: Visit = .{ .area = dock, .number = 1 };
    for (loaded.linked.tables.cues, loaded.state.cues) |cue, history| {
        if (cue.flags.side) try testing.expectEqual(visit, history.visit);
    }

    // Without the dock, its run, area, cue and option are dropped, and the visit with them.
    const patched = try story_of(arena, .{ .path = "map/map.krt", .bytes = mill });
    try testing.expectEqual(4, (try patched.load_state(bytes, &.{})).dropped_count);
    try expect_visit(arena, patched, "map.mill", &.{}, "0 of 2" ++ new_visit);
    const again = try saved(arena, patched);
    _ = try patched.load_state(again, &.{});
    try testing.expectEqualSlices(u8, again, try saved(arena, patched));
}

test "`seen` marks a character's side cue without an area" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of(arena, both);
    try story.mark_seen("people.pip.wave");
    try expect_visit(arena, story, "map.dock", &.{}, "0 of 1" ++ new_visit);
}
