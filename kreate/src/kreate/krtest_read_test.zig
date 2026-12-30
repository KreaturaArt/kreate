//! The story-test reader (krtest_read.zig, spec §11.2): every sample's tests read; each
//! command reads to what it says; a line that doesn't read says where and why.

const std = @import("std");
const testing = std.testing;
const krtest_read = @import("krtest_read.zig");

const Script = krtest_read.Script;

const sample_tests = [_][]const u8{
    "cardgame-workflow/tests/cardgame-workflow.krtest",
    "cardgame-workflow/tests/lantern_moth.krtest",
    "cardgame-workflow/tests/cards.krtest",
    "cardgame-workflow/tests/german.krtest",
    "road/tests/road.krtest",
    "stair/tests/stair.krtest",
    "stair/tests/german.krtest",
    "cabin/tests/cabin.krtest",
    "story/tests/lantern_fair.krtest",
};

test "every sample's story test reads" {
    const script = try testing.allocator.create(Script);
    defer testing.allocator.destroy(script);
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    for (sample_tests) |path| {
        const source = try samples.readFileAlloc(io, path, testing.allocator, .unlimited);
        defer testing.allocator.free(source);
        krtest_read.read(script, source);
        if (script.failures().len > 0) {
            const failure = script.failures()[0];
            std.debug.print("{s}:{d}:{d}: {s}\n", .{
                path,
                failure.line,
                failure.column,
                failure.message,
            });
        }
        try testing.expectEqual(0, script.failures().len);
        try testing.expect(script.list().len > 5);
    }
}

test "each command reads to what it says" {
    const script = try testing.allocator.create(Script);
    defer testing.allocator.destroy(script);
    krtest_read.read(script,
        \\// a comment, and a blank line
        \\
        \\seed -7
        \\level
        \\level map
        \\start map.ferry(cost = 3, who = .ned)
        \\send happen(.card_sacrificed, spent = .owl)
        \\send use(fair.board, .lantern)
        \\set affords(.pay_ferryman) = false
        \\set keepsake_name = "Old \"Tom\""
        \\pick 2
        \\pick "Pay the ferryman (10 gold)"
        \\expect options: "Pay", ~"Swim",
        \\    "Leave"
        \\expect hollis: (dry)
        \\expect hollis: | Mm.
        \\expect | He rows without a word.
        \\expect var map.fires_rested == 0
        \\expect wait apply(.pay_ferryman)
        \\expect call hollis_places()
        \\data relics "tests/daily_relics.ziggy"
        \\expect ended
        \\expect render cards.owl.rules(damage = 6, summons = .fox) | Deal 6 (now).\nRest.
        \\expect render cards.owl.rules |
        \\expect render: (dry)
    );
    try testing.expectEqual(0, script.failures().len);
    const commands = script.list();
    try testing.expectEqual(22, commands.len);
    try testing.expectEqual(-7, commands[0].action.seed);
    try testing.expectEqual(null, commands[1].action.level);
    const start = commands[3].action.start;
    try testing.expectEqualStrings("map.ferry", start.path);
    try testing.expectEqual(2, start.settings.len);
    try testing.expectEqualStrings("ned", start.settings[1].value.item);
    const happen = commands[4].action.send;
    try testing.expectEqual(.happen, happen.event);
    try testing.expectEqualStrings("card_sacrificed", happen.item.?);
    try testing.expectEqualStrings("spent", happen.settings[0].name);
    const use = commands[5].action.send;
    try testing.expectEqualStrings("fair.board", use.actor.?);
    try testing.expectEqualStrings("lantern", use.item.?);
    const set = commands[6].action.set;
    try testing.expectEqualStrings("pay_ferryman", set.arguments.?[0].item);
    try testing.expectEqual(false, set.value.truth);
    try testing.expectEqualStrings("Old \"Tom\"", commands[7].action.set.value.text);
    try testing.expectEqual(2, commands[8].action.pick_number);
    const options = commands[10].action.expect_options;
    try testing.expectEqual(3, options.len);
    try testing.expect(options[1].greyed and !options[2].greyed);
    try testing.expectEqualStrings("Leave", options[2].text);
    try testing.expectEqual(15, commands[11].line);
    try testing.expectEqualStrings("dry", commands[11].action.expect_line.tone.?);
    try testing.expectEqual(null, commands[11].action.expect_line.text);
    try testing.expectEqualStrings("Mm.", commands[12].action.expect_line.text.?);
    try testing.expectEqual(null, commands[13].action.expect_line.speaker);
    try testing.expectEqualStrings("map.fires_rested", commands[14].action.expect_var.name);
    try testing.expect(commands[15].action.expect_call.wait);
    try testing.expectEqual(0, commands[16].action.expect_call.arguments.len);
    const render = commands[19].action.expect_render;
    try testing.expectEqualStrings("cards.owl.rules", render.path);
    try testing.expectEqualStrings("summons", render.slots[1].name);
    try testing.expectEqualStrings("Deal 6 (now).\\nRest.", render.text);
    try testing.expectEqual(0, commands[20].action.expect_render.slots.len);
    try testing.expectEqualStrings("", commands[20].action.expect_render.text);
    try testing.expectEqualStrings("render", commands[21].action.expect_line.speaker.?);
}

test "a line that doesn't read says where and why" {
    const script = try testing.allocator.create(Script);
    defer testing.allocator.destroy(script);
    krtest_read.read(script,
        \\jump 3
        \\seed many
        \\send shout(fair.tam)
        \\send happen(lantern)
        \\pick 0
        \\expect options: "A" "B"
        \\expect var coins = 3
        \\expect hollis:
        \\set gold
        \\start map.ferry extra
        \\set name = "open
        \\expect render cards.owl.rules(damage)
        \\expect render cards.owl.rules(damage = 1)
    );
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    for (script.failures()) |failure| {
        try writer.print("{d}:{d}: {s}\n", .{ failure.line, failure.column, failure.message });
    }
    try testing.expectEqualStrings(
        \\1:1: no such command: the commands are in spec §11.2
        \\2:6: a whole number, 32-bit signed
        \\3:11: an event is talk, near, enter, use or happen
        \\4:13: an item is '.name'
        \\5:6: a pick is "TITLE" or the option's number, from 1
        \\6:21: options stand apart by commas
        \\7:20: 'expect var PATH == VALUE'
        \\8:15: a line expected has a tone or a text: '| TEXT'
        \\9:9: 'set PATH = VALUE', or 'set F(ARGS) = VALUE'
        \\10:17: the command ends here
        \\11:17: a text ends with '"'
        \\12:37: a setting is 'name = value'
        \\13:42: 'expect render PATH(SLOTS) | TEXT'
        \\
    , writer.buffered());
}
