//! Run-time errors and limits (spec §13.3, §13.1): each reported by the call that met it
//! with where it happened, the run stopped, and the story playable again after.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");
const limits = @import("core").limits;

const Story = story_module.Story;
const Heap = runtime.values.Heap;
const Entry = @import("compiler").story_files.Entry;

/// The transcript of a run of `source` from area `a`, which meets no error.
fn expect_run(source: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const actual = try kreate_testing.transcript(arena, story, "a", &.{});
    try testing.expectEqualStrings(expected, actual);
    try testing.expect(story.fault == null);
}

/// The transcript of a run of `source` from area `a` with `picks`, and the story idle after
/// it, able to start again.
fn expect_error(source: []const u8, picks: []const u32, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const actual = try kreate_testing.transcript(arena, story, "a", picks);
    try testing.expectEqualStrings(expected, actual);
    try testing.expect(story.idle());
    try testing.expect(story.fault != null);
    // A state after a fault saves, and the story starts again.
    _ = try story.state_hash();
    _ = try kreate_testing.transcript(arena, story, "a", &.{});
}

test "§13.3.1: a type error, and a condition that isn't a truth value" {
    // Through a parameter without a type: the link reports what it knows (§13.2.3.9).
    try expect_error(
        \\var coins = 3
        \\function same(value) = value
        \\area a
        \\    cue c
        \\        needs same(coins)
        \\        | Never.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error TypeMismatch in a.c
        \\
    );
    try expect_error(
        \\var name = "Hilde"
        \\function same(value) = value
        \\area a
        \\    cue c
        \\        | {same(name) - 1}
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error TypeMismatch in a.c
        \\
    );
}

test "§13.3.1: an argument of another type than its parameter's" {
    // Passed through a parameter without a type, whose value the link doesn't know.
    const rows = [_][]const u8{
        "{count(given)}", "{part(given)}", "{sure(given)}", "{said(given)}", "{at(given)}",
    };
    const fitting = [_][]const u8{ "2", "1.5", "true", "\"x\"", ".yard" };
    const printed = [_][]const u8{ "2", "1.5", "true", "x", "yard" };
    for (rows, 0..) |row, wanted| {
        for (fitting, 0..) |argument, given| {
            var source_buffer: [1024]u8 = undefined;
            const source = try std.fmt.bufPrint(&source_buffer,
                \\enum Room: .yard, .hall
                \\enum Other: .elsewhere
                \\function count(n: int) = n
                \\function part(x: float) = x
                \\function sure(b: bool) = b
                \\function said(t: text) = t
                \\function at(r: .Room) = r
                \\routine show(given)
                \\    | {s}
                \\end routine
                \\area a
                \\    cue c
                \\        show({s})
                \\    end cue
                \\end area
                \\
            , .{ row, argument });
            if (wanted != given) {
                try expect_error(source, &.{}, "= error TypeMismatch in show\n");
                continue;
            }
            var printed_buffer: [64]u8 = undefined;
            const end = "= ran out in a\n";
            try expect_run(source, try std.fmt.bufPrint(
                &printed_buffer,
                "{s}\n{s}",
                .{ printed[given], end },
            ));
        }
    }
}

test "§13.3.1: an argument outside its parameter's range" {
    // Worked out while it runs: the link reports a literal.
    const given = [_][]const u8{ "0", "1", "5", "6" };
    for (given, 0..) |argument, place| {
        for ([_][]const u8{ "lose_hp(hp)", "| {part(hp)}" }) |row| {
            var source_buffer: [512]u8 = undefined;
            const source = try std.fmt.bufPrint(&source_buffer,
                \\var hp = {s}
                \\function part(n: int(1, 5)) = n
                \\extern routine lose_hp(amount: int(1, 5))
                \\    | {{amount}}
                \\end routine
                \\area a
                \\    cue c
                \\        {s}
                \\    end cue
                \\end area
                \\
            , .{ argument, row });
            if (place == 0 or place == 3) {
                try expect_error(source, &.{}, "= error OutOfRange in a.c\n");
                continue;
            }
            var printed_buffer: [64]u8 = undefined;
            const printed = try std.fmt.bufPrint(&printed_buffer, "{s}\n= ran out in a\n", .{
                argument,
            });
            try expect_run(source, printed);
        }
    }
}

