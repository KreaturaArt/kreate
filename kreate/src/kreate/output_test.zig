//! Printed lines (output.zig, spec §9): a test story's cue's `say` and `tag` rows, printed
//! in order and written out, a line each: `speaker (tone): text #tag {span} ^pause \`.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const core = @import("core");
const story_module = @import("story.zig");
const output_module = @import("output.zig");
const environment_module = @import("environment.zig");
const kreate_testing = @import("testing.zig");

const Entry = compiler.story_files.Entry;
const Story = story_module.Story;
const Output = output_module.Output;
const Environment = environment_module.Environment;
const Opcode = core.code.Opcode;

var output_memory: [256 * 1024]u8 align(8) = undefined;

/// The lines the first cue's `say` and `tag` rows print, written out, or the error a row
/// meets.
fn printed(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const story = try kreate_testing.story_from(arena, source, .unbound);
    var carver: compiler.memory_carver.Carver = .init(&output_memory);
    var output: Output = .carve(&carver);
    var environment: Environment = .{ .story = story, .stream = &story.state.streams[0] };
    const tables = &story.linked.tables;
    const rows = tables.cues[0].rows;
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    for (tables.code_opcodes[rows.start..][0..rows.count], 0..) |byte, offset| {
        const operand = tables.code_operands[rows.start + offset];
        const result = switch (@as(Opcode, @fromBackingInt(@intCast(byte)))) {
            .say => output.say(&environment, operand),
            .tag => output.tag(&environment, operand),
            else => continue,
        };
        result catch |failure| {
            try writer.print("error {t}\n", .{failure});
            break;
        };
    }
    try kreate_testing.write_lines(story, &output, writer);
    return text.written();
}

fn expect_printed(source: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const actual = try printed(arena_state.allocator(), source);
    try testing.expectEqualStrings(expected, actual);
}

test "lines are trimmed, runs of spaces become one, and an empty line goes with its tags" {
    try expect_printed(
        \\var day = 1
        \\area a
        \\    cue c
        \\        |   Lots    of   room.
        \\        | {""}
        \\        # dropped
        \\        | {if day > 1: again}
        \\        | Kept.
        \\        # kept
        \\    end cue
        \\end area
        \\
    ,
        \\Lots of room.
        \\Kept. #kept
        \\
    );
}

test "§10.4: a printed line has its line ID, a title too; none without a lock file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const line_testing = compiler.line_testing;
    const unlocked = [_]Entry{.{ .path = "story.krt", .bytes =
        \\area a
        \\    cue c
        \\        | A gull.
        \\        | A \
        \\        | heron.
        \\        do ? Go
        \\    end cue
        \\end area
        \\
    }};
    const locked = try line_testing.with_lock(arena, &unlocked, null);
    var text: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const Entry{ &unlocked, locked }) |entries| {
        const linked = try kreate_testing.link(arena, entries);
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        try story.start(story.find_area("a").?, &.{}, &.{ .words = &.{} });
        _ = try story.step();
        const output = &story.run.output;
        for (output.lines[0..output.lines_count]) |line| {
            const id = if (line.line_id) |*it| it.text() else "no ID";
            try text.writer.print("{s} '{s}'\n", .{ id, output.text_of(line.text) });
        }
        const title = story.run.menu.lines[story.offered()[0].title];
        const title_id = if (title.line_id) |*it| it.text() else "no ID";
        const shown = story.run.menu.text_of(title.text);
        try text.writer.print("{s} title '{s}'\n", .{ title_id, shown });
    }
    try testing.expectEqualStrings(
        \\no ID 'A gull.'
        \\no ID 'A '
        \\no ID 'heron.'
        \\no ID title 'Go'
        \\XF6TR 'A gull.'
        \\32C5V 'A '
        \\8JJYG 'heron.'
        \\36930 title 'Go'
        \\
    , text.written());
}

