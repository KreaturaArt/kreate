//! A session played again (spec §11.4.5): every sample's on its own story, from the start and
//! after steps back; and on stories whose files change, a pick for each way its option may
//! have changed.

const std = @import("std");
const testing = std.testing;
const kreate = @import("kreate");
const play_module = @import("play.zig");
const save_test_test = @import("save_test_test.zig");
const Bench = save_test_test.Bench;
const Stage = @import("play_stage.zig").Stage;

const play_again = kreate.console_replay.play_again;

fn hash_of(stage: *const Stage) !u64 {
    return stage.take.console.runner.story.state_hash();
}

/// Plays `commands` as if each were typed.
fn type_all(stage: *Stage, commands: []const []const u8) !void {
    const session = stage.session;
    const story = stage.take.console.runner.story;
    for (commands) |typed| {
        const played = session.played;
        // As the session shows it: a pick by its title.
        const written = stage.context.out;
        const start = written.end;
        const did = try stage.take.console.run_line(typed);
        try testing.expectEqual(.acted, did);
        const text = try stage.context.arena.dupe(u8, written.buffered()[start..]);
        written.end = start;
        if (session.played == played) continue;
        const tape = &session.tapes[session.current];
        const command = &tape.commands[session.played - 1];
        const next: kreate.session.Next = .{
            .kind = command.kind,
            .place = null,
            .text = tape.bytes[command.text.start..][0..command.text.count],
        };
        try written.writeAll("> ");
        try next.write(written);
        try written.print("\n{s}", .{text});
        try testing.expect(story == stage.take.console.runner.story);
    }
}

/// The sample's golden session, again from its start, after a step back, and after the last
/// turn is played once more.
fn play_sample_again(
    arena: std.mem.Allocator,
    sample: *const save_test_test.Sample,
    cwd: std.Io.Dir,
) !void {
    var bench: Bench = .init(arena, cwd);
    const context = bench.context();
    const session = try arena.create(kreate.session.Session);
    var stage = Stage.open(&context, sample.story, session) orelse
        return error.TestUnexpectedResult;
    defer stage.close();
    try type_all(&stage, try save_test_test.commands_of(arena, sample.commands));
    const first = try arena.dupe(u8, bench.out.written());
    const hash = try hash_of(&stage);
    const played = session.played;
    const turns_count = session.turns_count();
    try testing.expect(turns_count > 1);

    for ([_]bool{ false, true }) |relinks| {
        bench.out.clearRetainingCapacity();
        try testing.expect(stage.renew(relinks));
        try play_again(stage.take.console, 0, .all);
        try testing.expectEqualStrings(first, bench.out.written());
        try testing.expectEqual(hash, try hash_of(&stage));
        try testing.expectEqual(played, session.played);
    }

    // One turn back shows what was printed from the turn before it on, which stays.
    bench.out.clearRetainingCapacity();
    try testing.expect(stage.renew(false));
    try play_again(stage.take.console, 1, .last_turn);
    try testing.expect(std.mem.indexOf(u8, first, bench.out.written()) != null);
    try testing.expectEqual(turns_count - 1, session.turns_count());
    try testing.expectEqual(0, session.waiting_count());

    // And all the way.
    try testing.expect(stage.renew(false));
    try play_again(stage.take.console, turns_count - 1, .last_turn);
    try testing.expectEqual(0, session.turns_count());
    try testing.expect(stage.take.console.runner.story.idle());
}

test "a session of every sample plays the same again, and steps back" {
    for (&save_test_test.samples) |*sample| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var temporary = testing.tmpDir(.{});
        defer temporary.cleanup();
        try save_test_test.copy_sample(arena, sample, temporary.dir);
        play_sample_again(arena, sample, temporary.dir) catch |failure| {
            std.debug.print("{s}\n", .{sample.story});
            return failure;
        };
    }
}

