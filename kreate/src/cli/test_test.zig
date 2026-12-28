//! `kreate test` (test.zig, krtest_run.zig, krtest_expect.zig, spec §11.2): the samples'
//! tests the build covers pass, a test of every command passes, and each kind of failure
//! says what was expected and what came.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");

const story_source =
    \\extern function luck = 1
    \\extern routine pay(amount)
    \\    | Paid {amount}.
    \\end routine
    \\extern routine fight(foe) @wait
    \\var gold = 0
    \\
    \\character hollis
    \\    | Hollis
    \\end character
    \\
    \\area market
    \\cue first once
    \\    | Welcome.
    \\end cue
    \\cue stall
    \\    hollis: (warm) | Luck is {luck}.
    \\    do buy ? Buy
    \\        pay(3)
    \\        gold = gold + 3
    \\    do ? Fight
    \\        fight("brute")
    \\        | Won.
    \\    do ? Steal
    \\        wants gold > 10
    \\        | Never.
    \\    do ? Leave
    \\        finish
    \\end cue
    \\end area
    \\
;

/// Every command that acts, and a check of each kind.
const passing =
    \\seen market.first
    \\start market
    \\expect hollis: (warm) | Luck is 1.
    \\expect options: "Buy", "Fight", ~"Steal", "Leave"
    \\pick "Buy"
    \\expect call pay(3)
    \\expect | Paid 3.
    \\expect var gold == 3
    \\expect var market.buy == true
    \\expect options: "Fight", ~"Steal", "Leave"
    \\pick "Fight"
    \\expect wait fight("brute")
    \\resume
    \\expect | Won.
    \\save
    \\set gold = 20
    \\pick "Leave"
    \\expect ended
    \\load
    \\expect var gold == 3
    \\expect options: ~"Steal", "Leave"
    \\pick "Leave"
    \\set luck = 7
    \\start market
    \\expect hollis: (warm) | Luck is 7.
    \\
;

/// A failure of each kind, one a line.
const failing =
    \\load
    \\resume
    \\start market
    \\expect | Hello.
    \\expect hollis: (cold)
    \\expect options: "Buy"
    \\expect var gold == 2
    \\expect var market.buy == true
    \\expect ended
    \\pick "Haggle"
    \\pick 9
    \\pick "Buy"
    \\expect wait pay(3)
    \\expect | Paid 3.
    \\expect | More.
    \\
;

const Ran = struct { status: cli.Status, out: []const u8, err: []const u8 };

fn run_test(arena: std.mem.Allocator, cwd: std.Io.Dir, arguments: []const []const u8) !Ran {
    const out_bytes = try arena.alloc(u8, 16 * 1024);
    const err_bytes = try arena.alloc(u8, 16 * 1024);
    var out: std.Io.Writer = .fixed(out_bytes);
    var err: std.Io.Writer = .fixed(err_bytes);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .cwd = cwd,
        .out = &out,
        .err = &err,
    };
    const status = cli.run(&context, arguments);
    return .{ .status = status, .out = out.buffered(), .err = err.buffered() };
}

/// A folder with the shop story and its tests `tests`, each a name and a source.
fn shop(tests: []const [2][]const u8) !testing.TmpDir {
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    errdefer temporary.cleanup();
    try temporary.dir.createDirPath(io, "shop/tests");
    try temporary.dir.writeFile(io, .{ .sub_path = "shop/story.krt", .data = story_source });
    for (tests) |entry| {
        var path_buffer: [256]u8 = undefined;
        const path = try std.fmt.bufPrint(&path_buffer, "shop/tests/{s}", .{entry[0]});
        try temporary.dir.writeFile(io, .{ .sub_path = path, .data = entry[1] });
    }
    return temporary;
}

test "kreate test: the card-game and road samples' tests pass" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    const card_game = try run_test(arena, samples, &.{ "test", "cardgame-workflow" });
    try testing.expectEqualStrings("kreate: 2 tests passed\n", card_game.out);
    try testing.expectEqual(cli.Status.ok, card_game.status);
    const road = try run_test(arena, samples, &.{ "test", "road" });
    try testing.expectEqualStrings("kreate: 1 test passed\n", road.out);
    try testing.expectEqual(cli.Status.ok, road.status);
}

test "kreate test: a test of every command passes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = try shop(&.{.{ "pass.krtest", passing }});
    defer temporary.cleanup();
    const ran = try run_test(arena_state.allocator(), temporary.dir, &.{ "test", "shop" });
    try testing.expectEqualStrings("kreate: 1 test passed\n", ran.out);
    try testing.expectEqualStrings("", ran.err);
    try testing.expectEqual(cli.Status.ok, ran.status);
}

test "kreate test: each failure says what was expected and what came" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = try shop(&.{
        .{ "fail.krtest", failing },
        .{ "pass.krtest", passing },
        .{ "unchecked.krtest", "start bazaar\nexpect var silver == 1\n" },
        .{ "unread.krtest", "start market\nexpect wat\n" },
    });
    defer temporary.cleanup();
    const ran = try run_test(arena_state.allocator(), temporary.dir, &.{ "test", "shop" });
    try testing.expectEqualStrings(
        \\shop/tests/fail.krtest:1: 'load' needs a 'save' before it
        \\shop/tests/fail.krtest:2: the story met error NoRun
        \\shop/tests/fail.krtest:4: expected | Hello.; came | Welcome.
        \\shop/tests/fail.krtest:5: expected hollis: (cold); came hollis: (warm) | Luck is 1.
        \\shop/tests/fail.krtest:6: expected options: "Buy"; came "Buy", "Fight", ~"Steal", "Leave"
        \\shop/tests/fail.krtest:7: expected gold == 2; came 0
        \\shop/tests/fail.krtest:8: expected market.buy == true; came false
        \\shop/tests/fail.krtest:9: expected the run to have ended; it waits for a pick
        \\shop/tests/fail.krtest:10: no option "Haggle" is offered
        \\shop/tests/fail.krtest:11: no option 9: 4 are offered
        \\shop/tests/fail.krtest:13: expected wait pay(3); came pay(3), and the run doesn't wait
        \\shop/tests/fail.krtest:15: expected | More.; came no line
        \\shop/tests/unchecked.krtest:1: 'bazaar' names no area
        \\shop/tests/unchecked.krtest:2: 'silver' names no variable or history
        \\shop/tests/unread.krtest:2:11: 'expect SPEAKER: (TONE) | TEXT', or 'expect | TEXT'
        \\kreate: 3 of 4 tests failed
        \\
    , ran.out);
    try testing.expectEqual(cli.Status.failed, ran.status);
}

test "kreate test: the files given run, and only those" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = try shop(&.{
        .{ "fail.krtest", failing },
        .{ "pass.krtest", passing },
    });
    defer temporary.cleanup();
    const arena = arena_state.allocator();
    const given = [_][]const u8{ "test", "shop", "shop/tests/pass.krtest" };
    const ran = try run_test(arena, temporary.dir, &given);
    try testing.expectEqualStrings("kreate: 1 test passed\n", ran.out);
    try testing.expectEqual(cli.Status.ok, ran.status);
    const absent = [_][]const u8{ "test", "shop", "shop/tests/no.krtest" };
    const missing = try run_test(arena, temporary.dir, &absent);
    try testing.expectEqualStrings(
        "kreate: can't read 'shop/tests/no.krtest': FileNotFound\n",
        missing.err,
    );
    try testing.expectEqual(cli.Status.failed, missing.status);
    const twice = try run_test(arena, temporary.dir, &.{ "test", "shop", "shop" });
    try testing.expectEqual(cli.Status.usage, twice.status);
}
