//! Menus and picks (options.zig, run.zig, spec §8.3.2, §8.5.5–8.5.6): a test story's run
//! with scripted picks, as a transcript (testing.zig).

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const kreate_testing = @import("testing.zig");

const Heap = runtime.values.Heap;

fn expect_transcript(source: []const u8, picks: []const u32, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const actual = try kreate_testing.transcript(arena, story, "a", picks);
    try testing.expectEqualStrings(expected, actual);
}

test "options are collected in written order: `needs` hides, `wants` greys" {
    try expect_transcript(
        \\var coins = 1
        \\area a
        \\    cue stall
        \\        | Saffron.
        \\        do ? Buy, {@choice_count()} before
        \\            wants coins > 1
        \\        do ? Steal
        \\            needs coins > 5
        \\        do ? Haggle, {@choice_count()} before
        \\            needs coins > 0
        \\            wants coins < 0
        \\            needs coins < 3
        \\        do ? Leave, {@choice_count()} before
        \\            finish
        \\    end cue
        \\end area
        \\
    , &.{3},
        \\Saffron.
        \\= menu
        \\  1. (greyed) Buy, 0 before
        \\  2. (greyed) Haggle, 1 before
        \\  3. Leave, 2 before
        \\> 3
        \\= finished
        \\
    );
}

test "an option is used up once picked: in the visit, `once` for good, `again` never" {
    try expect_transcript(
        \\area a
        \\    cue stall again
        \\        do ? Per visit
        \\        do once ? Once
        \\        do again ? Again
        \\        do again ? Leave and come back
        \\            go a
        \\    end cue
        \\end area
        \\
    , &.{ 1, 1, 1, 2 },
        \\= menu
        \\  1. Per visit
        \\  2. Once
        \\  3. Again
        \\  4. Leave and come back
        \\> 1
        \\= menu
        \\  1. Once
        \\  2. Again
        \\  3. Leave and come back
        \\> 1
        \\= menu
        \\  1. Again
        \\  2. Leave and come back
        \\> 1
        \\= menu
        \\  1. Again
        \\  2. Leave and come back
        \\> 2
        \\= menu
        \\  1. Per visit
        \\  2. Again
        \\  3. Leave and come back
        \\
    );
}

