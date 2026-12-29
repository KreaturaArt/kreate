//! The visits that histories count (state.zig, spec §8.1.3, §8.3.3–4): a character's side cue
//! has no area and counts each area's it joins, across a reset, a save and a patch. The tests
//! play the side cue and take its option themselves.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate_testing = @import("testing.zig");
const options = @import("options.zig");
const run_module = @import("run.zig");
const state_module = @import("state.zig");
const story_module = @import("story.zig");

const Entry = compiler.story_files.Entry;
const Heap = runtime.values.Heap;
const Story = story_module.Story;
const Visit = state_module.Visit;

const no_heap: Heap = .{ .words = &.{} };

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

/// The one side cue's record, and its option's.
fn wave(story: *const Story) u32 {
    for (story.linked.tables.cues, 0..) |cue, record| {
        if (cue.flags.side) return @intCast(record);
    }
    unreachable;
}

fn begin(story: *Story, area: []const u8) !void {
    if (!story.idle()) try story.stop();
    try story.start(story.find_area(area).?, &.{}, &no_heap);
}

/// Whether the side cue's rows are due and its option is offered in the area that plays.
fn expect_due(story: *Story, rows: bool, option: bool) !void {
    const cue = wave(story);
    try testing.expectEqual(rows, run_module.rows_due(story, cue));
    const offers = story.linked.tables.cues[cue].offers;
    try testing.expectEqual(option, try options.would_collect(story, offers));
}

fn join_and_pick(story: *Story) void {
    const cue = wave(story);
    run_module.count_play(story, cue);
    const offers = story.linked.tables.cues[cue].offers;
    options.count_pick(story, story.linked.tables.offers[offers.start].index);
}

fn expect_counts(story: *Story, expected: []const u8) !void {
    _ = try story.step();
    const output = &story.run.output;
    try testing.expectEqualStrings(expected, output.text_of(output.lines[0].text));
}

test "a character's side cue counts each area's visits, two of the same number apart" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try story_of(arena_state.allocator(), both);
    try begin(story, "map.dock");
    try expect_due(story, true, true);
    join_and_pick(story);
    try expect_due(story, false, false);
    run_module.count_play(story, wave(story));
    try expect_counts(story, "2 of 2");

    // The mill's first visit isn't the dock's.
    try begin(story, "map.mill");
    try expect_due(story, true, true);
    join_and_pick(story);
    try expect_due(story, false, false);
    try expect_counts(story, "1 of 3");

    // The dock's second: the cue joined the mill last, whose latest visit it counts still.
    try begin(story, "map.dock");
    try expect_due(story, true, true);
    try expect_counts(story, "1 of 3");
}

test "a reset of the area forgets the visit, not the counts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try story_of(arena_state.allocator(), both);
    try begin(story, "map.dock");
    join_and_pick(story);
    try story.stop();
    try story.reset(&.{"map"});
    // The dock's first visit again, and another than the one before the reset.
    try begin(story, "map.dock");
    try testing.expectEqual(1, story.state.areas[story.state.area].visits);
    try expect_due(story, true, true);
    try expect_counts(story, "0 of 1");

    // A reset of the character's folder clears its cue, whichever area it joined.
    join_and_pick(story);
    try story.stop();
    try story.reset(&.{"people"});
    try begin(story, "map.mill");
    try expect_counts(story, "0 of 0");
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
    try begin(story, "map.dock");
    join_and_pick(story);
    const bytes = try saved(arena, story);
    const loaded = try story_of(arena, both);
    try testing.expectEqual(0, (try loaded.load_state(bytes, &.{})).dropped_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    const dock = loaded.find_area("map.dock").?;
    const visit: Visit = .{ .area = dock, .number = 1 };
    try testing.expectEqual(visit, loaded.state.cues[wave(loaded)].visit);
    try expect_due(loaded, false, false);

    // Without the dock, its run, area, cue and option are dropped, and the visit with them.
    const patched = try story_of(arena, .{ .path = "map/map.krt", .bytes = mill });
    try testing.expectEqual(4, (try patched.load_state(bytes, &.{})).dropped_count);
    try begin(patched, "map.mill");
    try expect_due(patched, true, true);
    try expect_counts(patched, "0 of 1");
    const again = try saved(arena, patched);
    _ = try patched.load_state(again, &.{});
    try testing.expectEqualSlices(u8, again, try saved(arena, patched));
}

test "`seen` marks a character's side cue without an area" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try story_of(arena_state.allocator(), both);
    try story.mark_seen("people.pip.wave");
    try begin(story, "map.dock");
    try expect_due(story, true, true);
    try expect_counts(story, "0 of 1");
}