test "§13.3.1: a routine's argument is one item of its parameter's enum" {
    const arguments = [_][]const u8{ "[]", ".elsewhere", "[.yard, .hall]", "[.yard, .elsewhere]" };
    for (arguments) |argument| {
        var source_buffer: [512]u8 = undefined;
        const source = try std.fmt.bufPrint(&source_buffer,
            \\enum Room: .yard, .hall
            \\enum Other: .elsewhere
            \\extern routine enter(room: .Room)
            \\routine show(given)
            \\    enter(given)
            \\end routine
            \\area a
            \\    cue c
            \\        show({s})
            \\    end cue
            \\end area
            \\
        , .{argument});
        try expect_error(source, &.{}, "= error TypeMismatch in show\n");
    }
}

test "§13.3.2: division by zero, @mod by zero or less, @value of a set of two" {
    try expect_error(
        \\var zero = 0
        \\area a
        \\    cue c
        \\        | {6 / zero}
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error DivisionByZero in a.c
        \\
    );
    try expect_error(
        \\var zero = 0
        \\area a
        \\    cue c
        \\        do ? Go
        \\            | {@mod(6, zero - 1)}
        \\    end cue
        \\end area
        \\
    , &.{1},
        \\= menu
        \\  1. Go
        \\> 1
        \\= error ModulusNotPositive in a.c.~f9c403bd028c795a
        \\
    );
    try expect_error(
        \\enum Fruit: .pear, .apple
        \\var both = .pear + .apple
        \\area a
        \\    cue c
        \\        | {@value(both)}
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error NotOneItem in a.c
        \\
    );
}

test "§13.3.3: a variable given a value of another type" {
    try expect_error(
        \\var coins = 3
        \\extern function price = "free"
        \\function same(value) = value
        \\area a
        \\    cue c
        \\        coins = same(price)
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error TypeMismatch in a.c
        \\
    );
}

test "§13.3.5: glue between two speakers' lines" {
    try expect_error(
        \\character wren
        \\    | Wren
        \\end character
        \\character hilde
        \\    | Hilde
        \\end character
        \\area a
        \\    cue c
        \\        wren: | Mind the scale.\
        \\        hilde: | It's fine.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\wren [Wren] : Mind the scale. \
        \\= error GlueBetweenSpeakers in a.c
        \\
    );
}

test "§13.3.7: a data value printed, and a step into a null" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try arena.dupe(Entry, &.{
        .{ .path = "cards.ziggy-schema", .bytes =
        \\$ = Cards
        \\
        \\struct Cards {
        \\    /// kreate: enum Card
        \\    cards: {:}Card,
        \\
        \\    struct Card {
        \\        power: ?int,
        \\    }
        \\}
        \\
        },
        .{ .path = "cards.ziggy", .bytes =
        \\.{ .cards = { "owl": .{ .power = 5 }, "moth": .{ .power = null } } }
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\var held = .owl
        \\function same(value) = value
        \\area a
        \\    cue c
        \\        do ? Print
        \\            | {same(cards.cards)}
        \\        do ? Null
        \\            held = .moth
        \\            | {held.power}
        \\    end cue
        \\end area
        \\
        },
    });
    const linked = try kreate_testing.link(arena, entries);
    for ([_]u32{ 1, 2 }, [_][]const u8{
        \\= menu
        \\  1. Print
        \\  2. Null
        \\> 1
        \\= error NotPrintable in a.c.~ab10767e3eb8bb6c
        \\
        ,
        \\= menu
        \\  1. Print
        \\  2. Null
        \\> 2
        \\= error DataNull in a.c.~11b02ad039e73c8a
        \\
    }) |pick, expected| {
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        const actual = try kreate_testing.transcript(arena, story, "a", &.{pick});
        try testing.expectEqualStrings(expected, actual);
        try testing.expect(story.idle());
    }
}

