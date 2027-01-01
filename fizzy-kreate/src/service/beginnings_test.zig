//! Where the player begins (player.zig, events.zig): at an event, at a line of a script, with a
//! seed and in a language.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Stall = @import("player_test.zig").Stall;

const fair = "../samples/story/fair/fair.krt";

/// Plays the sample that has the script.
fn open_sample(play: *Stall, script: []const u8) ![]const u8 {
    try play.init("var gold = 1\n");
    errdefer play.deinit();
    const path = try play.bench.path_of(script);
    play.bench.service.desk.put(path, try play.bench.text_of(script));
    try play.do(.{ .order = .open, .words = .of(path) });
    try play.bench.rest();
    try play.look();
    return path;
}

fn line_of(play: *Stall, words: []const u8) !u32 {
    const text = try play.bench.text_of(fair);
    const at = std.mem.indexOf(u8, text, words).?;
    return @intCast(std.mem.count(u8, text[0..at], "\n"));
}

/// The commands of the session, a turn or a setting each.
fn commands_of(play: *Stall) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    for (play.scene.rows.slice()) |*row| {
        if (row.kind != .turn and row.kind != .setting) continue;
        try text.writer.print("{s}\n", .{row.text.slice()});
    }
    return text.written();
}

test "the events of a story, and one that is played" {
    var play: Stall = undefined;
    const path = try open_sample(&play, fair);
    defer play.deinit();
    // Its manifest names where a reader starts.
    try testing.expect(play.scene.has_start);
    const events = play.scene.events.slice();
    try testing.expectEqual(17, events.len);
    const talk = for (events) |*event| {
        if (std.mem.eql(u8, event.text.slice(), "talk(fair.fenn)")) break event;
    } else return error.NotFound;
    try testing.expectEqualStrings("fair.quarrel, fair.fenn_stall", talk.areas.slice());
    try testing.expectEqualStrings("fair", talk.level.slice());
    try testing.expectEqualStrings("level fair\nsend talk(fair.fenn)", talk.opening.slice());
    try testing.expectEqualStrings(path, talk.path.slice());
    try testing.expectEqual(try line_of(&play, "on talk: quarrel or fenn_stall"), talk.line);

    for (0..2) |_| {
        try play.do(.{ .order = .begin, .words = talk.opening });
        try testing.expectEqual(.menu, play.scene.state);
        try testing.expectEqual(1, play.scene.turns_count);
        try testing.expectEqualStrings(talk.opening.slice(), std.mem.trimEnd(
            u8,
            try commands_of(&play),
            "\n",
        ));
    }
}

test "a line of a script is played" {
    var play: Stall = undefined;
    const path = try open_sample(&play, fair);
    defer play.deinit();
    const cases = [_]struct { []const u8, []const u8 }{
        // Above every area.
        .{ "// Covers: a level's own items", "start fair.gate_walk" },
        .{ "// S9: counted per visit.", "start fair.fenn_stall" },
        .{ "on use(board, .lantern)", "send use(fair.board, .lantern)" },
        .{ "    cue calls", "send near(fair.tam)" },
    };
    for (cases) |case| {
        const words, const command = case;
        try play.do(.{
            .order = .begin_at,
            .words = .of(path),
            .number = try line_of(&play, words),
        });
        const arena = play.bench.arena.allocator();
        const expected = try std.fmt.allocPrint(arena, "level fair\n{s}\n", .{command});
        try testing.expectEqualStrings(expected, try commands_of(&play));
    }
    // What plays stays.
    try play.do(.{ .order = .begin_at, .words = .of("nowhere.krt") });
    const rows = play.scene.rows.slice();
    try testing.expectEqualStrings(
        "the file isn't one of the story that plays",
        rows[rows.len - 1].text.slice(),
    );
    try testing.expectEqual(1, play.scene.turns_count);
}

test "a line is played once the story links" {
    var play: Stall = undefined;
    try play.init("var gold = 1\n");
    defer play.deinit();
    const path = try play.bench.path_of(fair);
    play.bench.service.desk.put(path, try play.bench.text_of(fair));
    play.bench.service.stand.send(&.{ .order = .open, .words = .of(path) });
    const line = try line_of(&play, "// S9: counted per visit.");
    play.bench.service.stand.send(&.{ .order = .begin_at, .words = .of(path), .number = line });
    try play.bench.rest();
    try play.look();
    try testing.expectEqualStrings(
        "level fair\nstart fair.fenn_stall\n",
        try commands_of(&play),
    );
}

fn says(play: *Stall, words: []const u8) bool {
    for (play.scene.rows.slice()) |*row| {
        if (std.mem.indexOf(u8, row.text.slice(), words) != null) return true;
    }
    return false;
}

test "a session in another language, and with a seed" {
    var play: Stall = undefined;
    _ = try open_sample(&play, "../samples/cabin/story.krt");
    defer play.deinit();
    try testing.expectEqualStrings("en", play.scene.language.slice());
    try testing.expect(std.mem.indexOf(u8, play.scene.languages.slice(), "de\n") != null);
    try testing.expect(play.scene.has_start);
    try play.do(.{ .order = .begin, .words = .of("start wick_talks") });
    try play.pick(1);
    try testing.expect(says(&play, "Don't promise."));
    try play.do(.{ .order = .speak, .words = .of("de") });
    try testing.expectEqualStrings("de", play.scene.language.slice());
    try testing.expectEqual(2, play.scene.turns_count);
    try testing.expect(!says(&play, "Don't promise."));
    try testing.expect(!play.scene.is_right_to_left);
    try play.type_line("language en");
    try testing.expect(says(&play, "Don't promise."));
    try play.do(.{ .order = .speak, .words = .of("xx") });
    try testing.expectEqualStrings("en", play.scene.language.slice());

    try testing.expect(!play.scene.has_seed);
    try play.do(.{ .order = .seed, .number = @bitCast(@as(i32, -7)) });
    try testing.expectEqual(-7, play.scene.seed);
    try play.type_line("seed 12");
    try play.do(.{ .order = .restart });
    try testing.expectEqual(12, play.scene.seed);
    try testing.expect(play.scene.has_seed);
}
