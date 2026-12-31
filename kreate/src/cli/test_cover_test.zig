//! `kreate test --cover` (test_cover.zig, spec §11.2.6): what no test reaches is named with its
//! place, over all the tests of a command, and the command then fails.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");
const test_test = @import("test_test.zig");

/// A cue of its own line, a side cue that joins it, a bark, an `ask`, and a fallback.
const wagon =
    \\enum Moment: .dusk, .dawn
    \\on happen(.dusk): calls
    \\on happen(.dawn): healer
    \\extern routine lose_hp(amount: int)
    \\area healer
    \\    cue offers again
    \\        | A wagon.
    \\        do rest ? Rest
    \\            lose_hp(1)
    \\            finish
    \\        do ? Haggle
    \\            | For what?
    \\            ask
    \\                do again ? A tooth
    \\                    finish
    \\                do again ? A song
    \\                    finish
    \\            end ask
    \\        do keep_walking ? Walk on
    \\            lose_hp(1 / (1 - 1))
    \\            finish
    \\        with aside
    \\    end cue
    \\    cue aside side
    \\        | It creaks.
    \\    end cue
    \\end area
    \\area quiet
    \\    cue only
    \\        do
    \\            finish
    \\    end cue
    \\end area
    \\area calls bark
    \\    cue only again
    \\        | Healing!
    \\    end cue
    \\end area
    \\
;

/// A cue that is marked as seen isn't played.
const rests = "seen quiet.only\nstart healer\npick \"Rest\"\n";
const haggles = "start healer\npick \"Haggle\"\npick \"A tooth\"\n" ++
    "start healer\npick \"Haggle\"\npick \"A song\"\n";

const Ran = struct { status: cli.Status, out: []const u8 };

fn covered(
    arena: std.mem.Allocator,
    source: []const u8,
    tests: []const [2][]const u8,
    files: []const []const u8,
) !Ran {
    var temporary = try test_test.folder_of("wagon", source, tests);
    defer temporary.cleanup();
    const command: []const []const u8 = &.{ "test", "wagon", "--cover" };
    const arguments = try std.mem.concat(arena, []const u8, &.{ command, files });
    const ran = try test_test.run_test(arena, temporary.dir, arguments);
    try testing.expectEqualStrings("", ran.err);
    return .{ .status = ran.status, .out = ran.out };
}

test "kreate test --cover: names each option not picked and each cue not played, and fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const tests = [_][2][]const u8{ .{ "a.krtest", rests }, .{ "b.krtest", haggles } };
    const both = try covered(arena, wagon, &tests, &.{});
    try testing.expectEqualStrings(
        \\kreate: 2 tests passed
        \\story.krt:19:9: no test picks healer.keep_walking
        \\story.krt:29:9: no test plays quiet.only
        \\story.krt:30:9: no test takes the fallback of quiet.only
        \\story.krt:35:9: no test plays calls.only
        \\kreate: the tests leave out 2 of 4 cues and 2 of 6 options
        \\
    , both.out);
    try testing.expectEqual(cli.Status.failed, both.status);

    // Only what the files given reach.
    const one = try covered(arena, wagon, &tests, &.{"wagon/tests/a.krtest"});
    try testing.expectEqualStrings(
        \\kreate: 1 test passed
        \\story.krt:11:9: no test picks "Haggle" of healer.offers
        \\story.krt:14:17: no test picks "A tooth" of healer.offers
        \\story.krt:16:17: no test picks "A song" of healer.offers
        \\story.krt:19:9: no test picks healer.keep_walking
        \\story.krt:29:9: no test plays quiet.only
        \\story.krt:30:9: no test takes the fallback of quiet.only
        \\story.krt:35:9: no test plays calls.only
        \\kreate: the tests leave out 2 of 4 cues and 5 of 6 options
        \\
    , one.out);
}

test "kreate test --cover: a story covered in full passes, but not with a test that fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = try std.mem.replaceOwned(u8, arena, wagon, "1 / (1 - 1)", "2");
    const rest = "start healer\npick \"Walk on\"\nstart quiet\nsend happen(.dusk)\n";
    const tests = [_][2][]const u8{
        .{ "a.krtest", rests },
        .{ "b.krtest", haggles },
        .{ "c.krtest", rest },
    };
    const full = try covered(arena, source, &tests, &.{});
    try testing.expectEqualStrings(
        \\kreate: 3 tests passed
        \\kreate: the tests play every cue and pick every option
        \\
    , full.out);
    try testing.expectEqual(cli.Status.ok, full.status);

    const failing = try covered(arena, source, &(tests ++ [_][2][]const u8{
        .{ "d.krtest", "start healer\nexpect ended\n" },
    }), &.{});
    try testing.expectStringEndsWith(failing.out,
        \\kreate: 1 of 4 tests failed
        \\kreate: the tests play every cue and pick every option
        \\
    );
    try testing.expectEqual(cli.Status.failed, failing.status);
}

test "kreate test --cover: a greyed option that is picked isn't taken, its refusal plays" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\area a
        \\    cue c
        \\        do buy ? Buy
        \\            wants false
        \\            else: | No.
        \\            finish
        \\    end cue
        \\end area
        \\
    ;
    const ran = try covered(arena_state.allocator(), source, &.{
        .{ "a.krtest", "start a\npick \"Buy\"\n" },
    }, &.{});
    try testing.expectStringEndsWith(ran.out, "story.krt:3:9: no test picks a.buy\n" ++
        "kreate: the tests leave out 0 of 1 cues and 1 of 1 options\n");
}

test "kreate test --cover: an option that only a translated test picks counts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    const german = "cardgame-workflow/tests/german.krtest";
    const all = try test_test.run_test(arena, samples, &.{
        "test",
        "cardgame-workflow",
        german,
        "--cover",
    });
    try testing.expectStringStartsWith(all.out, "kreate: 1 test passed\n");
    // The test picks an option of each cue that it plays, by its German title.
    const count = std.mem.count(u8, all.out, "no test picks");
    const linked = try std.fmt.allocPrint(arena, "{d} of ", .{count});
    try testing.expect(std.mem.indexOf(u8, all.out, linked) != null);
}
