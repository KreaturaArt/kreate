//! A story test checked against the linked story (krtest_check.zig, spec §11.2, §8.7.7):
//! a test that names what the story has checks clean; each kind of problem says what.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const krtest_read = kreate.krtest_read;
const krtest_check = kreate.krtest_check;

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const cli = @import("root.zig");
const cli_story = @import("story.zig");

const game_schema =
    \\$ = Game
    \\
    \\struct Game {
    \\    /// kreate: enum
    \\    union Moment {
    \\        begins,
    \\        sacrificed: Sacrificed,
    \\    }
    \\
    \\    struct Sacrificed {
    \\        /// kreate: item Kind
    \\        spent: any,
    \\        count: int,
    \\    }
    \\
    \\    /// kreate: enum
    \\    union Kind { moth, owl }
    \\}
    \\
;

const story_source =
    \\enum Weather: .rain, .sun
    \\extern function luck = 1
    \\extern routine ring
    \\var gold = 0
    \\actor gate "Gate"
    \\on happen(.Moment): table.board
    \\
    \\character hollis
    \\    | Hollis
    \\end character
;

const table_source =
    \\area board
    \\    var spent = .moth
    \\    var count = 0
    \\cue c
    \\    | A board.
    \\    do ? Play
    \\        ring()
    \\end cue
    \\end area
    \\
;

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: template CardText
    \\    rules: bytes,
    \\    struct CardText {
    \\        damage: int,
    \\        share: ?float,
    \\        burns: bool,
    \\        by: bytes,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

const cards_document = "{ \"fox\": .{ .name = \"Fox\", .rules = \"Deal {damage}.\" } }\n";

/// The problems of `source`, a test of the story above, a line each.
fn problems_of(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const files = [_]kreate.File{
        .{ .path = "story.krt", .bytes = story_source },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "table/deck.ziggy", .bytes = cards_document },
        .{ .path = "table/deck.ziggy-schema", .bytes = cards_schema },
        .{ .path = "table/table.krt", .bytes = table_source },
        .{ .path = "table/prices.ziggy", .bytes = "{ \"a\": 1 }\n" },
        .{ .path = "table/prices.ziggy-schema", .bytes = "$ = {:}int\n" },
    };
    var needed: u64 = 0;
    var memory = try arena.alignedAlloc(u8, alignment, 64);
    _ = kreate.link(&files, memory, &needed) catch {};
    memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    _ = kreate.link(&files, memory, &needed) catch {};
    memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    const linking = try kreate.link(&files, memory, &needed);
    if (linking.linked == null) {
        var buffer: [4096]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try linking.write_diagnostics(&writer);
        std.debug.print("{s}", .{writer.buffered()});
        return error.TestUnexpectedResult;
    }
    return problems_of_test(arena, &linking, source);
}

fn problems_of_test(
    arena: std.mem.Allocator,
    linking: *const kreate.Linking,
    source: []const u8,
) ![]const u8 {
    const linked = linking.linked.?;
    const story_bytes = kreate.Story.memory_bytes(linked);
    const story_memory = try arena.alignedAlloc(u8, alignment, @intCast(story_bytes));
    const story = try arena.create(kreate.Story);
    story.* = try .init(linked, story_memory, .unbound);
    const fields = try krtest_check.fields_of(arena, linking);
    const script = try arena.create(krtest_read.Script);
    krtest_read.read(script, source);
    try testing.expectEqual(0, script.failures().len);
    const text = try arena.alloc(u8, 4096);
    var writer: std.Io.Writer = .fixed(text);
    var checking: krtest_check.Checking = .{
        .story = story,
        .fields = fields,
        .path = "tests/t.krtest",
        .writer = &writer,
    };
    _ = krtest_check.check(&checking, script);
    return writer.buffered();
}

test "a story test that names what the story has checks clean" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings("", try problems_of(arena_state.allocator(),
        \\seed 3
        \\level table
        \\send happen(.begins)
        \\send happen(.sacrificed, spent = .owl, count = 2)
        \\send enter(gate)
        \\start table.board(count = 4)
        \\set gold = 9
        \\set luck = 3
        \\set luck(.rain) = 2
        \\seen table.board.c
        \\data table.prices "tests/prices.ziggy"
        \\expect var gold == 9
        \\expect var table.board == 1
        \\expect call ring()
        \\expect hollis: | Hm.
        \\expect render table.deck.fox.rules | Deal 1.
        \\expect render table.deck.fox.rules(damage = 1, share = 2, burns = true) | Deal 1.
        \\expect render table.deck.fox.rules(by = "a", summons = .fox, share = 0.5) | Deal 1.
    ));
}

