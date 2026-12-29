//! Runs, visits, playing cues and their rows (run.zig, spec §5, §8.2–8.5, §8.10): a test
//! story's run, step by step, as a transcript (testing.zig).

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;

/// The transcript of a run of `source`'s area `area`, with `picks`.
fn expect_transcript(
    source: []const u8,
    area: []const u8,
    picks: []const u32,
    expected: []const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const actual = try kreate_testing.transcript(arena, story, area, picks);
    try testing.expectEqualStrings(expected, actual);
}

test "passages play in written order, each once per step, then the run runs out" {
    try expect_transcript(
        \\area a
        \\    cue first
        \\        | One.
        \\    end cue
        \\    cue second
        \\        | Two.
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\One.
        \\Two.
        \\= ran out in a
        \\
    );
}

test "a cue's rows run once per visit, `once` once in the story, `again` every time" {
    try expect_transcript(
        \\var visits = 0
        \\area a
        \\    cue each_visit
        \\        | Visit {visits}.
        \\    end cue
        \\    cue first_only once
        \\        | Only once.
        \\    end cue
        \\    cue tick again
        \\        visits + 1
        \\    end cue
        \\    cue menu again
        \\        do again ? Stay
        \\    end cue
        \\end area
        \\
    , "a", &.{ 1, 1 },
        \\Visit 0.
        \\Only once.
        \\= menu
        \\  1. Stay
        \\> 1
        \\= menu
        \\  1. Stay
        \\> 1
        \\= menu
        \\  1. Stay
        \\
    );
}

test "a visit's start resets its area's variables, reading the run, then sets the settings" {
    try expect_transcript(
        \\var left = 0
        \\area a
        \\    var here = 1
        \\    var other = left + @times(a)
        \\    cue arrive again
        \\        | In a, here is {here}, other is {other}, left is {left}.
        \\        here = 5
        \\        other = 9
        \\        left + 1
        \\        if left < 3: go a(here = here + 10)
        \\        else: go b
        \\    end cue
        \\    cue wait again
        \\        do again ? On
        \\    end cue
        \\end area
        \\area b
        \\    cue arrive
        \\        | In b.
        \\    end cue
        \\end area
        \\
    , "a", &.{ 1, 1 },
        \\In a, here is 1, other is 1, left is 0.
        \\= menu
        \\  1. On
        \\> 1
        \\In a, here is 15, other is 3, left is 1.
        \\= menu
        \\  1. On
        \\> 1
        \\In a, here is 15, other is 5, left is 2.
        \\In b.
        \\= ran out in b
        \\
    );
}

test "`needs` lines decide which cue plays, and a cue without rows or menu never plays" {
    try expect_transcript(
        \\var day = 2
        \\area a
        \\    cue empty
        \\    end cue
        \\    cue first_day
        \\        needs day == 1
        \\        | The first morning.
        \\    end cue
        \\    cue later
        \\        needs day > 1
        \\        needs day < 5
        \\        | Day {day}.
        \\    end cue
        \\    cue aside side
        \\        | Never on its own.
        \\    end cue
        \\    cue never
        \\        needs day == 0
        \\        with aside
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\Day 2.
        \\= ran out in a
        \\
    );
}

test "row groups run the first branch that holds, with its `also:` rows" {
    try expect_transcript(
        \\var day = 2
        \\var trust = 0
        \\area a
        \\    cue morning
        \\        if day == 1: | The first morning.
        \\        else if day == 2: | The second morning.
        \\            also: trust + 1
        \\            also: day = 3
        \\        else: | Another morning.
        \\        if day == 3 and trust == 1: | Day {day}, trust {trust}.
        \\        if day == 1: | Not shown.
        \\        # dropped
        \\        | After.
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\The second morning.
        \\Day 3, trust 1.
        \\After.
        \\= ran out in a
        \\
    );
}