/// A `kreate play` of the script a.krt, whose text changes between its lines.
const Changing = struct {
    arena: std.mem.Allocator,
    bench: Bench,
    context: @import("context.zig").Context = undefined,
    stage: Stage = undefined,

    fn write(changing: *Changing, options: []const u8) !void {
        const source = try std.fmt.allocPrint(changing.arena, "var gold = 9\narea a\n" ++
            "    cue c again\n        | A stall.\n{s}    end cue\nend area\n", .{options});
        try changing.bench.cwd.writeFile(testing.io, .{ .sub_path = "a.krt", .data = source });
    }

    /// Links the story as it is now, plays the session on it, and returns what came.
    fn reload(changing: *Changing) ![]const u8 {
        changing.bench.out.clearRetainingCapacity();
        if (!changing.stage.renew(true)) {
            std.debug.print("{s}", .{changing.bench.err.written()});
            return error.TestUnexpectedResult;
        }
        try play_again(changing.stage.take.console, 0, .all);
        return changing.bench.out.written();
    }
};

/// The number picked of `options_before`, the options as they are changed, and what the pick
/// prints then: null if it stops the session.
const Change = struct { pick: []const u8, options: []const u8, prints: ?[]const u8 };

const bread = titled("? Bread", "You eat.");
const cheese = titled("? Cheese", "You nibble.");
const wine = titled("wine ? Wine", "You drink.");
const leave = "        do ? Leave\n            finish\n";
const options_before = bread ++ cheese ++ wine ++ leave;

const changes = [_]Change{
    // The text it prints.
    .{ .pick = "1", .options = titled("? Bread", "You feast.") ++ leave, .prints = "You feast." },
    // Moved.
    .{ .pick = "2", .options = wine ++ leave ++ cheese ++ bread, .prints = "You nibble." },
    .{ .pick = "3", .options = wine ++ leave ++ cheese ++ bread, .prints = "You drink." },
    // Its title mended, where it stood.
    .{
        .pick = "2",
        .options = bread ++ titled("? Goat's cheese", "You nibble.") ++ wine ++ leave,
        .prints = "You nibble.",
    },
    // A name keeps it through both, and one with a new name is found by its title.
    .{ .pick = "3", .options = leave ++ titled("wine ? Red", "You sip."), .prints = "You sip." },
    .{ .pick = "3", .options = leave ++ titled("red ? Wine", "You sip."), .prints = "You sip." },
    .{ .pick = "2", .options = leave ++ titled("feta ? Cheese", "Salt."), .prints = "Salt." },
    // Removed: the next one isn't taken for it.
    .{ .pick = "2", .options = bread ++ wine ++ leave, .prints = null },
    .{ .pick = "3", .options = bread ++ cheese ++ leave, .prints = null },
    // Removed, and another one makes as many of them.
    .{ .pick = "1", .options = cheese ++ wine ++ leave ++ titled("? Fig", "."), .prints = null },
    // Two have its title now: the key says which.
    .{
        .pick = "1",
        .options = titled("rye ? Bread", "You chew.") ++ cheese ++ bread ++ leave,
        .prints = "You eat.",
    },
};

/// An option of the name and title `head` that prints `text`.
fn titled(comptime head: []const u8, comptime text: []const u8) []const u8 {
    return "        do " ++ head ++ "\n            | " ++ text ++ "\n";
}

test "a pick finds its option in a changed menu, or stops the session" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (changes, 0..) |change, index| {
        errdefer std.debug.print("change {d}\n", .{index});
        var temporary = testing.tmpDir(.{});
        defer temporary.cleanup();
        var changing: Changing = .{ .arena = arena, .bench = .init(arena, temporary.dir) };
        try changing.write(options_before);
        const context = changing.bench.context();
        const session = try arena.create(kreate.session.Session);
        changing.stage = Stage.open(&context, "a.krt", session).?;
        defer changing.stage.close();
        try type_all(&changing.stage, &.{ "seed 4", "start a", change.pick });
        const hash = try hash_of(&changing.stage);

        try changing.write(change.options);
        const came = try changing.reload();
        if (change.prints) |text| {
            errdefer std.debug.print("{s}", .{came});
            try testing.expect(std.mem.indexOf(u8, came, text) != null);
            try testing.expectEqual(3, session.played);
        } else {
            try testing.expect(std.mem.endsWith(u8, came, "no option of the menu is that one\n" ++
                "The session stops before it: 1 waits. 'reload' tries again, and the next " ++
                "command that acts takes their place.\n"));
            try testing.expectEqual(2, session.played);
            try testing.expectEqual(1, session.waiting_count());
        }
        // Put back, the session is where it was.
        try changing.write(options_before);
        _ = try changing.reload();
        try testing.expectEqual(hash, try hash_of(&changing.stage));
        try testing.expectEqual(0, session.waiting_count());
    }
}

