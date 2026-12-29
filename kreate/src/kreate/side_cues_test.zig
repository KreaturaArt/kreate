//! Side cues (run.zig, options.zig, spec §4.7.5, §8.5.4–5): their rows after a cue's own,
//! their options where its `with` line stands, an `ask` and a waiting use in their rows, and
//! the joins that a save, a bark and a set keep until the pick (decision 52).

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const limits = @import("core").limits;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Entry = compiler.story_files.Entry;
const Story = story_module.Story;
const Host = story_module.Host;

const no_heap: Heap = .{ .words = &.{} };

fn expect_transcript(source: []const u8, picks: []const u32, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const actual = try kreate_testing.transcript(arena, story, "a", picks);
    try testing.expectEqualStrings(expected, actual);
}

test "side cues join after the cue's own rows, in the `with` lines' order, if `needs` hold" {
    try expect_transcript(
        \\var fog = false
        \\area a
        \\    cue second side
        \\        | Second, {@times(second)} time, {@this_visit(third)} of the third.
        \\    end cue
        \\    cue hidden side
        \\        needs fog
        \\        | Not shown.
        \\        do ? Not offered
        \\    end cue
        \\    cue third side
        \\        | Third.
        \\        fog = true
        \\    end cue
        \\    cue opened side
        \\        needs fog
        \\        | The third opened it.
        \\    end cue
        \\    cue pier again
        \\        | Own rows first.
        \\        with second, hidden
        \\        do again ? Wait
        \\        with third, opened
        \\    end cue
        \\end area
        \\
    , &.{1},
        \\Own rows first.
        \\Second, 1 time, 0 of the third.
        \\Third.
        \\The third opened it.
        \\= menu
        \\  1. Wait
        \\> 1
        \\Own rows first.
        \\Not shown.
        \\= menu
        \\  1. Not offered
        \\  2. Wait
        \\
    );
}

test "a side cue's rows run once a visit, or every step with `side again`" {
    try expect_transcript(
        \\area a
        \\    cue once_a_visit side
        \\        | Once, count {@times(once_a_visit)}.
        \\    end cue
        \\    cue each_step side again
        \\        | Each step, count {@times(once_a_visit)}.
        \\    end cue
        \\    cue pier again
        \\        with once_a_visit, each_step
        \\        do again ? Wait
        \\        do again ? Come back
        \\            go a
        \\    end cue
        \\end area
        \\
    , &.{ 1, 2 },
        \\Once, count 1.
        \\Each step, count 1.
        \\= menu
        \\  1. Wait
        \\  2. Come back
        \\> 1
        \\Each step, count 2.
        \\= menu
        \\  1. Wait
        \\  2. Come back
        \\> 2
        \\Once, count 3.
        \\Each step, count 3.
        \\= menu
        \\  1. Wait
        \\  2. Come back
        \\
    );
}

test "a move in a side cue's rows ends its cue: no later join and no menu" {
    try expect_transcript(
        \\area a
        \\    cue leaves side
        \\        | It leaves.
        \\        go b
        \\        do ? Not offered
        \\    end cue
        \\    cue later side
        \\        | Not reached.
        \\    end cue
        \\    cue pier
        \\        with leaves, later
        \\        do ? Not offered
        \\    end cue
        \\end area
        \\area b
        \\    cue ends side
        \\        | It ends.
        \\        finish
        \\    end cue
        \\    cue c
        \\        | B, later {@times(a.later)}.
        \\        with ends
        \\        do ? Not offered
        \\    end cue
        \\end area
        \\
    , &.{},
        \\It leaves.
        \\B, later 0.
        \\It ends.
        \\= finished
        \\
    );
}

