//! Resets (resets.zig, spec §8.12): `@reset(map)` and a host's `reset(paths)` set back
//! everything under the folders named, and nothing else.

const std = @import("std");
const testing = std.testing;
const limits = @import("core").limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Heap = runtime.values.Heap;
const Entry = compiler.story_files.Entry;

const no_heap: Heap = .{ .words = &.{} };

const files = [_]Entry{
    .{ .path = "map/deep/deep.krt", .bytes =
    \\var deeper = 5
    \\
    },
    .{ .path = "map/map.krt", .bytes =
    \\var fires_rested = 0
    \\character ferryman
    \\    | Ferryman
    \\    var paid = false
    \\end character
    \\area ferry
    \\    var toll = 10
    \\    cue first once
    \\        | The ferry.
    \\        fires_rested + 1
    \\    end cue
    \\    cue lines again
    \\        | The river is {@stopping: cold / colder}.
    \\        do again ? Wait
    \\    end cue
    \\end area
    \\
    },
    .{ .path = "other/other.krt", .bytes =
    \\var kept = 0
    \\
    },
    .{ .path = "story.krt", .bytes =
    \\var attempts = 0
    \\area begin
    \\    cue c again
    \\        @reset(map)
    \\        attempts + 1
    \\        | Attempt {attempts}.
    \\    end cue
    \\end area
    \\
    },
};

fn story_of_files(arena: std.mem.Allocator) !*Story {
    const entries = try arena.dupe(Entry, &files);
    const linked = try kreate_testing.link(arena, entries);
    return kreate_testing.story_of(arena, linked, .unbound);
}

/// A visit of `ferry` and a pick, then a stop.
fn visit_ferry(story: *Story, writer: *std.Io.Writer) !void {
    try story.start(story.find_area("map.ferry").?, &.{}, &no_heap);
    try kreate_testing.write_steps(story, writer, &.{1});
    try story.stop();
}

test "`@reset` sets back everything under the folder, and nothing outside it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of_files(arena);
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    try visit_ferry(story, writer);
    try story.set_value("map.ferryman.paid", .{ .truth = true }, &no_heap);
    try story.set_value("map.deep.deeper", .{ .whole = 9 }, &no_heap);
    try story.set_value("other.kept", .{ .whole = 3 }, &no_heap);
    const pick = story.state.pick;
    const ferry = story.find_area("map.ferry").?;
    const stream = story.state.streams[ferry];
    try testing.expectEqual(1, kreate_testing.value_of(story, "map.fires_rested").?.whole);
    try testing.expectEqual(10, kreate_testing.value_of(story, "map.ferry.toll").?.whole);
    _ = try kreate_testing.transcript(arena, story, "begin", &.{});
    // The map's variables, histories and variation sites are as at the start.
    try testing.expectEqual(0, kreate_testing.value_of(story, "map.fires_rested").?.whole);
    try testing.expectEqual(false, kreate_testing.value_of(story, "map.ferryman.paid").?.truth);
    try testing.expectEqual(5, kreate_testing.value_of(story, "map.deep.deeper").?.whole);
    try testing.expectEqual(null, kreate_testing.value_of(story, "map.ferry.toll"));
    try testing.expectEqual(0, story.state.areas[ferry].visits);
    // Outside it, and the pick number and streams, nothing changed.
    try testing.expectEqual(3, kreate_testing.value_of(story, "other.kept").?.whole);
    try testing.expectEqual(1, kreate_testing.value_of(story, "attempts").?.whole);
    try testing.expectEqual(pick, story.state.pick);
    try testing.expectEqual(stream, story.state.streams[ferry]);
    try visit_ferry(story, writer);
    try testing.expectEqualStrings(
        \\The ferry.
        \\The river is cold.
        \\= menu
        \\  1. Wait
        \\> 1
        \\The river is colder.
        \\= menu
        \\  1. Wait
        \\The ferry.
        \\The river is cold.
        \\= menu
        \\  1. Wait
        \\> 1
        \\The river is colder.
        \\= menu
        \\  1. Wait
        \\
    , text.written());
}