test "§13.3.7: a key only the run knows, to what is no value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, try arena.dupe(Entry, &.{
        .{ .path = "cards.ziggy-schema", .bytes =
        \\$ = Card
        \\
        \\struct Card {
        \\    power: int,
        \\    loose: any,
        \\    /// kreate: area
        \\    spot: bytes,
        \\    rarity: Rarity,
        \\    /// kreate: template Slots
        \\    rules: bytes,
        \\
        \\    union Rarity { common, rare }
        \\    struct Slots { damage: int }
        \\}
        \\
        },
        .{ .path = "cards.ziggy", .bytes =
        \\.{ .power = 5, .loose = 1, .spot = "a", .rarity = .rare, .rules = "R." }
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\var key = "power"
        \\area a
        \\    cue c
        \\        | {@field(cards, key)}
        \\    end cue
        \\end area
        \\
        },
    }));
    for ([_][]const u8{ "power", "loose", "spot", "rarity", "rules" }) |key| {
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        var words: [16]u64 = undefined;
        var heap: Heap = .{ .words = &words };
        try story.set_value("key", try heap.add_text(key), &heap);
        const actual = try kreate_testing.transcript(arena, story, "a", &.{});
        const is_error = std.mem.indexOf(u8, actual, "= error DataMissing in a.c") != null;
        try testing.expectEqual(!std.mem.eql(u8, key, "power"), is_error);
    }
}

test "§13.1: more cues played in one step than 64" {
    try expect_error(
        \\area a
        \\    cue c0
        \\        | C0.
        \\    end cue
        \\    cue c1
        \\        | C1.
        \\    end cue
        \\    cue c2
        \\        | C2.
        \\    end cue
        \\    cue c3
        \\        | C3.
        \\    end cue
        \\    cue c4
        \\        | C4.
        \\    end cue
        \\    cue c5
        \\        | C5.
        \\    end cue
        \\    cue c6
        \\        | C6.
        \\    end cue
        \\    cue c7
        \\        | C7.
        \\    end cue
        \\    cue c8
        \\        | C8.
        \\    end cue
        \\    cue c9
        \\        | C9.
        \\    end cue
        \\    cue c10
        \\        | C10.
        \\    end cue
        \\    cue c11
        \\        | C11.
        \\    end cue
        \\    cue c12
        \\        | C12.
        \\    end cue
        \\    cue c13
        \\        | C13.
        \\    end cue
        \\    cue c14
        \\        | C14.
        \\    end cue
        \\    cue c15
        \\        | C15.
        \\    end cue
        \\    cue c16
        \\        | C16.
        \\    end cue
        \\    cue c17
        \\        | C17.
        \\    end cue
        \\    cue c18
        \\        | C18.
        \\    end cue
        \\    cue c19
        \\        | C19.
        \\    end cue
        \\    cue c20
        \\        | C20.
        \\    end cue
        \\    cue c21
        \\        | C21.
        \\    end cue
        \\    cue c22
        \\        | C22.
        \\    end cue
        \\    cue c23
        \\        | C23.
        \\    end cue
        \\    cue c24
        \\        | C24.
        \\    end cue
        \\    cue c25
        \\        | C25.
        \\    end cue
        \\    cue c26
        \\        | C26.
        \\    end cue
        \\    cue c27
        \\        | C27.
        \\    end cue
        \\    cue c28
        \\        | C28.
        \\    end cue
        \\    cue c29
        \\        | C29.
        \\    end cue
        \\    cue c30
        \\        | C30.
        \\    end cue
        \\    cue c31
        \\        | C31.
        \\    end cue
        \\    cue c32
        \\        | C32.
        \\    end cue
        \\    cue c33
        \\        | C33.
        \\    end cue
        \\    cue c34
        \\        | C34.
        \\    end cue
        \\    cue c35
        \\        | C35.
        \\    end cue
        \\    cue c36
        \\        | C36.
        \\    end cue
        \\    cue c37
        \\        | C37.
        \\    end cue
        \\    cue c38
        \\        | C38.
        \\    end cue
        \\    cue c39
        \\        | C39.
        \\    end cue
        \\    cue c40
        \\        | C40.
        \\    end cue
        \\    cue c41
        \\        | C41.
        \\    end cue
        \\    cue c42
        \\        | C42.
        \\    end cue
        \\    cue c43
        \\        | C43.
        \\    end cue
        \\    cue c44
        \\        | C44.
        \\    end cue
        \\    cue c45
        \\        | C45.
        \\    end cue
        \\    cue c46
        \\        | C46.
        \\    end cue
        \\    cue c47
        \\        | C47.
        \\    end cue
        \\    cue c48
        \\        | C48.
        \\    end cue
        \\    cue c49
        \\        | C49.
        \\    end cue
        \\    cue c50
        \\        | C50.
        \\    end cue
        \\    cue c51
        \\        | C51.
        \\    end cue
        \\    cue c52
        \\        | C52.
        \\    end cue
        \\    cue c53
        \\        | C53.
        \\    end cue
        \\    cue c54
        \\        | C54.
        \\    end cue
        \\    cue c55
        \\        | C55.
        \\    end cue
        \\    cue c56
        \\        | C56.
        \\    end cue
        \\    cue c57
        \\        | C57.
        \\    end cue
        \\    cue c58
        \\        | C58.
        \\    end cue
        \\    cue c59
        \\        | C59.
        \\    end cue
        \\    cue c60
        \\        | C60.
        \\    end cue
        \\    cue c61
        \\        | C61.
        \\    end cue
        \\    cue c62
        \\        | C62.
        \\    end cue
        \\    cue c63
        \\        | C63.
        \\    end cue
        \\    cue c64
        \\        | C64.
        \\    end cue
        \\end area
        \\
    , &.{},
        \\C0.
        \\C1.
        \\C2.
        \\C3.
        \\C4.
        \\C5.
        \\C6.
        \\C7.
        \\C8.
        \\C9.
        \\C10.
        \\C11.
        \\C12.
        \\C13.
        \\C14.
        \\C15.
        \\C16.
        \\C17.
        \\C18.
        \\C19.
        \\C20.
        \\C21.
        \\C22.
        \\C23.
        \\C24.
        \\C25.
        \\C26.
        \\C27.
        \\C28.
        \\C29.
        \\C30.
        \\C31.
        \\C32.
        \\C33.
        \\C34.
        \\C35.
        \\C36.
        \\C37.
        \\C38.
        \\C39.
        \\C40.
        \\C41.
        \\C42.
        \\C43.
        \\C44.
        \\C45.
        \\C46.
        \\C47.
        \\C48.
        \\C49.
        \\C50.
        \\C51.
        \\C52.
        \\C53.
        \\C54.
        \\C55.
        \\C56.
        \\C57.
        \\C58.
        \\C59.
        \\C60.
        \\C61.
        \\C62.
        \\C63.
        \\= error CueLimit in a.c64
        \\
    );
}

