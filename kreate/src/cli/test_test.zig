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

pub const Ran = struct { status: cli.Status, out: []const u8, err: []const u8 };

pub fn run_test(arena: std.mem.Allocator, cwd: std.Io.Dir, arguments: []const []const u8) !Ran {
    const out_bytes = try arena.alloc(u8, 16 * 1024);
    const err_bytes = try arena.alloc(u8, 16 * 1024);
    var out: std.Io.Writer = .fixed(out_bytes);
    var err: std.Io.Writer = .fixed(err_bytes);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = cwd,
        .out = &out,
        .err = &err,
    };
    const status = cli.run(&context, arguments);
    return .{ .status = status, .out = out.buffered(), .err = err.buffered() };
}

/// Events of a character and of a prop, a bark, and an area that waits for a pick.
const town =
    \\enum Goods: .bun
    \\character hollis
    \\    | Hollis
    \\    actor "Hollis"
    \\    on talk: greets
    \\    on near: calls
    \\    on use(.bun): takes
    \\end character
    \\actor gate "Gate"
    \\on enter(gate): walk_in
    \\area greets
    \\    cue c again
    \\        hollis: | Welcome.
    \\    end cue
    \\end area
    \\area calls bark
    \\    cue c again
    \\        hollis: | Fresh bread!
    \\    end cue
    \\end area
    \\area takes
    \\    cue c again
    \\        | Hollis takes the bun.
    \\    end cue
    \\end area
    \\area walk_in
    \\    var who = 0
    \\    cue c again
    \\        | Through the gate, {who}.
    \\    end cue
    \\end area
    \\area wait
    \\    cue c again
    \\        do again ? Go
    \\            finish
    \\    end cue
    \\end area
    \\
;

/// As many events as the queue holds.
const queued_events = events: {
    var text: []const u8 = "";
    for (0..@import("core").limits.queued_events_max) |_| text = text ++ "send talk(hollis)\n";
    break :events text;
};

/// A folder with the shop story and its tests `tests`, each a name and a source.
fn shop(tests: []const [2][]const u8) !testing.TmpDir {
    return folder_of("shop", story_source, tests);
}

/// A folder `name` with the story `source` and its tests.
pub fn folder_of(
    comptime name: []const u8,
    source: []const u8,
    tests: []const [2][]const u8,
) !testing.TmpDir {
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    errdefer temporary.cleanup();
    try temporary.dir.createDirPath(io, name ++ "/tests");
    try temporary.dir.writeFile(io, .{ .sub_path = name ++ "/story.krt", .data = source });
    for (tests) |entry| {
        var path_buffer: [256]u8 = undefined;
        const path = try std.fmt.bufPrint(&path_buffer, name ++ "/tests/{s}", .{entry[0]});
        try temporary.dir.writeFile(io, .{ .sub_path = path, .data = entry[1] });
    }
    return temporary;
}

test "kreate test: the samples' tests pass" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    for ([_][]const []const u8{
        &.{ "test", "story" },
        &.{ "test", "road" },
    }) |arguments| {
        const ran = try run_test(arena, samples, arguments);
        try testing.expectEqualStrings("", ran.err);
        try testing.expectEqualStrings("kreate: 2 tests passed\n", ran.out);
        try testing.expectEqual(cli.Status.ok, ran.status);
    }
    // One of each is in German, one of the card game's shows its cards' rules texts.
    const translated = [_][2][]const u8{
        .{ "cardgame-workflow", "5" },
        .{ "cabin", "3" },
        .{ "stair", "3" },
    };
    for (translated) |sample| {
        const ran = try run_test(arena, samples, &.{ "test", sample[0] });
        const passed = try std.fmt.allocPrint(arena, "kreate: {s} tests passed\n", .{sample[1]});
        try testing.expectEqualStrings("", ran.err);
        try testing.expectEqualStrings(passed, ran.out);
        try testing.expectEqual(cli.Status.ok, ran.status);
    }
}