test "a session that began at the story's start begins where that is now" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Case = struct { begins: bool, turns: []const []const u8, came: []const u8 };
    const cases = [_]Case{
        .{ .begins = true, .turns = &.{"start a"}, .came = "> start b\n| B.\n" },
        .{ .begins = false, .turns = &.{"start a"}, .came = "The session stops before it" },
        // Another first turn.
        .{ .begins = true, .turns = &.{ "start a", "back", "start c" }, .came = "> start c\n| C." },
    };
    const tail = "area c\n    cue d\n        | C.\n    end cue\nend area\n";
    for (cases) |case| {
        var temporary = testing.tmpDir(.{});
        defer temporary.cleanup();
        var changing: Changing = .{ .arena = arena, .bench = .init(arena, temporary.dir) };
        const head = "area {s}\n    cue d\n        | {s}.\n    end cue\nend area\n" ++ tail;
        const file: std.Io.Dir.WriteFileOptions = .{ .sub_path = "a.krt", .data = undefined };
        var before = file;
        before.data = try std.fmt.allocPrint(arena, head, .{ "a", "A" });
        try temporary.dir.writeFile(testing.io, before);
        const context = changing.bench.context();
        const session = try arena.create(kreate.session.Session);
        changing.stage = Stage.open(&context, "a.krt", session).?;
        defer changing.stage.close();
        for (case.turns) |turn| {
            if (std.mem.eql(u8, turn, "back")) {
                try testing.expect(changing.stage.renew(false));
                try play_again(changing.stage.take.console, 1, .all);
                continue;
            }
            _ = try changing.stage.take.console.run_line(turn);
            if (session.played == 1 and std.mem.eql(u8, turn, "start a")) {
                session.begins_at_start = case.begins;
            }
        }
        var after = file;
        after.data = try std.fmt.allocPrint(arena, head, .{ "b", "B" });
        try temporary.dir.writeFile(testing.io, after);
        const came = try changing.reload();
        errdefer std.debug.print("{s}", .{came});
        try testing.expect(std.mem.indexOf(u8, came, case.came) != null);
    }
}

test "a session goes on without what a changed story refuses, and stops at a turn" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    const before = "enum Sign: .bell\non happen(.bell): rung\nvar gold = 1\nvar tin = 1\n" ++
        "area a\n    cue c\n        | {gold}\n    end cue\nend area\n" ++
        "area rung\n    cue d again\n        | Ding.\n    end cue\nend area\n";
    try cwd.writeFile(io, .{ .sub_path = "a.krt", .data = before });
    var bench: Bench = .init(arena, cwd);
    const context = bench.context();
    const session = try arena.create(kreate.session.Session);
    var stage = Stage.open(&context, "a.krt", session).?;
    defer stage.close();
    try type_all(&stage, &.{ "set gold = 5", "set tin = 2", "start a", "send happen(.bell)" });
    const hash = try hash_of(&stage);

    // Broken: the old story stays.
    try cwd.writeFile(io, .{ .sub_path = "a.krt", .data = "area a\n    cue c\n" });
    try testing.expect(!stage.renew(true));
    try testing.expect(bench.err.written().len > 0);
    try testing.expectEqual(hash, try hash_of(&stage));
    try testing.expectEqual(4, session.played);

    // Without `tin`, and with nobody to answer.
    const after = "enum Sign: .bell\nvar gold = 1\narea a\n    cue c\n        | {gold}!\n" ++
        "    end cue\nend area\n";
    try cwd.writeFile(io, .{ .sub_path = "a.krt", .data = after });
    bench.out.clearRetainingCapacity();
    try testing.expect(stage.renew(true));
    try play_again(stage.take.console, 0, .all);
    try testing.expectEqualStrings(
        \\> set gold = 5
        \\ok
        \\> set tin = 2
        \\'tin' names no variable or extern function
        \\The story refuses it now: it is left out.
        \\> start a
        \\| 5!
        \\ended: nothing left in a
        \\> send happen(.bell)
        \\unanswered
        \\The session stops before it: 1 waits.
    ++ " 'reload' tries again, and the next command that acts takes their place.\n",
        bench.out.written(),
    );
    try testing.expectEqual(2, session.played);
    try testing.expectEqual(1, session.waiting_count());
}