test "§11.2.4: a render names a text template, and its slots by their types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings(
        \\tests/t.krtest:1: 'table.deck.fox.name' names no text template
        \\tests/t.krtest:2: 'table.deck.owl.rules' names no text template
        \\tests/t.krtest:3: the template 'table.deck.fox.rules' has no slot 'harm'
        \\tests/t.krtest:4: 'damage' takes a whole number, not a decimal number
        \\tests/t.krtest:4: 'burns' takes a truth value, not a whole number
        \\tests/t.krtest:4: 'by' takes a text, not an item
        \\tests/t.krtest:5: the slot 'damage' is given twice
        \\tests/t.krtest:6: 'summons' takes an item of CardKind, not '.owl'
        \\tests/t.krtest:7: 'summons' takes an item of CardKind, not a text
        \\tests/t.krtest:8: 'summons' takes an item of CardKind, not items
        \\
    , try problems_of(arena_state.allocator(),
        \\expect render table.deck.fox.name | Fox
        \\expect render table.deck.owl.rules | Hoot.
        \\expect render table.deck.fox.rules(harm = 1) | Deal 1.
        \\expect render table.deck.fox.rules(damage = 1.5, burns = 1, by = .fox) | Deal 1.
        \\expect render table.deck.fox.rules(damage = 1, damage = 2) | Deal 1.
        \\expect render table.deck.fox.rules(summons = .owl) | Deal 1.
        \\expect render table.deck.fox.rules(summons = "fox") | Deal 1.
        \\expect render table.deck.fox.rules(summons = .fox + .owl) | Deal 1.
    ));
}

test "each kind of problem in a story test says what" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings(
        \\tests/t.krtest:1: 'nowhere' names no folder: 'level' takes a level
        \\tests/t.krtest:2: '.ends' is no item of the story
        \\tests/t.krtest:3: 'spent' takes items of Kind, not '.rain'
        \\tests/t.krtest:3: 'count' takes a whole number, not a text
        \\tests/t.krtest:3: '.sacrificed' carries no setting 'luck'
        \\tests/t.krtest:4: 'gold' names no actor: a character or a prop
        \\tests/t.krtest:5: 'near' takes a character, not the prop 'gate'
        \\tests/t.krtest:6: 'table.nothing' names no area
        \\tests/t.krtest:7: 'count' holds a whole number, not a truth value
        \\tests/t.krtest:7: the area 'table.board' has no variable 'nothing'
        \\tests/t.krtest:8: 'gold' holds a whole number, not a text
        \\tests/t.krtest:9: 'rain' names no extern function
        \\tests/t.krtest:10: 'silver' names no variable or extern function
        \\tests/t.krtest:11: 'table.board.d' names no area, cue or option
        \\tests/t.krtest:12: 'table.cards' names no data file
        \\tests/t.krtest:13: 'gold' holds a whole number, not an item
        \\tests/t.krtest:14: 'nothing' names no variable or history
        \\tests/t.krtest:15: 'luck' names no extern routine
        \\tests/t.krtest:16: 'gate' names no character
        \\tests/t.krtest:17: 'x.ziggy' is no file of the story's 'tests/'
        \\tests/t.krtest:18: 'tests/../x.ziggy' is no file of the story's 'tests/'
        \\tests/t.krtest:19: 'luck' gives a whole number, not a decimal number
        \\
    , try problems_of(arena_state.allocator(),
        \\level nowhere
        \\send happen(.ends)
        \\send happen(.sacrificed, spent = .rain, count = "two", luck = 1)
        \\send talk(gold)
        \\send near(gate)
        \\start table.nothing
        \\start table.board(count = true, nothing = 1)
        \\set gold = "rich"
        \\set rain(.sun) = 1
        \\set silver = 1
        \\seen table.board.d
        \\data table.cards "x"
        \\expect var gold == .owl
        \\expect var nothing == 1
        \\expect call luck()
        \\expect gate: | Creak.
        \\data table.prices "x.ziggy"
        \\data table.prices "tests/../x.ziggy"
        \\set luck = 1.5
    ));
}

test "every sample's story tests check clean against their story" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var err_buffer: [4096]u8 = undefined;
    var err: std.Io.Writer = .fixed(&err_buffer);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = samples,
        .out = &err,
        .err = &err,
    };
    const tests = [_]struct { []const u8, []const u8 }{
        .{ "cardgame-workflow", "cardgame-workflow/tests/cardgame-workflow.krtest" },
        .{ "cardgame-workflow", "cardgame-workflow/tests/lantern_moth.krtest" },
        .{ "cardgame-workflow", "cardgame-workflow/tests/cards.krtest" },
        .{ "cardgame-workflow", "cardgame-workflow/tests/german.krtest" },
        .{ "road", "road/tests/road.krtest" },
        .{ "stair", "stair/tests/stair.krtest" },
        .{ "stair", "stair/tests/german.krtest" },
        .{ "cabin", "cabin/tests/cabin.krtest" },
        .{ "cabin", "cabin/tests/german.krtest" },
        .{ "story", "story/tests/lantern_fair.krtest" },
    };
    for (tests) |entry| {
        const story_path, const test_path = entry;
        const linking = cli_story.read_and_link(&context, story_path) orelse
            return error.TestUnexpectedResult;
        const source = try samples.readFileAlloc(io, test_path, arena, .unlimited);
        try testing.expectEqualStrings("", try problems_of_test(arena, &linking, source));
    }
}