test "§13.1: function depth over 32" {
    try expect_error(
        \\function f0 = f1 + 1
        \\function f1 = f2 + 1
        \\function f2 = f3 + 1
        \\function f3 = f4 + 1
        \\function f4 = f5 + 1
        \\function f5 = f6 + 1
        \\function f6 = f7 + 1
        \\function f7 = f8 + 1
        \\function f8 = f9 + 1
        \\function f9 = f10 + 1
        \\function f10 = f11 + 1
        \\function f11 = f12 + 1
        \\function f12 = f13 + 1
        \\function f13 = f14 + 1
        \\function f14 = f15 + 1
        \\function f15 = f16 + 1
        \\function f16 = f17 + 1
        \\function f17 = f18 + 1
        \\function f18 = f19 + 1
        \\function f19 = f20 + 1
        \\function f20 = f21 + 1
        \\function f21 = f22 + 1
        \\function f22 = f23 + 1
        \\function f23 = f24 + 1
        \\function f24 = f25 + 1
        \\function f25 = f26 + 1
        \\function f26 = f27 + 1
        \\function f27 = f28 + 1
        \\function f28 = f29 + 1
        \\function f29 = f30 + 1
        \\function f30 = f31 + 1
        \\function f31 = f32 + 1
        \\function f32 = f33 + 1
        \\function f33 = 0
        \\area a
        \\    cue c
        \\        | {f0}
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error DepthLimit in a.c
        \\
    );
}

