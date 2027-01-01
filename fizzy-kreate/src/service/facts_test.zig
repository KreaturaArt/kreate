//! What the player knows of the story that plays (facts.zig, asks.zig): values, counts, and what
//! a turn changed.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Stall = @import("player_test.zig").Stall;

const shop =
    \\enum Fruit: .plum, .fig
    \\extern function hours = 8
    \\extern function price(fruit: .Fruit) = 2
    \\function double = hours * 2
    \\var gold = 2
    \\var name = "Äda"
    \\var bag = .plum
    \\area stall
    \\    var spent = gold + 1
    \\    cue greeting
    \\        | Welcome.
    \\        do buy ? Buy
    \\            gold - 1
    \\            bag + .fig
    \\            | You eat.
    \\        do ? Leave
    \\            | You go.
    \\    end cue
    \\    cue rich
    \\        needs gold > 99
    \\        | So much gold.
    \\    end cue
    \\end area
    \\
;

/// A line for each fact: `*path = value (type, keeping)`, or `*path 2` for one that plays. The
/// `*` marks what the last turn changed.
fn shown(play: *Stall) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    const out = &text.writer;
    for (play.scene.facts.slice()) |*fact| {
        if (fact.is_changed) try out.writeAll("*");
        try out.writeAll(fact.path.slice());
        if (fact.kind.has_value()) try out.print(" = {s} ({s}, {t})\n", .{
            fact.value.slice(), fact.type.slice(), fact.keeping,
        }) else try out.print(" {d}\n", .{fact.count});
    }
    return text.written();
}

test "what the story holds, and what a turn changes" {
    var play: Stall = undefined;
    try play.init(shop);
    defer play.deinit();
    try play.look();
    try testing.expectEqualStrings(
        \\hours = 8 (a whole number, story)
        \\gold = 2 (a whole number, story)
        \\name = "Äda" (a text, story)
        \\bag = .plum (an item of 'Fruit', story)
        \\stall 1
        \\stall.spent = 3 (a whole number, visit)
        \\stall.greeting 1
        \\stall.buy 0
        \\stall.rich 0
        \\
    , try shown(&play));
    try play.pick(1);
    const after =
        \\hours = 8 (a whole number, story)
        \\*gold = 1 (a whole number, story)
        \\name = "Äda" (a text, story)
        \\*bag = .plum + .fig (an item of 'Fruit', story)
        \\stall 1
        \\stall.spent = 3 (a whole number, visit)
        \\*stall.greeting 2
        \\*stall.buy 1
        \\stall.rich 0
        \\
    ;
    try testing.expectEqualStrings(after, try shown(&play));
    // What does nothing leaves the marks.
    try play.type_line("print gold");
    try testing.expectEqualStrings(after, try shown(&play));
    try play.type_line("set nothing = 1");
    try testing.expectEqualStrings(after, try shown(&play));

    try play.type_line("set hours = 9");
    try play.type_line("seen stall.rich");
    try testing.expectEqualStrings(
        \\hours = 9 (a whole number, story)
        \\gold = 1 (a whole number, story)
        \\name = "Äda" (a text, story)
        \\bag = .plum + .fig (an item of 'Fruit', story)
        \\stall 1
        \\stall.spent = 3 (a whole number, visit)
        \\stall.greeting 2
        \\stall.buy 1
        \\*stall.rich 1
        \\
    , try shown(&play));
}

test "a declaration's place, and the level that has it" {
    var play: Stall = undefined;
    try play.init("var gold = 1\n");
    defer play.deinit();
    const path = try play.bench.path_of("../samples/story/fair/fair.krt");
    play.bench.service.desk.put(path, try play.bench.text_of("../samples/story/fair/fair.krt"));
    try play.do(.{ .order = .open, .words = .of(path) });
    try play.bench.rest();
    try play.look();
    var count: u32 = 0;
    for (play.scene.facts.slice()) |*fact| {
        const is_of_level = std.mem.startsWith(u8, fact.path.slice(), "fair.");
        try testing.expectEqual(is_of_level, std.mem.eql(u8, fact.level.slice(), "fair"));
        if (!is_of_level) continue;
        count += 1;
        try testing.expectEqualStrings(path, fact.file.slice());
        try testing.expect(fact.line > 0);
        if (fact.kind == .variable) try testing.expect(fact.keeping != .story);
    }
    try testing.expect(count > 10);
}

test "a story that changes has its functions' values again" {
    var play: Stall = undefined;
    try play.init("extern function hours = 8\n");
    defer play.deinit();
    for ([_][]const u8{
        "extern function hours = 9\n", "var gold = 1\nextern function hours = 9\n", "var a =\n",
        "extern function hours = 9\n",
    }, [_][]const u8{ "9", "9", "9", "9" }) |text, value| {
        try play.change(text);
        try play.look();
        const facts = play.scene.facts.slice();
        try testing.expectEqualStrings(value, facts[facts.len - 1].value.slice());
    }
}