test "without an option collected, a cue with a `with` line goes on" {
    try expect_transcript(
        \\area a
        \\    cue rows_only side
        \\        | Rows alone.
        \\    end cue
        \\    cue pier
        \\        | A pier.
        \\        with rows_only
        \\    end cue
        \\    cue after
        \\        | After, turns {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\A pier.
        \\Rows alone.
        \\After, turns 0.
        \\= ran out in a
        \\
    );
}

test "joined options stand where the `with` line does, greyed and counted alike" {
    try expect_transcript(
        \\var coins = 0
        \\area a
        \\    cue trade side
        \\        do ? Buy, {@choice_count()} before
        \\            wants coins > 0
        \\        do ? Steal
        \\            needs coins > 0
        \\        do
        \\            | Not taken: an option is shown.
        \\        do ? Haggle, {@choice_count()} before
        \\            | You haggled.
        \\    end cue
        \\    cue stall again
        \\        do ? First, {@choice_count()} before
        \\        with trade
        \\        do ? Last, {@choice_count()} before
        \\    end cue
        \\end area
        \\
    , &.{ 2, 3, 2 },
        \\= menu
        \\  1. First, 0 before
        \\  2. (greyed) Buy, 1 before
        \\  3. Haggle, 3 before
        \\  4. Last, 4 before
        \\> 2
        \\= error Refused
        \\> 3
        \\You haggled.
        \\= menu
        \\  1. First, 0 before
        \\  2. (greyed) Buy, 1 before
        \\  3. Last, 3 before
        \\> 2
        \\= error Refused
        \\
    );
}

test "a joined fallback is taken when no option is shown, the first in the menu's order" {
    try expect_transcript(
        \\area a
        \\    cue quiet side
        \\        do
        \\            | The joined fallback.
        \\    end cue
        \\    cue pier
        \\        with quiet
        \\        do
        \\            | The cue's own fallback.
        \\    end cue
        \\    cue pier_again
        \\        with quiet
        \\        do
        \\            | The cue's own fallback, turns {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\The joined fallback.
        \\The cue's own fallback.
        \\The cue's own fallback, turns 3.
        \\= ran out in a
        \\
    );
}

test "a joined option is something to show; a side cue's rows alone aren't" {
    const source =
        \\var open = true
        \\area a
        \\    cue rows_only side again
        \\        | Rows alone, never enough.
        \\    end cue
        \\    cue offers side
        \\        needs open
        \\        do again ? Stay
        \\        do ? Shut
        \\            open = false
        \\    end cue
        \\    cue pier
        \\        | A pier.
        \\        with rows_only, offers
        \\    end cue
        \\end area
        \\
    ;
    try expect_transcript(source, &.{ 1, 2 },
        \\A pier.
        \\Rows alone, never enough.
        \\= menu
        \\  1. Stay
        \\  2. Shut
        \\> 1
        \\Rows alone, never enough.
        \\= menu
        \\  1. Stay
        \\  2. Shut
        \\> 2
        \\= ran out in a
        \\
    );
}

test "a trial run counts joined options, and joins nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var open = true
        \\area a
        \\    cue offers side
        \\        needs open
        \\        do again ? Stay
        \\    end cue
        \\    cue rows_only side
        \\        | Rows alone.
        \\    end cue
        \\    cue pier
        \\        with rows_only, offers
        \\    end cue
        \\end area
        \\
    , .unbound);
    const area = story.find_area("a").?;
    const hash = try story.state_hash();
    try testing.expect(try story.would_play(area, &.{}, &no_heap));
    try testing.expectEqual(hash, try story.state_hash());
    try story.set_value("open", .{ .truth = false }, &no_heap);
    try testing.expect(!try story.would_play(area, &.{}, &no_heap));
}

test "names in a side cue are those of where it is written, whichever cue it joins" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_of(arena, try kreate_testing.link(arena, &.{
        .{ .path = "people/people.krt", .bytes =
        \\var mood = "calm"
        \\character pip
        \\    | Pip
        \\    var met = 0
        \\    cue wave side
        \\        needs met < 2
        \\        met + 1
        \\        | {mood}, met {met}, waved {@times(wave)}.
        \\        do back ? Wave back, {mood}, {@times(back)} before
        \\    end cue
        \\end character
        \\
        },
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "pier/pier.krt", .bytes =
        \\var mood = "the cue's"
        \\area a
        \\    var met = 7
        \\    cue wave
        \\        | {mood}, met {met}.
        \\        with people.pip.wave
        \\    end cue
        \\end area
        \\
        },
    }), .unbound);
    try testing.expectEqualStrings(
        \\the cue's, met 7.
        \\calm, met 1, waved 1.
        \\= menu
        \\  1. Wave back, calm, 0 before
        \\> 1
        \\= ran out in a
        \\
    , try kreate_testing.transcript(arena, story, "pier.a", &.{1}));
}

