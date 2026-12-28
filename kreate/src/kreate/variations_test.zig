//! Variation rows and inline variations (variations.zig, spec §5.7, §6.2): a test story's
//! steps, as a transcript (testing.zig).

const std = @import("std");
const testing = std.testing;
const kreate_testing = @import("testing.zig");

fn expect_transcript(source: []const u8, picks: []const u32, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const actual = try kreate_testing.transcript(arena, story, "a", picks);
    try testing.expectEqualStrings(expected, actual);
}

test "variation rows: `@stopping`, `@cycle` and `@once`, each with its own counter" {
    try expect_transcript(
        \\area a
        \\    cue square again
        \\        @stopping: | Empty.
        \\        else: | Filling.
        \\        else: | Full.
        \\        @cycle: | Tick.
        \\        else: | Tock.
        \\            also: | (a pause)
        \\        @once: | First.
        \\        else: | Second.
        \\        do again ? On
        \\    end cue
        \\end area
        \\
    , &.{ 1, 1, 1 },
        \\Empty.
        \\Tick.
        \\First.
        \\= menu
        \\  1. On
        \\> 1
        \\Filling.
        \\Tock.
        \\(a pause)
        \\Second.
        \\= menu
        \\  1. On
        \\> 1
        \\Full.
        \\Tick.
        \\= menu
        \\  1. On
        \\> 1
        \\Full.
        \\Tock.
        \\(a pause)
        \\= menu
        \\  1. On
        \\
    );
}

test "inline variations count only when reached, and a used-up `@once` takes its space" {
    try expect_transcript(
        \\var loud = false
        \\area a
        \\    cue square again
        \\        | The bell {@cycle: rang / tolled}{if loud: , {@cycle: loudly / softly}}.
        \\        | A {@once: first / second} gull cried.
        \\        loud = true
        \\        do again ? On
        \\    end cue
        \\end area
        \\
    , &.{ 1, 1 },
        \\The bell rang.
        \\A first gull cried.
        \\= menu
        \\  1. On
        \\> 1
        \\The bell tolled, loudly.
        \\A second gull cried.
        \\= menu
        \\  1. On
        \\> 1
        \\The bell rang, softly.
        \\A gull cried.
        \\= menu
        \\  1. On
        \\
    );
}

test "a variation's choice may move, and a title's variation counts when collected" {
    try expect_transcript(
        \\area a
        \\    cue square again
        \\        @stopping: | Stay.
        \\        else: go b
        \\        do again ? {@cycle: Look / Peer}
        \\    end cue
        \\end area
        \\area b
        \\    cue gate
        \\        | The gate.
        \\    end cue
        \\end area
        \\
    , &.{ 1, 1 },
        \\Stay.
        \\= menu
        \\  1. Look
        \\> 1
        \\The gate.
        \\= ran out in b
        \\
    );
}

test "`@shuffle` shows every choice once a round, a new order each, never one twice in a row" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue square again
        \\        @shuffle: | 1
        \\        else: | 2
        \\        else: | 3
        \\        else: | 4
        \\        do again ? On
        \\    end cue
        \\end area
        \\
    , .unbound);
    const picks: [199]u32 = @splat(1);
    const actual = try kreate_testing.transcript(arena, story, "a", &picks);
    var lines = std.mem.tokenizeScalar(u8, actual, '\n');
    var round: [4]bool = @splat(false);
    var orders: [50][4]u8 = undefined;
    var shown: u32 = 0;
    var last: u8 = 0;
    while (lines.next()) |line| {
        if (line[0] == '=' or line[0] == '>' or line[0] == ' ') continue;
        const choice = line[0];
        try testing.expect(choice != last);
        try testing.expect(!round[choice - '1']);
        round[choice - '1'] = true;
        orders[shown / 4][shown % 4] = choice;
        shown += 1;
        if (shown % 4 == 0) round = @splat(false);
        last = choice;
    }
    try testing.expectEqual(200, shown);
    // The rounds' orders differ: 50 rounds of 4 choices take more than one order.
    var different: u32 = 0;
    for (orders[1..]) |order| different += @intFromBool(!std.mem.eql(u8, &order, &orders[0]));
    try testing.expect(different > 0);
}
