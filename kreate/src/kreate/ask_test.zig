//! Asks and waiting uses (rows.zig, run.zig, spec §5.8, §8.6): a test story's run with
//! scripted picks and resumes, as a transcript (testing.zig).

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;

fn expect_transcript(source: []const u8, picks: []const u32, expected: []const u8) !void {
    try expect_hosted(source, .unbound, picks, expected);
}

fn expect_hosted(
    source: []const u8,
    host: Host,
    picks: []const u32,
    expected: []const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, host);
    const actual = try kreate_testing.transcript(arena, story, "a", picks);
    try testing.expectEqualStrings(expected, actual);
}

test "after an ask's pick: its option's rows, the rows after it, then the cue's menu" {
    try expect_transcript(
        \\area a
        \\    cue before again
        \\        | Before, once a step.
        \\    end cue
        \\    cue face_off
        \\        | Whose stall is better?
        \\        ask
        \\            do ? Wren's
        \\                | You sided with Wren.
        \\            do ? Neither
        \\                | You stayed out of it.
        \\        end ask
        \\        | Hilde pushed between them.
        \\        do ? Walk on
        \\            | You walked on.
        \\    end cue
        \\    cue after
        \\        | After.
        \\    end cue
        \\end area
        \\
    , &.{ 2, 1 },
        \\Before, once a step.
        \\Whose stall is better?
        \\= menu
        \\  1. Wren's
        \\  2. Neither
        \\> 2
        \\You stayed out of it.
        \\Hilde pushed between them.
        \\= menu
        \\  1. Walk on
        \\> 1
        \\You walked on.
        \\Before, once a step.
        \\After.
        \\= ran out in a
        \\
    );
}

test "an ask in an option's rows, nested asks, and a passage after them" {
    try expect_transcript(
        \\area a
        \\    cue stall
        \\        do ? Talk
        \\            ask
        \\                do ? About spices
        \\                    ask
        \\                        do ? Saffron
        \\                            | Saffron, then.
        \\                    end ask
        \\                    | Spices done.
        \\            end ask
        \\            | Talk done.
        \\    end cue
        \\    cue passage
        \\        | A passage.
        \\    end cue
        \\end area
        \\
    , &.{ 1, 1, 1 },
        \\= menu
        \\  1. Talk
        \\> 1
        \\= menu
        \\  1. About spices
        \\> 1
        \\= menu
        \\  1. Saffron
        \\> 1
        \\Saffron, then.
        \\Spices done.
        \\Talk done.
        \\A passage.
        \\= ran out in a
        \\
    );
}

test "an ask takes a fallback when nothing titled is collected, and is skipped with none" {
    try expect_transcript(
        \\var coins = 0
        \\area a
        \\    cue stall
        \\        ask
        \\            do ? Hidden
        \\                needs coins > 0
        \\            do
        \\                | The fallback.
        \\                coins + 1
        \\        end ask
        \\        ask
        \\            do ? Hidden too
        \\                needs coins > 5
        \\        end ask
        \\        | Coins {coins}, turns {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\The fallback.
        \\Coins 1, turns 1.
        \\= ran out in a
        \\
    );
}

test "a move in an ask ends it and its cue; a refusal keeps it waiting" {
    try expect_transcript(
        \\var trust = 0
        \\area a
        \\    cue stall
        \\        ask
        \\            do trusted ? Trust me
        \\                wants trust > 0
        \\                else: | Not yet.
        \\            do ? Leave
        \\                go b
        \\        end ask
        \\        | Never printed.
        \\    end cue
        \\end area
        \\area b
        \\    cue square
        \\        | The square, {@times(a.trusted)} {@turns()}.
        \\    end cue
        \\end area
        \\
    , &.{ 1, 2 },
        \\= menu
        \\  1. (greyed) Trust me
        \\  2. Leave
        \\> 1
        \\Not yet.
        \\= menu
        \\  1. (greyed) Trust me
        \\  2. Leave
        \\> 2
        \\The square, 0 2.
        \\= ran out in b
        \\
    );
}

/// A host that binds every extern routine, records its uses and takes a coin each time.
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
        const name = tree.strings.get(tree.declarations[declaration].name);
        recorder.text.writer.print("{s} {d}\n", .{ name, arguments.len }) catch unreachable;
        const coins = kreate_testing.value_of(story, "coins").?.whole;
        story.set_value("coins", .{ .whole = coins - 1 }, heap) catch unreachable;
    }
};

test "a bound waiting use ends the step until `resume`, which goes on after it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var recorder: Recorder = .{ .text = .init(arena) };
    const host: Host = .{
        .context = &recorder,
        .binds_routine = Recorder.binds,
        .call_routine = Recorder.call,
    };
    try expect_hosted(
        \\var coins = 5
        \\extern routine fight(foe, rounds) @wait
        \\area a
        \\    cue before again
        \\        | Before, once a step.
        \\    end cue
        \\    cue arena
        \\        | A foe.
        \\        fight("wolf", 3)
        \\        | Coins {coins}.
        \\        do ? On
        \\            fight("bear", 1)
        \\            | After the bear, coins {coins}.
        \\    end cue
        \\end area
        \\
    , host, &.{ 1, 0, 1, 0 },
        \\Before, once a step.
        \\A foe.
        \\= waiting fight("wolf", 3)
        \\> 1
        \\= error UseWaiting
        \\> resume
        \\Coins 4.
        \\= menu
        \\  1. On
        \\> 1
        \\= waiting fight("bear", 1)
        \\> resume
        \\After the bear, coins 3.
        \\Before, once a step.
        \\= ran out in a
        \\
    );
    try testing.expectEqualStrings("fight 2\nfight 2\n", recorder.text.written());
}

test "an unbound waiting routine runs its rows and doesn't wait" {
    try expect_transcript(
        \\extern routine fight(foe) @wait
        \\    | A fallback fight with the {foe}.
        \\end routine
        \\area a
        \\    cue arena
        \\        fight("wolf")
        \\        | After.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\A fallback fight with the wolf.
        \\After.
        \\= ran out in a
        \\
    );
}

test "`resume` with no use waiting and `step` while one waits are refused" {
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
        \\extern routine fight @wait
        \\area a
        \\    cue arena
        \\        fight()
        \\    end cue
        \\end area
        \\
    , host);
    try testing.expectError(error.NoRun, story.@"resume"());
    const heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    try testing.expectError(error.NothingWaits, story.@"resume"());
    try testing.expectEqual(.waiting, (try story.step()).end);
    try testing.expectError(error.UseWaiting, story.step());
    try story.@"resume"();
    try testing.expectError(error.NothingWaits, story.@"resume"());
    try testing.expectEqual(.ran_out, (try story.step()).end);
    try testing.expect(story.waiting_use() == null);
}