test "effects set, add and subtract, of numbers, texts and sets" {
    try expect_transcript(
        \\enum Spice: .saffron, .pepper
        \\var coins = 10
        \\var name = "Wren"
        \\var carrying = [.saffron]
        \\area a
        \\    cue buy
        \\        coins - 3
        \\        coins = coins * 2
        \\        name + " the spicer"
        \\        carrying + .pepper
        \\        carrying - .saffron
        \\        | {coins} {name} {@count(carrying)} {carrying has .pepper}
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\14 Wren the spicer 1 true
        \\= ran out in a
        \\
    );
}

test "a routine's rows read its arguments, nested, and a move ends every routine" {
    try expect_transcript(
        \\routine weigh(measures, what)
        \\    | She weighed out {measures} of {what}.
        \\    wrap(what + " in paper")
        \\    | Done with {what}.
        \\end routine
        \\routine wrap(thing)
        \\    | She wrapped the {thing}.
        \\end routine
        \\routine leave(where)
        \\    | Off to {where}.
        \\    if where != "": go b
        \\    | Never printed.
        \\end routine
        \\extern routine play_sound(name)
        \\extern routine shout(what)
        \\    | {what}!
        \\end routine
        \\area a
        \\    cue stall
        \\        weigh(2, "saffron")
        \\        play_sound("bell")
        \\        shout("Fresh fish")
        \\        leave("the square")
        \\        | Never printed either.
        \\    end cue
        \\end area
        \\area b
        \\    cue square
        \\        | The square.
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\She weighed out 2 of saffron.
        \\She wrapped the saffron in paper.
        \\Done with saffron.
        \\Fresh fish!
        \\Off to the square.
        \\The square.
        \\= ran out in b
        \\
    );
}

test "routines nest 8 deep" {
    try expect_transcript(
        \\routine r1
        \\    r2()
        \\end routine
        \\routine r2
        \\    r3()
        \\end routine
        \\routine r3
        \\    r4()
        \\end routine
        \\routine r4
        \\    r5()
        \\end routine
        \\routine r5
        \\    r6()
        \\end routine
        \\routine r6
        \\    r7()
        \\end routine
        \\routine r7
        \\    r8()
        \\end routine
        \\routine r8
        \\    | Eight deep.
        \\end routine
        \\area a
        \\    cue deep
        \\        r1()
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\Eight deep.
        \\= ran out in a
        \\
    );
}

test "`finish` ends the run, and a step while idle is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue first
        \\        | The end.
        \\        if true: finish
        \\        | Never printed.
        \\    end cue
        \\    cue second
        \\        | Never played.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const actual = try kreate_testing.transcript(arena, story, "a", &.{});
    try testing.expectEqualStrings("The end.\n= finished\n", actual);
    try testing.expect(story.idle());
    try testing.expectError(error.NoRun, story.step());
    try testing.expectEqual(1, story.state.cues[0].count);
    try testing.expectEqual(0, story.state.cues[1].count);
}

test "a host's `start` sets its settings, and refuses another area's variable" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var coins = 1
        \\area a
        \\    var who = "nobody"
        \\    var budget = 1
        \\    cue greet
        \\        | {who} has {budget}.
        \\    end cue
        \\end area
        \\
    , .unbound);
    var words: [64]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const who = try heap.add_text("Pip");
    const area = story.find_area("a").?;
    const coins = story.find_variable("coins").?;
    const budget = story.find_variable("a.budget").?;
    const wrong = [_]story_module.Setting{.{ .variable = coins, .value = .{ .whole = 2 } }};
    try testing.expectError(error.NotAreaVariable, story.start(area, &wrong, &heap));
    try testing.expect(story.idle());
    const settings = [_]story_module.Setting{
        .{ .variable = story.find_variable("a.who").?, .value = who },
        .{ .variable = budget, .value = .{ .whole = 4 } },
    };
    try story.start(area, &settings, &heap);
    try testing.expectError(error.RunActive, story.start(area, &settings, &heap));
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqualStrings("Pip has 4.\n= ran out in a\n", text.written());
    try testing.expectEqual(1, story.state.areas[area].visits);
}