test "kreate test: the one-file samples' tests pass, given by name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    // The name every test of the story begins with, and the folder both are in.
    const stories = [_][2][]const u8{
        .{ "00_showcase", "." },
        .{ "01_last_ferry", "." },
        .{ "02_market_days", "02_market_days" },
        .{ "03_lighthouse_night", "03_lighthouse_night" },
    };
    for (stories) |story| {
        const name, const folder = story;
        const tests_path = try std.fs.path.join(arena, &.{ folder, "tests" });
        var arguments: std.ArrayList([]const u8) = .empty;
        try arguments.append(arena, "test");
        const script = try std.fmt.allocPrint(arena, "{s}/{s}.krt", .{ folder, name });
        try arguments.append(arena, script);
        var tests = try samples.openDir(io, tests_path, .{ .iterate = true });
        defer tests.close(io);
        var iterator = tests.iterate();
        while (try iterator.next(io)) |file| {
            if (!std.mem.startsWith(u8, file.name, name)) continue;
            const path = try std.fs.path.join(arena, &.{ tests_path, file.name });
            try arguments.append(arena, path);
        }
        // The story's header claims more than one test covers.
        const count = arguments.items.len - 2;
        try testing.expect(count >= 2);
        const ran = try run_test(arena, samples, arguments.items);
        try testing.expectEqualStrings("", ran.err);
        const passed = try std.fmt.allocPrint(arena, "kreate: {d} tests passed\n", .{count});
        try testing.expectEqualStrings(passed, ran.out);
        try testing.expectEqual(cli.Status.ok, ran.status);
    }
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

test "kreate test: events of an actor run, and a refused one fails at its line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const passes =
        \\send talk(hollis)
        \\expect hollis: | Welcome.
        \\expect ended
        \\send enter(gate, who = 3)
        \\expect | Through the gate, 3.
        \\start wait
        \\send near(hollis)
        \\expect hollis: | Fresh bread!
        \\send use(hollis, .bun)
        \\send use(gate, .bun)
        \\pick "Go"
        \\expect | Hollis takes the bun.
        \\
    ;
    const refused = "start wait\n" ++ queued_events ++
        \\send talk(hollis)
        \\send enter(gate, whom = 3)
        \\send use(hollis, .bun, who = 3)
        \\
    ;
    const unchecked =
        \\send near(gate)
        \\send enter(hollis)
        \\send talk(market)
        \\send use(hollis, .cake)
        \\
    ;
    var temporary = try folder_of("town", town, &.{
        .{ "pass.krtest", passes },
        .{ "refused.krtest", refused },
        .{ "unchecked.krtest", unchecked },
    });
    defer temporary.cleanup();
    const ran = try run_test(arena, temporary.dir, &.{ "test", "town" });
    try testing.expectEqualStrings(
        \\town/tests/refused.krtest:18: 'talk' is refused as busy: 16 events wait already
        \\town/tests/refused.krtest:19: an area that answers doesn't take a setting
        \\town/tests/refused.krtest:20: an area that answers doesn't take a setting
        \\town/tests/unchecked.krtest:1: 'near' takes a character, not the prop 'gate'
        \\town/tests/unchecked.krtest:2: 'enter' takes a prop, not the character 'hollis'
        \\town/tests/unchecked.krtest:3: 'market' names no actor: a character or a prop
        \\town/tests/unchecked.krtest:4: '.cake' is no item of the story
        \\kreate: 2 of 3 tests failed
        \\
    , ran.out);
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

test "kreate test: a document that is refused fails the test at its line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const io = testing.io;
    var temporary = try folder_of("stall",
        \\area market
        \\    cue stall again
        \\        | A bun is {prices.bun}.
        \\    end cue
        \\end area
        \\
    , &.{
        .{
            "a.krtest",
            \\start market
            \\expect | A bun is 2.
            \\data prices "tests/dear.ziggy"
            \\start market
            \\expect | A bun is 9.
            \\data prices "tests/broken.ziggy"
            \\data prices "tests/missing.ziggy"
            \\start market
            \\expect | A bun is 9.
            \\
        },
        .{ "dear.ziggy", ".bun = 9\n" },
        .{ "broken.ziggy", ".bun =\n    \"two\"\n" },
    });
    defer temporary.cleanup();
    try temporary.dir.writeFile(io, .{ .sub_path = "stall/prices.ziggy", .data = ".bun = 2\n" });
    try temporary.dir.writeFile(io, .{
        .sub_path = "stall/prices.ziggy-schema",
        .data = "$ = Prices\nstruct Prices { bun: int }\n",
    });
    const ran = try run_test(arena_state.allocator(), temporary.dir, &.{ "test", "stall" });
    try testing.expectEqualStrings(
        \\stall/tests/a.krtest:6: tests/broken.ziggy:2:5: expected an int, found a string
        \\stall/tests/a.krtest:7: can't read 'tests/missing.ziggy': FileNotFound
        \\kreate: 1 of 1 tests failed
        \\
    , ran.out);
    try testing.expectEqual(cli.Status.failed, ran.status);
}

