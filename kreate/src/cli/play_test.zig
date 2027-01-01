//! `kreate play` (play.zig, spec §8.10.4, §11.4): whole sessions on two samples, the reader's
//! lines in and the terminal's text out, and what it says when there is nothing to play.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");
const play_module = @import("play.zig");

const Status = cli.Status;
const line_count_max = 256;

/// Plays with the lines of `input`, and returns the status and what was written to `out`
/// and `err`.
fn run_play(
    arena: std.mem.Allocator,
    cwd: std.Io.Dir,
    playing: *const play_module.Playing,
    input: []const u8,
) !struct { status: Status, out: []const u8, err: []const u8 } {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var in: std.Io.Reader = .fixed(input);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = cwd,
        .out = &out.writer,
        .err = &err.writer,
        .in = &in,
    };
    const status = play_module.play_seeded(&context, playing, 7);
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

/// Plays a sample with the lines the golden test/plays/NAME.txt shows after its
/// prompts, and compares all that is written with the golden.
fn expect_session(playing: *const play_module.Playing, comptime name: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cwd = std.Io.Dir.cwd();
    const golden = try cwd.readFileAlloc(
        testing.io,
        "test/plays/" ++ name ++ ".txt",
        arena,
        .limited(256 * 1024),
    );
    var input: std.Io.Writer.Allocating = .init(arena);
    var lines = std.mem.splitScalar(u8, golden, '\n');
    var typed_count: u32 = 0;
    const own_count: u32 = if (playing.language == null) 2 else 3;
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "> ")) continue;
        typed_count += 1;
        try testing.expect(typed_count <= line_count_max);
        // The first ones are what `play` does itself.
        if (typed_count > own_count) try input.writer.print("{s}\n", .{line[2..]});
    }
    const played = try run_play(arena, cwd, playing, input.written());
    try testing.expectEqualStrings("", played.err);
    try testing.expectEqual(Status.ok, played.status);
    try testing.expectEqualStrings(golden, played.out);
}

test "kreate play: the first sample, from its title to its end" {
    try expect_session(&.{ .path = "../samples/01_last_ferry.krt" }, "last_ferry");
}

test "kreate play: a story of levels, events and a routine" {
    try expect_session(&.{ .path = "../samples/story", .start = "harbour.talk_mara" }, "story");
}

test "kreate play: a story in German, and a switch to English" {
    const playing: play_module.Playing = .{
        .path = "../samples/cabin",
        .start = "wick_talks",
        .language = "de",
    };
    try expect_session(&playing, "cabin_de");
}

test "kreate play: the start, a story without one, and the input's end" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.createDirPath(io, "story/cave");
    try cwd.writeFile(io, .{ .sub_path = "story/story.krt", .data = "var gold = 1\n" });
    try cwd.writeFile(io, .{
        .sub_path = "story/cave/cave.krt",
        .data = "area hall\n    cue c\n        | Dark.\n    end cue\nend area\n",
    });

    const without = try run_play(arena, cwd, &.{ .path = "story" }, "");
    try testing.expectEqual(Status.failed, without.status);
    try testing.expectEqualStrings("kreate: 'story' names no start and story.krt has no " ++
        "area: name one with --start PATH\n", without.err);
    const wrong = try run_play(arena, cwd, &.{ .path = "story", .start = "cave.attic" }, "");
    try testing.expectEqual(Status.failed, wrong.status);
    try testing.expectEqualStrings("kreate: 'cave.attic' names no area of 'story'\n", wrong.err);

    // An empty line does nothing, and a line longer than any command is refused.
    const long: [5000]u8 = @splat('9');
    const session_expected =
        \\A number picks an option, 'help' lists the commands.
        \\> seed 7
        \\ok
        \\> start cave.hall
        \\| Dark.
        \\ended: nothing left in cave.hall
        \\The story has ended. 'start' and 'send' play on, 'quit' leaves.
        \\>
    ++ " \n> 1\nno option 1: 0 are offered\n> " ++ long ++
        "\ncolumn 1: a command is at most 4096 bytes long\n> set gold = 2\nok\n> \n";
    const input = "\n  1  \n" ++ long ++ "\nset gold = 2";
    const right = try run_play(arena, cwd, &.{ .path = "story", .start = "cave.hall" }, input);
    try testing.expectEqual(Status.ok, right.status);
    try testing.expectEqualStrings("", right.err);
    try testing.expectEqualStrings(session_expected, right.out);
}