test "a fallback is taken only when no option is shown, and a cue without one is a passage" {
    try expect_transcript(
        \\var coins = 0
        \\area a
        \\    cue shown
        \\        do ? Shown, greyed
        \\            wants coins > 0
        \\        do
        \\            | Not taken: an option is shown.
        \\    end cue
        \\    cue hidden
        \\        do ? Hidden
        \\            needs coins > 5
        \\    end cue
        \\    cue fallback
        \\        | Nothing to pick.
        \\        do ? Hidden
        \\            needs coins > 5
        \\        do
        \\            | The fallback, taken.
        \\            coins + 1
        \\    end cue
        \\    cue after
        \\        | After it, coins {coins}, turns {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= menu
        \\  1. (greyed) Shown, greyed
        \\
    );
    try expect_transcript(
        \\var coins = 0
        \\area a
        \\    cue hidden
        \\        | A passage: nothing collected.
        \\        do ? Hidden
        \\            needs coins > 5
        \\    end cue
        \\    cue fallback
        \\        | Nothing to pick.
        \\        do ? Hidden
        \\            needs coins > 5
        \\        do
        \\            | The fallback, taken.
        \\            coins + 1
        \\    end cue
        \\    cue after
        \\        | After it, coins {coins}, turns {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\A passage: nothing collected.
        \\Nothing to pick.
        \\The fallback, taken.
        \\After it, coins 1, turns 1.
        \\= ran out in a
        \\
    );
}

test "a greyed option is refused without a refusal, and replays the menu with one" {
    try expect_transcript(
        \\var trust = 1
        \\area a
        \\    cue stall
        \\        do ? Trust {trust}
        \\            wants trust > 5
        \\            else: trust - 1
        \\        do ? Beg
        \\            wants trust > 5
        \\        do ? Turns {@turns()}, times {@times(a.stall)}
        \\            | Trust {trust}, turns {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{ 2, 1, 1, 3 },
        \\= menu
        \\  1. (greyed) Trust 1
        \\  2. (greyed) Beg
        \\  3. Turns 0, times 1
        \\> 2
        \\= error Refused
        \\> 1
        \\= menu
        \\  1. (greyed) Trust 1
        \\  2. (greyed) Beg
        \\  3. Turns 0, times 1
        \\> 1
        \\= menu
        \\  1. (greyed) Trust 1
        \\  2. (greyed) Beg
        \\  3. Turns 0, times 1
        \\> 3
        \\Trust -1, turns 3.
        \\= menu
        \\  1. (greyed) Trust -1
        \\  2. (greyed) Beg
        \\
    );
}

test "a `say` option prints its title first, glued to its rows' text" {
    try expect_transcript(
        \\area a
        \\    cue stall
        \\        say ? Saffron, please\
        \\            | she said.
        \\        do ? Haggle
        \\            | You haggled.
        \\    end cue
        \\end area
        \\
    , &.{1},
        \\= menu
        \\  1. Saffron, please \
        \\  2. Haggle
        \\> 1
        \\Saffron, please \
        \\she said.
        \\= menu
        \\  1. Haggle
        \\
    );
}

test "after a pick's rows the next step starts in the same area, an event area's run ends" {
    try expect_transcript(
        \\area a
        \\    cue stall again
        \\        | At the stall.
        \\        do ? Look
        \\            | You looked.
        \\        do ? Go
        \\            go b
        \\    end cue
        \\end area
        \\area b @event
        \\    cue gate
        \\        | At the gate.
        \\        do ? Wait
        \\            | You waited.
        \\    end cue
        \\end area
        \\
    , &.{ 1, 1, 1 },
        \\At the stall.
        \\= menu
        \\  1. Look
        \\  2. Go
        \\> 1
        \\You looked.
        \\At the stall.
        \\= menu
        \\  1. Go
        \\> 1
        \\At the gate.
        \\= menu
        \\  1. Wait
        \\> 1
        \\You waited.
        \\= finished
        \\
    );
}

test "a pick's history counts for `@times`, `@this_visit` and `@picks_since`" {
    try expect_transcript(
        \\area a
        \\    cue stall again
        \\        | {@times(a.look)} {@this_visit(a.look)} {@picks_since(a.look)}
        \\        do look again ? Look
        \\        do again ? Wait
        \\        do again ? Leave
        \\            go a
        \\    end cue
        \\end area
        \\
    , &.{ 1, 2, 3, 2 },
        \\0 0 -1
        \\= menu
        \\  1. Look
        \\  2. Wait
        \\  3. Leave
        \\> 1
        \\1 1 0
        \\= menu
        \\  1. Look
        \\  2. Wait
        \\  3. Leave
        \\> 2
        \\1 1 1
        \\= menu
        \\  1. Look
        \\  2. Wait
        \\  3. Leave
        \\> 3
        \\1 0 2
        \\= menu
        \\  1. Look
        \\  2. Wait
        \\  3. Leave
        \\> 2
        \\1 0 3
        \\= menu
        \\  1. Look
        \\  2. Wait
        \\  3. Leave
        \\
    );
}

test "a step while a menu waits, and a pick without one or out of it, are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue stall
        \\        do ? Look
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectError(error.NoRun, story.pick(0));
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    try testing.expectError(error.NoMenu, story.pick(0));
    try testing.expectEqual(.menu, (try story.step()).end);
    try testing.expectEqual(1, story.offered().len);
    try testing.expectError(error.PickNeeded, story.step());
    try testing.expectError(error.NoSuchOption, story.pick(1));
    try story.pick(0);
    try testing.expectError(error.NoMenu, story.pick(0));
    try testing.expectEqual(.ran_out, (try story.step()).end);
    try testing.expectEqual(1, story.state.pick);
}

test "an offered option's path: its own, or its cue's and its title's stand-in" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue stall
        \\        do haggled ? Haggle
        \\        do ? Leave
        \\    end cue
        \\end area
        \\
    , .unbound);
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    _ = try story.step();
    var text: std.Io.Writer.Allocating = .init(arena);
    for (story.offered()) |offered| {
        try story.write_option_path(offered.option, &text.writer);
        try text.writer.writeAll("\n");
    }
    const stand_in = @import("compiler").story_state_keys.title_stand_in("a.stall", "? Leave");
    const expected = try std.fmt.allocPrint(arena, "a.haggled\na.stall.~{x:0>16}\n", .{stand_in});
    try testing.expectEqualStrings(expected, text.written());
}

test "an offered option's path with a line ID keeps its key when its title is edited" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const line_testing = @import("compiler").line_testing;
    const source =
        \\area a
        \\    cue stall
        \\        do haggled ? Haggle
        \\        do ? Leave
        \\        do ? Leave
        \\    end cue
        \\end area
        \\
    ;
    const edited = try std.mem.replaceOwned(u8, arena, source, "do ? Leave", "do ? Go home");
    var lock: ?[]const u8 = null;
    var keys: [2][3]u64 = undefined;
    for ([_][]const u8{ source, edited }, &keys) |script, *found| {
        const entries = try line_testing.with_lock(
            arena,
            &.{.{ .path = "story.krt", .bytes = script }},
            lock,
        );
        lock = line_testing.lock_of(entries);
        const linked = try kreate_testing.link(arena, entries);
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        try story.start(story.find_area("a").?, &.{}, &.{ .words = &.{} });
        _ = try story.step();
        var text: std.Io.Writer.Allocating = .init(arena);
        for (story.offered(), found) |offered, *key| {
            try story.write_option_path(offered.option, &text.writer);
            try text.writer.writeAll("\n");
            key.* = offered.key;
        }
        try testing.expectEqualStrings(
            \\a.haggled
            \\a.stall.~MZF3R
            \\a.stall.~1P46H
            \\
        , text.written());
    }
    try testing.expectEqual(keys[0], keys[1]);
}