/// An area whose cue joins `cues` side cues, each with `options_per_cue` options.
fn write_joins(writer: *std.Io.Writer, cues: u32, options_per_cue: u32) !void {
    try writer.writeAll("area a\n");
    for (0..cues) |cue| {
        try writer.print("cue side_{d} side\n    | Side {d}.\n", .{ cue, cue });
        for (0..options_per_cue) |option| {
            try writer.print("    do ? {d}, {d}, {{@choice_count()}}\n", .{ cue, option });
        }
        try writer.writeAll("end cue\n");
    }
    try writer.writeAll("cue pier\n");
    for (0..cues) |cue| try writer.print("    with side_{d}\n", .{cue});
    try writer.writeAll("end cue\nend area\n");
}

test "16 side cues join a cue, and offer 32 options; one more fails the step" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cues = limits.side_cues_per_cue_max;
    const offered_max = limits.options_offered_per_step_max;
    comptime std.debug.assert(offered_max % cues == 0);
    var source: std.Io.Writer.Allocating = .init(arena);
    try write_joins(&source.writer, cues, offered_max / cues);
    const story = try kreate_testing.story_from(arena, source.written(), .unbound);
    try story.start(story.find_area("a").?, &.{}, &no_heap);
    _ = try story.step();
    try testing.expectEqual(cues, story.run.output.lines_count);
    try testing.expectEqual(offered_max, story.offered().len);
    const last = story.run.menu.lines[story.offered()[offered_max - 1].title];
    try testing.expectEqualStrings("15, 1, 31", story.run.menu.text_of(last.text));

    source.clearRetainingCapacity();
    try write_joins(&source.writer, cues, offered_max / cues + 1);
    const over = try kreate_testing.story_from(arena, source.written(), .unbound);
    try over.start(over.find_area("a").?, &.{}, &no_heap);
    try testing.expectError(error.OptionLimit, over.step());
}

const lantern =
    \\var lit = true
    \\var coins = 1
    \\area a
    \\    cue light side
    \\        needs lit
    \\        | A lantern burns.
    \\        lit = false
    \\        do ? Take the lantern
    \\        do ? Buy oil
    \\            needs coins > 0
    \\    end cue
    \\    cue dark side
    \\        needs not lit and coins == 0
    \\        | It is dark.
    \\        do ? Feel your way
    \\    end cue
    \\    cue pier again
    \\        with light, dark
    \\        do again ? Wait
    \\    end cue
    \\end area
    \\
;

fn saved(arena: std.mem.Allocator, story: *const Story) ![]const u8 {
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try story.save_state(&bytes.writer);
    return bytes.written();
}

fn expect_waiting(arena: std.mem.Allocator, story: *Story, expected: []const u8) !void {
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.play_on(story, &text.writer, &.{});
    try testing.expectEqualStrings(expected, text.written());
}

test "a join is decided once: a set or a load keeps it, until the pick" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, lantern, .unbound);
    try testing.expectEqualStrings(
        \\A lantern burns.
        \\= menu
        \\  1. Take the lantern
        \\  2. Buy oil
        \\  3. Wait
        \\
    , try kreate_testing.transcript(arena, story, "a", &.{}));
    // The side cue's own `needs` fails since its rows; an option's is followed.
    const menu =
        \\= menu
        \\  1. Take the lantern
        \\  2. Wait
        \\
    ;
    try story.set_value("coins", .{ .whole = 0 }, &no_heap);
    try expect_waiting(arena, story, menu);
    const loaded = try kreate_testing.story_from(arena, lantern, .unbound);
    const bytes = try saved(arena, story);
    try testing.expectEqual(0, (try loaded.load_state(bytes, &.{})).dropped_count);
    try expect_waiting(arena, loaded, menu);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    for ([_]*Story{ story, loaded }) |played| {
        var text: std.Io.Writer.Allocating = .init(arena);
        try kreate_testing.play_on(played, &text.writer, &.{2});
        try testing.expectEqualStrings(menu ++
            \\> 2
            \\It is dark.
            \\= menu
            \\  1. Feel your way
            \\  2. Wait
            \\
        , text.written());
    }
    try testing.expectEqual(try story.state_hash(), try loaded.state_hash());
}