test "§13.1: a text over 1024 bytes, and a starting value over its evaluation steps" {
    try expect_error(
        \\var word = "0123456789012345678901234567890123456789012345678901234567890123"
        \\area a
        \\    var long = ""
        \\    cue c
        \\        long = word + word + word + word + word + word + word + word
        \\        long = long + long + word
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error TextTooLong in a.c
        \\
    );
    try expect_error(
        \\function g0 = g1 + g1
        \\function g1 = g2 + g2
        \\function g2 = g3 + g3
        \\function g3 = g4 + g4
        \\function g4 = g5 + g5
        \\function g5 = g6 + g6
        \\function g6 = g7 + g7
        \\function g7 = g8 + g8
        \\function g8 = g9 + g9
        \\function g9 = g10 + g10
        \\function g10 = g11 + g11
        \\function g11 = g12 + g12
        \\function g12 = g13 + g13
        \\function g13 = g14 + g14
        \\function g14 = g15 + g15
        \\function g15 = g16 + g16
        \\function g16 = g17 + g17
        \\function g17 = 1
        \\area a
        \\    var big = g0
        \\    cue c
        \\        | {big}
        \\    end cue
        \\end area
        \\
    , &.{},
        \\= error StepLimit in a
        \\
    );
}

test "an error drops the events queued for the run's end" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var zero = 0
        \\enum Moment: .knock
        \\on happen(.knock): door
        \\area a
        \\    cue c
        \\        do ? Divide
        \\            | {1 / zero}
        \\    end cue
        \\end area
        \\area door
        \\    cue c again
        \\        | Knock.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const no_heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &no_heap);
    _ = try story.step();
    try testing.expectEqual(.queued, try story.happen("knock", .{}));
    try testing.expectEqual(.queued, try story.happen("knock", .{}));
    try story.pick(0);
    var text: std.Io.Writer.Allocating = .init(arena);
    const failure = story.step();
    try testing.expectError(error.DivisionByZero, failure);
    try kreate_testing.write_failure(story, &text.writer, error.DivisionByZero);
    try testing.expectEqualStrings(
        "= error DivisionByZero in a.c.~4d0cb03635b09f95, 2 events dropped\n",
        text.written(),
    );
    try testing.expect(story.idle());
    try testing.expectEqual(0, story.run.queue_count);
}

/// A story of area `a` with `cues` cues of `lines` lines each, every line `text`.
fn printing(arena: std.mem.Allocator, cues: u32, lines: u32, text: []const u8) ![]const u8 {
    assert(cues <= 64 and lines <= 256);
    var source: std.Io.Writer.Allocating = .init(arena);
    const writer = &source.writer;
    try writer.writeAll("area a\n");
    for (0..cues) |cue| {
        try writer.print("    cue c{d}\n", .{cue});
        for (0..lines) |_| try writer.print("        | {s}\n", .{text});
        try writer.writeAll("    end cue\n");
    }
    try writer.writeAll("end area\n");
    return source.written();
}

/// The step of a run from area `a` of `source` meets `expected`, written as a transcript
/// writes it, and the run stops.
fn expect_step_error(source: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    const no_heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &no_heap);
    const failure = if (story.step()) |_| error.TestUnexpectedResult else |failure| failure;
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.write_failure(story, &text.writer, failure);
    try testing.expectEqualStrings(expected, text.written());
    try testing.expect(story.idle());
    _ = try story.state_hash();
}

test "§13.3.4: a step that prints more lines or bytes than its output holds" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // 5 cues of 256 lines: line 1025 is the first of c4.
    try expect_step_error(try printing(arena, 5, 256, "L."), "= error OutputFull in a.c4\n");
    // 768 lines of 100 bytes: past 64 KiB in c2.
    const long: [100]u8 = @splat('x');
    try expect_step_error(try printing(arena, 3, 256, &long), "= error OutputFull in a.c2\n");
}

test "§13.1: picks past 2^31 - 1 in a story, by the host or by a fallback" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var coins = 0
        \\area a
        \\    cue shown
        \\        do ? Go
        \\    end cue
        \\    cue fallback
        \\        do ? Hidden
        \\            needs coins > 5
        \\        do
        \\            | The fallback.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const no_heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &no_heap);
    _ = try story.step();
    story.state.pick = limits.picks_per_story_max;
    // The host's pick is refused, and the menu still waits.
    try testing.expectError(error.PickLimit, story.pick(0));
    try testing.expectEqual(1, story.offered().len);
    story.state.pick = limits.picks_per_story_max - 1;
    try story.pick(0);
    // The fallback's pick is the step's error.
    try testing.expectError(error.PickLimit, story.step());
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.write_failure(story, &text.writer, error.PickLimit);
    try testing.expectEqualStrings("= error PickLimit in a.fallback, fallback 1\n", text.written());
    try testing.expect(story.idle());
}