test "kreate play: a run that meets an error hasn't ended the story" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.writeFile(testing.io, .{
        .sub_path = "a.krt",
        .data = "var zero = 0\narea a\n    cue c\n        | {1 / zero}\n    end cue\nend area\n",
    });
    const played = try run_play(arena, cwd, &.{ .path = "a.krt" }, "seed 1\n");
    try testing.expectEqual(Status.ok, played.status);
    try testing.expect(std.mem.indexOf(u8, played.out, "the story met error") != null);
    try testing.expect(std.mem.indexOf(u8, played.out, "The story has ended") == null);
}

test "kreate play: what can't be done right now is said in words" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.writeFile(testing.io, .{
        .sub_path = "a.krt",
        .data = "area a\n    cue c\n        do ? Leave\n    end cue\nend area\n",
    });
    const input = "start a\nresume\n1\nresume\n";
    const played = try run_play(arena_state.allocator(), cwd, &.{ .path = "a.krt" }, input);
    try testing.expectEqual(Status.ok, played.status);
    for ([_][]const u8{
        "a run is active already, and another starts only after its end\n",
        "no use waits for 'resume'\n",
        "no run is active\n",
    }) |text| try testing.expect(std.mem.indexOf(u8, played.out, text) != null);
}

test "kreate play: back, again and reload" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.writeFile(testing.io, .{
        .sub_path = "a.krt",
        .data = "area a\n    cue c again\n        do ? Look\n            | Fog.\n" ++
            "        do ? Leave\n            finish\n    end cue\nend area\n",
    });
    const input = "1\n1\nback\nback 9\nback 0\nagain\n1\nreload\nback 3\nagain\n";
    const played = try run_play(arena, cwd, &.{ .path = "a.krt" }, input);
    try testing.expectEqual(Status.ok, played.status);
    try testing.expectEqualStrings("", played.err);
    try testing.expectEqualStrings(
        \\A number picks an option, 'help' lists the commands.
        \\> seed 7
        \\ok
        \\> start a
        \\  1 "Look"
        \\  2 "Leave"
        \\> 1
        \\| Fog.
        \\  1 "Leave"
        \\> 1
        \\ended
        \\The story has ended. 'start' and 'send' play on, 'quit' leaves.
        \\> back
        \\> pick "Look"
        \\| Fog.
        \\  1 "Leave"
        \\> back 9
        \\only 2 turns were played
        \\> back 0
        \\'back N' takes a number of turns, from 1
        \\> again
        \\> seed 7
        \\ok
        \\> start a
        \\  1 "Look"
        \\  2 "Leave"
        \\> pick "Look"
        \\| Fog.
        \\  1 "Leave"
        \\> 1
        \\ended
        \\The story has ended. 'start' and 'send' play on, 'quit' leaves.
        \\> reload
        \\> seed 7
        \\ok
        \\> start a
        \\  1 "Look"
        \\  2 "Leave"
        \\> pick "Look"
        \\| Fog.
        \\  1 "Leave"
        \\> pick "Leave"
        \\ended
        \\The story has ended. 'start' and 'send' play on, 'quit' leaves.
        \\> back 3
        \\ok
        \\> again
        \\> seed 7
        \\ok
        \\>
    ++ " \n", played.out);
}

test "kreate play: a story that doesn't link, and arguments it doesn't take" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.writeFile(testing.io, .{
        .sub_path = "a.krt",
        .data = "area a\n    cue c\n        go nowhere\n    end cue\nend area\n",
    });
    const played = try run_play(arena, cwd, &.{ .path = "a.krt" }, "");
    try testing.expectEqual(Status.failed, played.status);
    try testing.expectEqualStrings("", played.out);
    try testing.expect(std.mem.indexOf(u8, played.err, "nowhere") != null);

    const refused = [_][]const []const u8{
        &.{ "play", "a.krt", "--language" },
        &.{ "play", "a.krt", "b.krt" },
        &.{ "play", "a.krt", "--start" },
        &.{ "play", "--fast" },
    };
    for (refused) |arguments| {
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        const status = cli.run(&.{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = cwd,
            .out = &out.writer,
            .err = &err.writer,
        }, arguments);
        try testing.expectEqual(Status.usage, status);
        try testing.expect(err.written().len > 0);
    }
}