test "`stop` ends a run between steps" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue menu again
        \\        do again ? Stay
        \\    end cue
        \\end area
        \\
    , .unbound);
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    try testing.expect(!story.idle());
    try testing.expectEqual(.menu, (try story.step()).end);
    try story.stop();
    try testing.expect(story.idle());
    try testing.expectError(error.NoRun, story.step());
}

/// A host that binds every extern routine and records its uses.
const Recorder = struct {
    text: std.Io.Writer.Allocating,

    fn binds(context: ?*anyopaque, routine: u32) bool {
        _ = context;
        _ = routine;
        return true;
    }

    fn call(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void {
        const recorder: *Recorder = @ptrCast(@alignCast(context.?));
        const tree = &story.linked.tree;
        const declaration = story.linked.tables.routines[routine].declaration.to_int();
        const writer = &recorder.text.writer;
        writer.print("{s}(", .{tree.strings.get(tree.declarations[declaration].name)}) catch
            unreachable;
        for (arguments) |argument| switch (argument) {
            .whole => |whole| writer.print("{d}", .{whole}) catch unreachable,
            .text => |text| writer.print("{s}", .{heap.text_bytes(text)}) catch unreachable,
            else => unreachable,
        };
        writer.writeAll(")\n") catch unreachable;
        // The next row reads what the host sets.
        const coins = kreate_testing.value_of(story, "coins").?.whole;
        story.set_value("coins", .{ .whole = coins - 1 }, heap) catch unreachable;
    }
};

test "a bound extern routine is the host's, in order, and the next row reads its changes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var recorder: Recorder = .{ .text = .init(arena) };
    const host: Host = .{
        .context = &recorder,
        .binds_routine = Recorder.binds,
        .call_routine = Recorder.call,
    };
    const story = try kreate_testing.story_from(arena,
        \\var coins = 5
        \\routine local(n)
        \\    | Local {n}.
        \\end routine
        \\extern routine pay(amount)
        \\    | Never printed: the host binds it.
        \\end routine
        \\extern routine sound(name)
        \\area a
        \\    cue buy
        \\        pay(2)
        \\        | Coins {coins}.
        \\        sound("bell")
        \\        local(1)
        \\        | Coins {coins}.
        \\    end cue
        \\end area
        \\
    , host);
    const actual = try kreate_testing.transcript(arena, story, "a", &.{});
    try testing.expectEqualStrings("Coins 4.\nLocal 1.\nCoins 3.\n= ran out in a\n", actual);
    try testing.expectEqualStrings("pay(2)\nsound(bell)\n", recorder.text.written());
}

test "a routine's text and item arguments keep their words through its rows" {
    try expect_transcript(
        \\enum Room: .yard, .hall
        \\var said = ""
        \\function same(t) = t
        \\routine inner(what, room)
        \\    said = "a text long enough to need some words" + what
        \\    | {"other " + "words"} {what} {room} {same(what)} {same(room)}
        \\end routine
        \\routine outer(what, room)
        \\    inner("in" + "ner", .hall)
        \\    | {same(what)} {room}
        \\end routine
        \\area a
        \\    cue c
        \\        outer("out" + "er", .yard)
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\other words inner hall inner hall
        \\outer yard
        \\= ran out in a
        \\
    );
}

test "a host that runs rows has a bound routine's rows run after its call" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var recorder: Recorder = .{ .text = .init(arena) };
    const host: Host = .{
        .context = &recorder,
        .binds_routine = Recorder.binds,
        .call_routine = Recorder.call,
        .runs_rows = true,
    };
    const story = try kreate_testing.story_from(arena,
        \\var coins = 5
        \\extern routine pay(amount)
        \\    | Paid {amount}.
        \\end routine
        \\area a
        \\    cue buy
        \\        pay(2)
        \\        | Coins {coins}.
        \\    end cue
        \\end area
        \\
    , host);
    const actual = try kreate_testing.transcript(arena, story, "a", &.{});
    try testing.expectEqualStrings("Paid 2.\nCoins 4.\n= ran out in a\n", actual);
    try testing.expectEqualStrings("pay(2)\n", recorder.text.written());
}