/// The keys of the menu that `source`'s area `a` stops at, in the menu's order.
fn offered_keys(arena: std.mem.Allocator, source: []const u8) ![]const u64 {
    const story = try kreate_testing.story_from(arena, source, .unbound);
    try testing.expectEqual(null, story.find_offered(0));
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    try testing.expectEqual(.menu, (try story.step()).end);
    const keys = try arena.alloc(u64, story.offered().len);
    for (story.offered(), keys, 0..) |offered, *key, place| {
        key.* = offered.key;
        try testing.expectEqual(@as(u32, @intCast(place)), story.find_offered(offered.key));
    }
    return keys;
}

test "§11.1.1: an offered option's key hashes its path, and an edit elsewhere keeps it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const before = try offered_keys(arena,
        \\area a
        \\    cue stall
        \\        do haggled ? Haggle
        \\        do ? Leave
        \\        do ? Leave
        \\            needs true
        \\    end cue
        \\end area
        \\
    );
    // Pinned: a change here breaks every replay that holds a pick.
    try testing.expectEqualSlices(u64, &.{
        0xe9c3d7c492586f80,
        0x3bd8472707c3e393,
        0x56f85d07387703ef,
    }, before);
    try testing.expectEqual(std.hash.Wyhash.hash(0, "a.haggled"), before[0]);
    // An option and a cue more, so that every record moves, the title reworded, and the
    // named option in another cue.
    const after = try offered_keys(arena,
        \\area a
        \\    cue never
        \\        needs false
        \\        do ? Look
        \\    end cue
        \\    cue stall
        \\        do ? Leave
        \\        do ? Walk away
        \\        with counter
        \\    end cue
        \\    cue counter side
        \\        do haggled ? Ask for less
        \\    end cue
        \\end area
        \\
    );
    try testing.expectEqual(3, after.len);
    // The unnamed option keeps its key with its title and cue, and loses it with its title.
    try testing.expectEqual(before[1], after[0]);
    try testing.expect(std.mem.findScalar(u64, before, after[1]) == null);
    try testing.expectEqual(before[0], after[2]);
}

test "§11.1.1: no menu, or one without the option, has no place for its key" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\var coins = 0
        \\area a
        \\    cue stall
        \\        do haggled ? Haggle
        \\            needs coins > 5
        \\        do bought ? Buy
        \\            wants coins > 5
        \\        do left ? Leave
        \\    end cue
        \\end area
        \\
    , .unbound);
    const haggled = std.hash.Wyhash.hash(0, "a.haggled");
    const bought = std.hash.Wyhash.hash(0, "a.bought");
    const left = std.hash.Wyhash.hash(0, "a.left");
    try testing.expectEqual(null, story.find_offered(left));
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    try testing.expectEqual(.menu, (try story.step()).end);
    try testing.expectEqual(null, story.find_offered(haggled));
    // A greyed option is offered: `pick` refuses it.
    try testing.expectEqual(0, story.find_offered(bought));
    try testing.expectError(error.Refused, story.pick(0));
    try testing.expectEqual(1, story.find_offered(left));
    try story.pick(1);
    try testing.expectEqual(.menu, (try story.step()).end);
    // Used up: the next menu has the greyed option alone.
    try testing.expectEqual(1, story.offered().len);
    try testing.expectEqual(null, story.find_offered(left));
}

test "§8.4.1.3, §8.4.2: a greyed option, a fallback or rows alone are something to show" {
    try expect_transcript(
        \\var coins = 0
        \\area a
        \\    cue seeds
        \\        @seed_random(42)
        \\    end cue
        \\    cue nothing
        \\        do ? Hidden
        \\            needs coins > 5
        \\    end cue
        \\    cue greyed
        \\        do ? Buy
        \\            wants coins > 5
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= menu
        \\  1. (greyed) Buy
        \\
    );
    const story_source =
        \\var seeded = 0
        \\area only_seeds
        \\    cue seeds
        \\        @seed_random(42)
        \\    end cue
        \\end area
        \\area only_greyed
        \\    cue greyed
        \\        do ? Buy
        \\            wants seeded > 5
        \\    end cue
        \\end area
        \\area only_fallback
        \\    cue fallback
        \\        do
        \\            seeded + 1
        \\    end cue
        \\end area
        \\area only_hidden
        \\    cue hidden
        \\        do ? Buy
        \\            needs seeded > 5
        \\    end cue
        \\end area
        \\
    ;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(), story_source, .unbound);
    const no_heap: Heap = .{ .words = &.{} };
    for ([_][]const u8{ "only_seeds", "only_greyed", "only_fallback", "only_hidden" }) |path| {
        const plays = try story.would_play(story.find_area(path).?, &.{}, &no_heap);
        try testing.expectEqual(!std.mem.eql(u8, path, "only_hidden"), plays);
    }
}
