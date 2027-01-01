//! The expressions that a writer watches (watches.zig), through a session, and while the story
//! changes.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Stall = @import("player_test.zig").Stall;

const fair =
    \\var coins = 2
    \\area stall
    \\    var spent = 1
    \\    cue greeting
    \\        | Welcome.
    \\        do ? Buy
    \\            coins - 1
    \\            spent + 1
    \\            | You eat.
    \\        do ? Walk on
    \\            go gate
    \\    end cue
    \\end area
    \\area gate
    \\    var toll = coins * 3
    \\    cue guard
    \\        | Halt.
    \\        do ? Pay
    \\            | Go on.
    \\    end cue
    \\end area
    \\
;

/// A line for each: `*text = value`, or `text: why there is none`.
fn shown(play: *Stall) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    const out = &text.writer;
    for (play.scene.watches.slice()) |*one| {
        if (one.is_changed) try out.writeAll("*");
        const middle = if (one.is_failure) ": " else " = ";
        try out.print("{s}{s}{s}\n", .{ one.text.slice(), middle, one.value.slice() });
    }
    return text.written();
}

fn watch(play: *Stall, words: []const u8, are_below: bool) !void {
    try play.do(.{ .order = .watch, .words = .of(words), .number = @intFromBool(are_below) });
}

test "the values through a session, seen from where the run is" {
    var play: Stall = undefined;
    try play.init(fair);
    defer play.deinit();
    const words = "coins * 2\n\nspent\ntoll\ncoins / (coins - 1)\nstall.spent > 1\ncoins *\n";
    try watch(&play, words, false);
    const rest = "coins *: expected an expression\n";
    try testing.expectEqualStrings("coins * 2 = 4\nspent = 1\n" ++
        "toll: 'toll' is not declared\ncoins / (coins - 1) = 2\n" ++
        "stall.spent > 1 = false\n" ++ rest, try shown(&play));
    try play.pick(1);
    const bought = "*coins * 2 = 2\n*spent = 2\ntoll: 'toll' is not declared\n" ++
        "*coins / (coins - 1): it divides by zero\n*stall.spent > 1 = true\n" ++ rest;
    try testing.expectEqualStrings(bought, try shown(&play));
    // What does nothing leaves the marks.
    try play.type_line("print coins");
    try testing.expectEqualStrings(bought, try shown(&play));
    try testing.expect(!play.scene.has_watches_below);
    try play.pick(1);
    try testing.expectEqualStrings("coins * 2 = 2\n*spent: 'spent' is not declared\n" ++
        "*toll = 3\ncoins / (coins - 1): it divides by zero\nstall.spent > 1 = true\n" ++
        rest, try shown(&play));
}

test "one that breaks as the story changes has its value again once mended" {
    var play: Stall = undefined;
    try play.init(fair);
    defer play.deinit();
    try watch(&play, "coins + 1", false);
    try testing.expectEqualStrings("coins + 1 = 3\n", try shown(&play));
    const arena = play.bench.arena.allocator();
    const renamed = try std.mem.replaceOwned(u8, arena, fair, "coins", "money");
    for ([_][]const u8{ renamed, fair, "var a =\n", renamed, fair }, [_][]const u8{
        "coins + 1: 'coins' is not declared\n", "coins + 1 = 3\n", "coins + 1 = 3\n",
        "coins + 1: 'coins' is not declared\n", "coins + 1 = 3\n",
    }) |text, expected| {
        try play.change(text);
        try play.look();
        try testing.expectEqualStrings(expected, try shown(&play));
    }
}

test "the values below each turn, of a session that is played again" {
    var play: Stall = undefined;
    try play.init(fair);
    defer play.deinit();
    try play.look();
    try play.pick(1);
    try watch(&play, "coins\nspent\nmissing", true);
    const begun = "menu\nturn 2:6 start stall\nline 5:9 Welcome.\n";
    const first = "watch coins: 2\nwatch spent: 1\n";
    const bought = "pick 6:9 Buy\nline 9:13 You eat.\n";
    const left = "option 10:9 Walk on\n";
    try play.expect(begun ++ first ++ bought ++ "watch coins: 1\nwatch spent: 2\n" ++ left);
    try testing.expect(play.scene.has_watches_below);
    // A setting is no turn, and a change lights up what is another value.
    try play.type_line("set coins = 7");
    const arena = play.bench.arena.allocator();
    try play.change(try std.mem.replaceOwned(u8, arena, fair, "spent = 1", "spent = 3"));
    try play.expect(begun ++ "watch coins: 2\n*watch spent: 3\n" ++ bought ++
        "watch coins: 1\n*watch spent: 4\nsetting set coins = 7\n" ++ left);
    try watch(&play, "coins", false);
    try play.expect(begun ++ bought ++ "setting set coins = 7\n" ++ left);
}

test "another story has none of them, and too many are cut" {
    var play: Stall = undefined;
    try play.init(fair);
    defer play.deinit();
    const many: [boundary.watches_max + 1][2]u8 = @splat("1\n".*);
    try watch(&play, @ptrCast(&many), true);
    try testing.expectEqual(boundary.watches_max, play.scene.watches.len);
    try play.do(.{ .order = .close });
    try testing.expectEqual(0, play.scene.watches.len);
    try play.do(.{ .order = .open, .words = .of(play.path) });
    try play.bench.rest();
    try play.look();
    try testing.expectEqual(0, play.scene.watches.len);
    // Before there is a story they are kept.
    try play.do(.{ .order = .close });
    try watch(&play, "coins", true);
    try testing.expectEqualStrings("coins = \n", try shown(&play));
}

test "a watched path into a data file shows what the story reads" {
    var play: Stall = undefined;
    try play.init("var gold = 1\n");
    defer play.deinit();
    const path = try play.bench.path_of("../samples/stair/story.krt");
    play.bench.service.desk.put(path, try play.bench.text_of("../samples/stair/story.krt"));
    try play.do(.{ .order = .open, .words = .of(path) });
    try play.bench.rest();
    try watch(&play, "relics.salt_charm.name", false);
    for ([_][]const u8{ "Salt Charm", "Charm of Brine" }, [_][]const u8{
        "data relics \"tests/daily_relics.ziggy\"", "data relics",
    }) |name, next| {
        const watches = play.scene.watches.slice();
        try testing.expectEqualStrings(name, std.mem.trim(u8, watches[0].value.slice(), "\""));
        try play.type_line(next);
    }
}