test "a host resets folders by path while the story idles" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of_files(arena);
    try story.set_value("map.deep.deeper", .{ .whole = 9 }, &no_heap);
    try story.set_value("map.fires_rested", .{ .whole = 2 }, &no_heap);
    try story.set_value("other.kept", .{ .whole = 3 }, &no_heap);
    try story.reset(&.{"map.deep"});
    try testing.expectEqual(5, kreate_testing.value_of(story, "map.deep.deeper").?.whole);
    try testing.expectEqual(2, kreate_testing.value_of(story, "map.fires_rested").?.whole);
    try story.reset(&.{ "map", "other" });
    try testing.expectEqual(0, kreate_testing.value_of(story, "map.fires_rested").?.whole);
    try testing.expectEqual(0, kreate_testing.value_of(story, "other.kept").?.whole);
    try testing.expectError(error.UnknownPath, story.reset(&.{"harbour"}));
    try testing.expectError(error.UnknownPath, story.reset(&.{"map.ferry"}));
    try testing.expectError(error.UnknownPath, story.reset(&.{""}));
    try story.start(story.find_area("map.ferry").?, &.{}, &no_heap);
    try testing.expectError(error.RunActive, story.reset(&.{"other"}));
}

/// The run is in `table`, whose cue a side cue written outside the folder joins.
const table_files = [_]Entry{
    .{ .path = "story.krt", .bytes =
    \\enum Moment: .knock
    \\on happen(.knock): door
    \\character wick
    \\    | Wick
    \\    cue sweep side
    \\        @reset(table)
    \\    end cue
    \\end character
    \\area door
    \\    cue c again
    \\        | Knock.
    \\    end cue
    \\end area
    \\area hall
    \\    cue c again
    \\        do again ? Sweep
    \\            @reset(table)
    \\            | Swept.
    \\    end cue
    \\end area
    \\
    },
    .{ .path = "table/table.krt", .bytes =
    \\var cards = 3
    \\area game
    \\    cue c
    \\        cards - 1
    \\        | {cards} cards.
    \\        with wick.sweep
    \\    end cue
    \\end area
    \\
    },
};

test "§8.12.3, §13.3.8: a reset of the current area's folder fails the step" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try arena.dupe(Entry, &table_files);
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    const actual = try kreate_testing.transcript(arena, story, "table.game", &.{});
    try testing.expectEqualStrings(
        \\2 cards.
        \\= error ResetCurrentArea in wick.sweep
        \\
    , actual);
    // Nothing was set back, and the story idles.
    try testing.expectEqual(2, kreate_testing.value_of(story, "table.cards").?.whole);
    try testing.expect(story.idle());
    // The host sets the folder back now.
    try story.reset(&.{"table"});
    try testing.expectEqual(3, kreate_testing.value_of(story, "table.cards").?.whole);
}

test "§8.12.2: the event queue stays after a reset" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try arena.dupe(Entry, &table_files);
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try story.start(story.find_area("hall").?, &.{}, &no_heap);
    _ = try story.step();
    try testing.expectEqual(.queued, try story.happen("knock", .{}));
    try story.pick(0);
    _ = try story.step();
    try testing.expectEqual(1, story.run.queue_count);
    try story.stop();
    // The run's end answers it.
    try testing.expect(!story.idle());
    try testing.expectEqual(story.find_area("door").?, story.state.area);
}

test "§13.1: a host resets at most 16 folders in one call" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try story_of_files(arena_state.allocator());
    const paths: [limits.folders_per_reset_max + 1][]const u8 = @splat("other");
    try story.set_value("other.kept", .{ .whole = 3 }, &no_heap);
    try testing.expectError(error.ResetLimit, story.reset(&paths));
    try testing.expectEqual(3, kreate_testing.value_of(story, "other.kept").?.whole);
    try story.reset(paths[1..]);
    try testing.expectEqual(0, kreate_testing.value_of(story, "other.kept").?.whole);
}