/// `count` times `text`.
fn repeated(arena: std.mem.Allocator, text: []const u8, count: u32) ![]const u8 {
    assert(text.len > 0 and count > 0);
    const bytes = try arena.alloc(u8, text.len * count);
    for (0..count) |place| @memcpy(bytes[place * text.len ..][0..text.len], text);
    return bytes;
}

/// A cue of the one row `row`, `long` a text of 512 bytes.
fn long_row(arena: std.mem.Allocator, row: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena,
        \\var word = "{s}"
        \\area a
        \\    var long = word + word + word + word
        \\    cue c
        \\        {s}
        \\    end cue
        \\end area
        \\
    , .{ try repeated(arena, "x", 128), row });
}

test "§13.1: a printed line over 1024 bytes, or with more than 32 marks" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const full = try repeated(arena, "x", limits.text_value_bytes_max);
    try expect_run(
        try long_row(arena, "| {long}{long}"),
        try std.fmt.allocPrint(arena, "{s}\n= ran out in a\n", .{full}),
    );
    try expect_step_error(
        try long_row(arena, "| {long}.{long}"),
        "= error TextTooLong in a.c\n",
    );
    const spans = try repeated(arena, "{@em: a}", 32);
    var expected: std.Io.Writer.Allocating = .init(arena);
    try expected.writer.writeAll(try repeated(arena, "a", 32));
    for (0..32) |at| try expected.writer.print(" {{{d}-{d} }}", .{ at, at + 1 });
    try expected.writer.writeAll("\n= ran out in a\n");
    const row = try std.fmt.allocPrint(arena, "| {s}", .{spans});
    try expect_run(try long_row(arena, row), expected.written());
    const row_over = try std.fmt.allocPrint(arena, "| {s}{{@em: a}}", .{spans});
    try expect_step_error(try long_row(arena, row_over), "= error OutputFull in a.c\n");
}

test "§13.3.4: an evaluation that needs more heap than there is" {
    // 8 texts of 1024 bytes a call: 15 calls fit in the heap's 128 KiB, 16 don't.
    const source =
        \\var word = "0123456789012345678901234567890123456789012345678901234567890123"
        \\var depth = 10
        \\function deep(n, p, q, r, t, u, v, w, x)
        \\    if n > 0: deep(n - 1, p + "", q + "", r + "", t + "", u + "", v + "", w + "", x + "")
        \\    else: 1
        \\end function
        \\area a
        \\    var s = word + word + word + word + word + word + word + word
        \\    cue c again
        \\        s = s + s
        \\        | {deep(depth, s, s, s, s, s, s, s, s)}
        \\    end cue
        \\end area
        \\
    ;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    try testing.expectEqualStrings(
        "1\n= ran out in a\n",
        try kreate_testing.transcript(arena, story, "a", &.{}),
    );
    try story.set_value("depth", .{ .whole = 20 }, &.{ .words = &.{} });
    try testing.expectEqualStrings(
        "= error HeapFull in a.c\n",
        try kreate_testing.transcript(arena, story, "a", &.{}),
    );
    try testing.expect(story.idle());
}

test "§13.3.4: an evaluation that needs more stack than there is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue c again
        \\        | {1 + (2 + (3 + (4 + 5)))}
        \\    end cue
        \\end area
        \\
    , .unbound);
    // The story's own stack is ample for any line: a small one stands in for it.
    const buffers = &story.starting.buffers;
    const stack = buffers.stack;
    const ends = buffers.ends;
    buffers.stack = stack[0..4];
    buffers.ends = ends[0..4];
    try testing.expectEqualStrings(
        "= error StackFull in a.c\n",
        try kreate_testing.transcript(arena, story, "a", &.{}),
    );
    buffers.stack = stack;
    buffers.ends = ends;
    try testing.expectEqualStrings(
        "15\n= ran out in a\n",
        try kreate_testing.transcript(arena, story, "a", &.{}),
    );
}