/// Expects the take of each line that the cue of `rows` prints, a line each, without its ID.
fn expect_takes(comptime rows: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const unlocked = [_]Entry{
        .{ .path = "story.krt", .bytes = "var card = .owl\nvar other = .hare\nvar cards_met = " ++
            "[.owl, .hare]\nvar coins = 2\nfunction named(kind) = kind.name\n" ++
            "extern routine show(kind: .CardKind)\n    | {kind.name}!\nend routine\n" ++
            "area a\n    cue c again\n" ++ rows ++ "        do ? Go\n    end cue\nend area\n" },
        .{ .path = "cards.ziggy-schema", .bytes = "/// kreate: enum CardKind\n$ = {:}Card\n" ++
            "struct Card {\n    /// kreate: text\n    name: bytes,\n    cost: int,\n" ++
            "    /// kreate: item CardKind\n    next: any,\n}\n" },
        .{ .path = "cards.ziggy", .bytes = "{\n" ++
            "    \"owl\": .{ .name = \"Owl\", .cost = 2, .next = .hare },\n" ++
            "    \"hare\": .{ .name = \"Hare\", .cost = 0, .next = .hare },\n}\n" },
    };
    const entries = try compiler.line_testing.with_lock(arena, &unlocked, null);
    const story = try kreate_testing.story_of(
        arena,
        try kreate_testing.link(arena, entries),
        .unbound,
    );
    try story.start(story.find_area("a").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    const output = &story.run.output;
    var text: std.Io.Writer.Allocating = .init(arena);
    for (output.lines[0..output.lines_count]) |line| {
        const take = output.text_of(line.take);
        if (take.len > 0) try testing.expectStringStartsWith(take, line.line_id.?.text());
        const suffix = if (take.len == 0) "none" else take[line.line_id.?.text().len..];
        try text.writer.print("{s}: {s}\n", .{ output.text_of(line.text), suffix });
    }
    try testing.expectEqualStrings(expected, text.written());
}

test "§10.4: a line's take has the choices it printed, and the items it hangs on" {
    try expect_takes(
        \\        | A gull. {@em: So} there{@pause(0.5)}.
        \\        | It {if coins == 1: pours / rains{if coins > 1: , still}}.
        \\        | One{if coins > 9: , or more}.
        \\        | {@plural(coins): Coin / Coins} {@cycle: here / there}{@once: !}.
        \\
    ,
        \\A gull. So there.: 
        \\It rains, still.: .2.1
        \\One.: .0
        \\Coins here!.: .2.1.1
        \\
    );
    try expect_takes(
        \\        | {card.name}, {card.next.name} and {other.name}{if coins > 1: : {card.name}}.
        \\        | {cards.owl.name} and {card}, {card.cost} coins.
        \\        | {coins} coins.
        \\        | {if coins > 9: {coins} / Few} coins.
        \\        | {cards_met}.
        \\        | {named(card)}.
        \\        show(.hare)
        \\
    ,
        \\Owl, Hare and Hare: Owl.: .owl.hare.1
        \\Owl and owl, 2 coins.: .owl
        \\2 coins.: none
        \\Few coins.: .2
        \\owl, hare.: none
        \\Owl.: none
        \\Hare!: .hare
        \\
    );
}

test "a form that prints nothing takes one space next to it" {
    try expect_printed(
        \\var day = 1
        \\var storm = false
        \\var times = 1
        \\area a
        \\    cue c
        \\        | The church bell rang {if day > 1: again}.
        \\        | The {if storm: drenched} ferryman waved.
        \\        | booth{if times > 1: , still}.
        \\        | {if storm: Rain} fell.
        \\        | The bell rang {if day == 1: again}.
        \\        | Wait {@pause(0.5)} here.
        \\    end cue
        \\end area
        \\
    ,
        \\The church bell rang.
        \\The ferryman waved.
        \\booth.
        \\fell.
        \\The bell rang again.
        \\Wait here. ^5:0.5
        \\
    );
}

test "values print as §9.5 says, and only the chosen choice is worked out" {
    try expect_printed(
        \\enum Spice: .saffron, .clove = 5, .mace = 2
        \\var coins = 3
        \\var weight = 1.5
        \\var known = [.saffron, .clove, .mace]
        \\area a
        \\    cue c
        \\        | {coins} coins, {weight} kg, {coins > 2}, {known}.
        \\        | {@plural(coins): one coin / {coins} coins}
        \\        | {if coins > 9: {1 / (3 - coins)} / fine}
        \\        | {1 / (3 - coins)}
        \\    end cue
        \\end area
        \\
    ,
        \\error DivisionByZero
        \\3 coins, 1.5 kg, true, saffron, mace, clove.
        \\3 coins
        \\fine
        \\
    );
}

test "spans, tags with inline logic, story tags and speakers with tones" {
    try expect_printed(
        \\# t: Dusk
        \\enum Style: .shake
        \\var who = "ned"
        \\character wren
        \\    | Wren
        \\end character
        \\area a
        \\    cue c
        \\        # s: x
        \\        wren: (sharp) | You're {@em: late}, {@style(.shake): so} late.
        \\        # w: {who}
        \\        | Narration.
        \\    end cue
        \\end area
        \\
    ,
        \\wren [Wren] (sharp) : You're late, so late. #t: Dusk #s: x #w: ned {7-11 } {13-15 shake}
        \\Narration.
        \\
    );
}

test "glue keeps a line's end and continues it, but not between two speakers" {
    try expect_printed(
        \\character wren
        \\    | Wren
        \\end character
        \\character oskar
        \\    | Oskar
        \\end character
        \\area a
        \\    cue c
        \\        | 'No.' \
        \\        | I didn't explain.
        \\        wren: | Herring \
        \\        oskar: | Fresh!
        \\    end cue
        \\end area
        \\
    ,
        \\error GlueBetweenSpeakers
        \\'No.'  \
        \\I didn't explain.
        \\wren [Wren] : Herring  \
        \\
    );
}

test "§9.1.5: a line break from data stays inside its line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &.{
        .{ .path = "signs.ziggy", .bytes = ".gate = \"Pier 3\\nClosed\",\n" },
        .{ .path = "signs.ziggy-schema", .bytes =
        \\$ = Signs
        \\
        \\struct Signs { gate: bytes, }
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\area a
        \\    cue c
        \\        | It says: {signs.gate}.
        \\        # sign: {signs.gate}
        \\        | You read it.
        \\    end cue
        \\end area
        \\
        },
    });
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try testing.expectEqualStrings(
        \\It says: Pier 3
        \\Closed. #sign: Pier 3
        \\Closed
        \\You read it.
        \\= ran out in a
        \\
    , try kreate_testing.transcript(arena, story, "a", &.{}));
    try testing.expectEqual(2, story.run.output.lines_count);
}