test "a bark while a joined menu waits keeps the joins too" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\enum Moment: .gust
        \\on happen(.gust): wind
        \\area wind bark
        \\    cue blows again
        \\        | A gust.
        \\    end cue
        \\end area
        \\area a
        \\    cue calm side
        \\        needs not wind
        \\        do ? Enjoy the calm
        \\        do ? Shelter
        \\            needs wind
        \\    end cue
        \\    cue storm side
        \\        needs wind
        \\        do ? Hold on
        \\    end cue
        \\    cue pier
        \\        with calm, storm
        \\    end cue
        \\end area
        \\
    , .unbound);
    _ = try kreate_testing.transcript(arena, story, "a", &.{});
    try expect_waiting(arena, story, "= menu\n  1. Enjoy the calm\n");
    try testing.expectEqual(.barked, try story.happen("gust", &.{}, &no_heap, false));
    try expect_waiting(arena, story, "= menu\n  1. Enjoy the calm\n  2. Shelter\n");
}

test "patched: joins follow the new `with` lines; those of a gone side cue are lost" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const joins =
        \\area b
        \\    cue names_new
        \\        with a.new, a.one
        \\    end cue
        \\end area
        \\area a
        \\    cue one side
        \\        do ? One
        \\    end cue
        \\    cue two side
        \\        do ? Two
        \\    end cue
        \\    cue new side
        \\        do ? New
        \\    end cue
        \\    cue pier
        \\
    ;
    const played = try kreate_testing.story_from(arena, joins ++
        "with one, two\nend cue\nend area\n", .unbound);
    _ = try kreate_testing.transcript(arena, played, "a", &.{});
    const bytes = try saved(arena, played);
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "with two, new, one\n", "= menu\n  1. Two\n  2. One\n" },
        .{ "with two\n", "= menu\n  1. Two\n" },
    };
    for (cases) |case| {
        const with, const menu = case;
        const source = try std.mem.concat(arena, u8, &.{ joins, with, "end cue\nend area\n" });
        const patched = try kreate_testing.story_from(arena, source, .unbound);
        try testing.expectEqual(0, (try patched.load_state(bytes, &.{})).dropped_count);
        const again = try saved(arena, patched);
        try expect_waiting(arena, patched, menu);
        _ = try patched.load_state(again, &.{});
        try testing.expectEqualSlices(u8, again, try saved(arena, patched));
    }
}

const Binder = struct {
    fn binds(context: ?*anyopaque, routine: u32) bool {
        _ = .{ context, routine };
        return true;
    }

    fn call(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void {
        _ = .{ context, story, routine, arguments, heap };
    }
};

const binder: Host = .{ .binds_routine = Binder.binds, .call_routine = Binder.call };

/// The second of three side cues asks, and uses a waiting routine; two cues join it.
pub const stops = stops_head ++ stops_pier;
const stops_head =
    \\extern routine fight(foe) @wait
    \\area a
    \\    cue first side
    \\        | First.
    \\        do ? One
    \\    end cue
    \\    cue second side
    \\        | Whose side?
    \\        ask
    \\            do ? Wren's
    \\                | Wren beamed.
    \\            do ? Neither
    \\        end ask
    \\        fight("wolf")
    \\        | The wolf fled.
    \\        do ? Two
    \\    end cue
    \\    cue third side
    \\        | Third.
    \\        do ? Three
    \\    end cue
    \\    cue decoy
    \\        needs false
    \\        with second, third
    \\    end cue
    \\
;
const stops_pier =
    \\    cue pier again
    \\        | A pier.
    \\        with first, second, third
    \\        do ? Four
    \\    end cue
    \\end area
    \\
;

test "an ask and a waiting use in a side cue: the later joins and the menu follow" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, stops, binder);
    const expected =
        \\A pier.
        \\First.
        \\Whose side?
        \\= menu
        \\  1. Wren's
        \\  2. Neither
        \\> 1
        \\Wren beamed.
        \\= waiting fight("wolf")
        \\> resume
        \\The wolf fled.
        \\Third.
        \\= menu
        \\  1. One
        \\  2. Two
        \\  3. Three
        \\  4. Four
        \\> 3
        \\A pier.
        \\= menu
        \\  1. One
        \\  2. Two
        \\  3. Four
        \\
    ;
    const text = try kreate_testing.transcript(arena, story, "a", &.{ 1, 0, 3 });
    try testing.expectEqualStrings(expected, text);
}