test "a cue marked seen counts as played once, and a `once` cue's rows don't run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue tutorial once
        \\        | The rules.
        \\    end cue
        \\    cue play
        \\        | {@times(tutorial)} {tutorial}
        \\    end cue
        \\end area
        \\
    , .unbound);
    try story.mark_seen("a.tutorial");
    try testing.expectEqual(1, story.state.cues[0].count);
    // Marking it again changes nothing: it has played.
    try story.mark_seen("a.tutorial");
    try testing.expectEqual(1, story.state.cues[0].count);
    try testing.expectError(error.UnknownPath, story.mark_seen("a.nothing"));
    const actual = try kreate_testing.transcript(arena, story, "a", &.{});
    try testing.expectEqualStrings("1 true\n= ran out in a\n", actual);
}

test "an area marked seen holds its variables' starting values, as a visited one does" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    var x = 3
        \\    cue c
        \\        | {x}.
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectEqual(null, kreate_testing.value_of(story, "a.x"));
    try story.mark_seen("a");
    try testing.expectEqual(3, kreate_testing.value_of(story, "a.x").?.whole);
    const hash = try story.state_hash();
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try story.save_state(&writer);
    var dropped: [1]Story.Dropped = undefined;
    _ = try story.load_state(writer.buffered(), &dropped);
    try testing.expectEqual(hash, try story.state_hash());
}

test "`@seed_random` seeds every stream, so the same seed rolls the same" {
    try expect_transcript(
        \\area a
        \\    cue roll
        \\        @seed_random(7)
        \\        | {@random(1, 1000)} {@random(1, 1000)}
        \\        @seed_random(7)
        \\        | {@random(1, 1000)} {@random(1, 1000)}
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\885 961
        \\885 961
        \\= ran out in a
        \\
    );
}

test "a shuffled area takes each playable cue once a round, never one twice in a row" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var rounds = 0
        \\area a @shuffle
        \\    cue one again
        \\        | 1
        \\        do again ? On
        \\    end cue
        \\    cue two again
        \\        | 2
        \\        do again ? On
        \\    end cue
        \\    cue three again
        \\        needs rounds < 100
        \\        | 3
        \\        do again ? On
        \\    end cue
        \\    cue side_one side again
        \\        | Never.
        \\    end cue
        \\    cue never
        \\        needs rounds < 0
        \\        with side_one
        \\    end cue
        \\end area
        \\
    , .unbound);
    const picks: [29]u32 = @splat(1);
    const actual = try kreate_testing.transcript(arena, story, "a", &picks);
    var lines = std.mem.tokenizeScalar(u8, actual, '\n');
    var round: [3]bool = @splat(false);
    var taken: u32 = 0;
    var last: u8 = 0;
    while (lines.next()) |line| {
        if (line[0] == '=' or line[0] == '>' or line[0] == ' ') continue;
        try testing.expectEqual(1, line.len);
        const cue = line[0];
        try testing.expect(cue != last);
        try testing.expect(!round[cue - '1']);
        round[cue - '1'] = true;
        taken += 1;
        if (taken % 3 == 0) round = @splat(false);
        last = cue;
    }
    try testing.expectEqual(30, taken);
}

test "more than 64 cues in one step fail it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    const writer = &source.writer;
    try writer.writeAll("area a\n");
    for (0..65) |cue| try writer.print("    cue c{d}\n        | {d}\n    end cue\n", .{ cue, cue });
    try writer.writeAll("end area\n");
    const story = try kreate_testing.story_from(arena, source.written(), .unbound);
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    try testing.expectError(error.CueLimit, story.step());
    try testing.expectEqual(64, story.run.output.lines_count);
}

test "spoken lines and tag rows print as the cue's rows reach them" {
    try expect_transcript(
        \\character mara
        \\    | Mara
        \\end character
        \\area a
        \\    cue greet
        \\        # scene: pier
        \\        mara: (warm) | Glad it's you.
        \\        | The gulls cried.
        \\    end cue
        \\end area
        \\
    , "a", &.{},
        \\mara [Mara] (warm) : Glad it's you. #scene: pier
        \\The gulls cried.
        \\= ran out in a
        \\
    );
}