test "§9.3.2: glue works across rows, routines, moves, cues, `end ask` and steps" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var coins = 0
        \\routine shout
        \\    | from a routine, \
        \\end routine
        \\area a
        \\    cue first
        \\        | From a row, \
        \\        coins + 1
        \\        shout()
        \\        | to a cue, \
        \\    end cue
        \\    cue second
        \\        | then \
        \\        ask
        \\            say ? 'No,' \
        \\                | I said, \
        \\        end ask
        \\        | after the ask, \
        \\        go b
        \\    end cue
        \\end area
        \\area b
        \\    cue c
        \\        | and after a move.
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectEqualStrings(
        \\From a row,  \
        \\from a routine,  \
        \\to a cue,  \
        \\then  \
        \\= menu
        \\  1. 'No,'  \
        \\> 1
        \\'No,'  \
        \\I said,  \
        \\after the ask,  \
        \\and after a move.
        \\= ran out in b
        \\
    , try kreate_testing.transcript(arena, story, "a", &.{1}));
}

test "§9.5: a plural text and data don't print, on their own or in a tag" {
    // The link finds both by their type (§13.2.7, §13.2.3.9), but not an untyped function's
    // value.
    inline for (.{ "| {any(1)}", "| {any(-1)}", "# n: {any(1)}\n        | Hi." }) |row| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const linked = try kreate_testing.link(arena, &.{
            .{ .path = "data.ziggy", .bytes = ".ferries = [\"ferry\", \"ferries\"],\n" },
            .{ .path = "data.ziggy-schema", .bytes =
            \\$ = Data
            \\
            \\struct Data {
            \\    /// kreate: plural
            \\    ferries: []bytes,
            \\}
            \\
            },
            .{ .path = "story.krt", .bytes = "function any(n)\n    if n > 0: data.ferries\n" ++
                "    else if n < 0: data\n    else: 0\nend function\n" ++
                "area a\n    cue c\n        " ++ row ++
                "\n    end cue\nend area\n" },
        });
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        try testing.expectEqualStrings(
            "= error NotPrintable in a.c\n",
            try kreate_testing.transcript(arena, story, "a", &.{}),
        );
    }
}

test "§9.3.3: after a pick, another speaker's line starts anew past an open glue" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\character wren
        \\    | Wren
        \\end character
        \\character oskar
        \\    | Oskar
        \\end character
        \\area a
        \\    cue c
        \\        wren: | Herring \
        \\        ask
        \\            do ? Wait
        \\        end ask
        \\        oskar: | Fresh!
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectEqualStrings(
        \\wren [Wren] : Herring  \
        \\= menu
        \\  1. Wait
        \\> 1
        \\oskar [Oskar] : Fresh!
        \\= ran out in a
        \\
    , try kreate_testing.transcript(arena, story, "a", &.{1}));
}