test "a side cue's ask, its use and the menu: saved, loaded, and played on alike" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const picks = [_]u32{ 1, 0, 3, 1 };
    for (0..picks.len) |count| {
        const played = try kreate_testing.story_from(arena, stops, binder);
        _ = try kreate_testing.transcript(arena, played, "a", picks[0..count]);
        const bytes = try saved(arena, played);
        const loaded = try kreate_testing.story_from(arena, stops, binder);
        try testing.expectEqual(0, (try loaded.load_state(bytes, &.{})).dropped_count);
        try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
        var played_text: std.Io.Writer.Allocating = .init(arena);
        var loaded_text: std.Io.Writer.Allocating = .init(arena);
        try kreate_testing.play_on(played, &played_text.writer, picks[count..]);
        try kreate_testing.play_on(loaded, &loaded_text.writer, picks[count..]);
        try testing.expectEqualStrings(played_text.written(), loaded_text.written());
        try testing.expectEqual(try played.state_hash(), try loaded.state_hash());
    }
}

/// `stops` saved after `picks`, loaded into a story whose pier has the line `with`: what it
/// dropped, then the run played on with `after`.
fn load_patched(
    arena: std.mem.Allocator,
    picks: []const u32,
    pier: []const u8,
    after: []const u32,
) ![]const u8 {
    const played = try kreate_testing.story_from(arena, stops, binder);
    _ = try kreate_testing.transcript(arena, played, "a", picks);
    const source = try std.mem.concat(arena, u8, &.{ stops_head, pier, "end cue\nend area\n" });
    const patched = try kreate_testing.story_from(arena, source, binder);
    var dropped: [8]Story.Dropped = undefined;
    const loaded = try patched.load_state(try saved(arena, played), &dropped);
    var text: std.Io.Writer.Allocating = .init(arena);
    for (loaded.dropped) |each| {
        try text.writer.print("dropped {t} {s}\n", .{ each.what, each.path });
    }
    const again = try saved(arena, patched);
    _ = try patched.load_state(again, &dropped);
    try testing.expectEqualSlices(u8, again, try saved(arena, patched));
    try kreate_testing.play_on(patched, &text.writer, after);
    return text.written();
}

test "patched: a side cue's ask goes on among the new `with` lines, joined ones once" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // `first` joined already, so it doesn't join again behind the one that waits.
    const text = try load_patched(arena, &.{},
        \\    cue pier again
        \\        | A pier.
        \\        with second, first, third
        \\        do ? Four
        \\
    , &.{ 2, 0 });
    try testing.expectEqualStrings(
        \\= menu
        \\  1. Wren's
        \\  2. Neither
        \\> 2
        \\= waiting fight("wolf")
        \\> resume
        \\The wolf fled.
        \\Third.
        \\= menu
        \\  1. Two
        \\  2. One
        \\  3. Three
        \\  4. Four
        \\
    , text);
}

test "patched: a side cue's ask or use is dropped if the cue that waits no longer joins it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const pier =
        \\    cue pier again
        \\        | A pier.
        \\        with first, third
        \\        do ? Four
        \\
    ;
    const renamed =
        \\    cue quay again
        \\        | A quay.
        \\        with first, second, third
        \\        do ? Four
        \\
    ;
    try testing.expectEqualStrings(
        \\dropped ask a.second
        \\A pier.
        \\Third.
        \\= menu
        \\  1. One
        \\  2. Three
        \\  3. Four
        \\
    , try load_patched(arena, &.{}, pier, &.{}));
    try testing.expectEqualStrings(
        \\dropped use a.second
        \\A pier.
        \\Third.
        \\= menu
        \\  1. One
        \\  2. Three
        \\  3. Four
        \\
    , try load_patched(arena, &.{1}, pier, &.{}));
    // Renamed, the cue is new, but the side cues whose rows ran did so in this visit.
    try testing.expectEqualStrings(
        \\dropped entry a.pier
        \\dropped entry a.pier.~4c4a9d27339d15b7
        \\dropped ask a.second
        \\A quay.
        \\Third.
        \\= menu
        \\  1. One
        \\  2. Two
        \\  3. Three
        \\  4. Four
        \\
    , try load_patched(arena, &.{}, renamed, &.{}));
}