test "kreate test: sets, a line that ends with a comma, and glued lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\enum Goods: .bun, .pie, .jam
        \\enum Tools: .knife
        \\var bag = []
        \\extern routine pack(what)
        \\extern function found() = .pie
        \\area market
        \\    cue stall again
        \\        | First, one,
        \\        | and then \
        \\        | another.
        \\        pack(bag)
        \\        pack(bag + found())
        \\    end cue
        \\end area
        \\
    ;
    var temporary = try folder_of("stall", source, &.{
        .{
            "pass.krtest",
            \\start market
            \\expect | First, one,
            \\expect | and then
            \\expect | another.
            \\expect call pack([])
            \\expect call pack(.pie)
            \\expect var bag == []
            \\set bag = .knife + .bun
            \\set found = .jam + .pie
            \\start market
            \\expect call pack(.bun + .knife)
            \\expect call pack(.bun + .pie + .jam + .knife)
            \\expect var bag == .bun + .knife
            \\
        },
        .{
            "refused.krtest",
            \\start market
            \\expect call pack(.pie)
            \\expect call pack([])
            \\set bag = .bun + .pie
            \\expect var bag == .bun
            \\
        },
        .{ "unchecked.krtest", "set bag = .bun + .cake\nset bag = [.bun]\n" },
    });
    defer temporary.cleanup();
    const ran = try run_test(arena_state.allocator(), temporary.dir, &.{ "test", "stall" });
    try testing.expectEqualStrings(
        \\stall/tests/refused.krtest:2: expected call pack(.pie); came pack([])
        \\stall/tests/refused.krtest:3: expected call pack([]); came pack(.pie)
        \\stall/tests/refused.krtest:5: expected bag == .bun; came .bun + .pie
        \\stall/tests/unchecked.krtest:2:12: '[]' is the empty set; items are added: '.hare + .moth'
        \\kreate: 2 of 3 tests failed
        \\
    , ran.out);
}

test "kreate test: a one-file story's test replaces data from the tests/ beside it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const io = testing.io;
    const files = [_][2][]const u8{
        .{
            "fair/fair.krt",
            "area a\n    cue c again\n        | {prices.bun}\n    end cue\nend area\n",
        },
        .{ "fair/prices.ziggy", ".bun = 2\n" },
        .{ "fair/prices.ziggy-schema", "$ = Prices\nstruct Prices { bun: int }\n" },
        .{ "fair/tests/dear.ziggy", ".bun = 9\n" },
        .{ "fair/tests/a.krtest", "data prices \"tests/dear.ziggy\"\nstart a\nexpect | 9\n" },
    };
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    try temporary.dir.createDirPath(io, "fair/tests");
    for (files) |file| try temporary.dir.writeFile(io, .{ .sub_path = file[0], .data = file[1] });
    const arguments = [_][]const u8{ "test", "fair/fair.krt", "fair/tests/a.krtest" };
    const ran = try run_test(arena_state.allocator(), temporary.dir, &arguments);
    try testing.expectEqualStrings("kreate: 1 test passed\n", ran.out);
}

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
    \\        weight: float,
    \\        by: bytes,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

const cards_document =
    \\{
    \\    "owl": .{ .name = "Owl", .rules = "{@em: Deal} {damage}.\n{weight}, {by}." },
    \\    "fox": .{ .name = "Fox", .rules = "Summon a {summons.name}." },
    \\}
    \\
;

test "kreate test: a render's text is compared as it reads, and an error of it fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const passes =
        \\expect render cards.fox.rules(summons = .owl) | Summon a Owl.
        \\start market
        \\expect render cards.owl.rules(damage = 6, weight = 0.5, by = "Wren") | Deal 6.\n0.5, Wren.
        \\expect hollis: | Welcome.
        \\expect ended
        \\
    ;
    const fails =
        \\expect render cards.owl.rules(damage = 6, weight = 1, by = "") | Deal 5.\n1, .
        \\expect render cards.fox.rules | Summon a Owl.
        \\
    ;
    const script = "character hollis\n    | Hollis\nend character\narea market\ncue c\n" ++
        "    hollis: | Welcome.\nend cue\nend area\n";
    var temporary = try folder_of("deck", script, &.{
        .{ "fail.krtest", fails },
        .{ "pass.krtest", passes },
    });
    defer temporary.cleanup();
    const io = testing.io;
    const cards = "deck/cards.ziggy";
    try temporary.dir.writeFile(io, .{ .sub_path = cards, .data = cards_document });
    try temporary.dir.writeFile(io, .{ .sub_path = cards ++ "-schema", .data = cards_schema });
    const ran = try run_test(arena_state.allocator(), temporary.dir, &.{ "test", "deck" });
    try testing.expectEqualStrings("", ran.err);
    try testing.expectEqualStrings(
        \\deck/tests/fail.krtest:1: expected cards.owl.rules | Deal 5.\n1, .; came | Deal 6.\n1,.
        \\deck/tests/fail.krtest:2: expected cards.fox.rules to render; 'summons' has no value
        \\kreate: 1 of 2 tests failed
        \\
    , ran.out);
}
