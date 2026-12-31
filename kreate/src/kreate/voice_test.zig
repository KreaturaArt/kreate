//! The lists of a story's takes (spec §10.6): each choice and each item once, in order, and
//! whatever a run prints among them, in each language.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const voice = @import("voice.zig");

const Allocator = std.mem.Allocator;
const Entry = compiler.story_files.Entry;
const Fixture = compiler.pack_testing.Fixture;
const Pack = compiler.pack_image.Pack;
const Pair = compiler.pack_testing.Pair;
const Units = compiler.translation_units.Units;

/// A story whose cue has `rows`, with cards, in English and German.
fn fixture_of(arena: Allocator, comptime rows: []const u8) !Fixture {
    const own = [_]Entry{
        .{ .path = "story.krt", .bytes = "var card = .owl\nvar coins = 2\nvar tide = .low\n" ++
            "enum Tide: .low, .high\nextern function weather = .low\n" ++
            "function named(kind) = | {kind.name}\ncharacter wren\n    | Wren\nend character\n" ++
            "extern routine show(kind: .CardKind)\n    | {kind.name}!\nend routine\n" ++
            "extern routine tell(what)\n    | {what}!\nend routine\n" ++
            "area a\n    cue c again\n" ++ rows ++
            "        do again ? Go\n            go a\n" ++
            "        say ? Off {if coins > 1: I / we} go\n    end cue\nend area\n" },
        .{ .path = "cards.ziggy-schema", .bytes = "/// kreate: enum CardKind\n$ = {:}Card\n" ++
            "struct Card {\n    /// kreate: text\n    name: bytes,\n    cry: ?bytes,\n}\n" },
        .{ .path = "cards.ziggy", .bytes = "{\n" ++
            "    \"owl\": .{ .name = \"Owl\", .cry = \"Hoo\" },\n" ++
            "    \"hare\": .{ .name = \"Hare\" },\n}\n" },
        .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
    };
    return .init_files(arena, &own);
}

fn units_of(fixture: *const Fixture) !Units {
    const units_max = @import("core").limits.translation_units_max;
    const collect = compiler.translation_units.collect;
    return collect(fixture.arena, fixture.listed, fixture.linked, units_max);
}

/// The takes in the language of `pack` as `.suffix: text` lines.
fn list_of(fixture: *const Fixture, pack: ?*const Pack) ![]const u8 {
    const units = try units_of(fixture);
    const found = try voice.collect(fixture.arena, &units, pack);
    var text: std.Io.Writer.Allocating = .init(fixture.arena);
    for (found.rows) |*row| {
        if (row.kind != .take) try text.writer.print("{t}", .{row.kind});
        try text.writer.print("{s}: {s}\n", .{ row.suffix, row.text });
    }
    if (found.untranslated > 0) {
        try text.writer.print("untranslated: {d}\n", .{found.untranslated});
    }
    return text.written();
}

fn expect_list(comptime rows: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture = try fixture_of(arena_state.allocator(), rows);
    // The option's title and the routines' lines come with every one of them.
    const always = ".1: Off I go\n.2: Off we go\n.owl: Owl!\n.hare: Hare!\nfree: […]!\n";
    const list = try list_of(&fixture, null);
    try testing.expectStringEndsWith(list, always);
    try testing.expectEqualStrings(expected, list[0 .. list.len - always.len]);
}

test "§10.6: a take for each choice, and for each item" {
    try expect_list(
        \\        | A gull. {@em: So} there{@pause(0.5)}.
        \\        | It {if coins == 1: pours / rains{if tide == .low: , still}}.
        \\        wren: | {@plural(coins): Coin / Coins}{@once: ! / ?}
        \\        | {@shuffle: One / Two}.
        \\        | {card.name}, {tide} and {cards.owl.name}.
        \\
    ,
        \\: A gull. *So* there[pause 0.5 s].
        \\.1: It pours.
        \\.2.1: It rains, still.
        \\.2.0: It rains.
        \\.1.1: Coin!
        \\.1.2: Coin?
        \\.1.0: Coin
        \\.2.1: Coins!
        \\.2.2: Coins?
        \\.2.0: Coins
        \\.1: One.
        \\.2: Two.
        \\.owl.low: Owl, low and Owl.
        \\.owl.high: Owl, high and Owl.
        \\.hare.low: Hare, low and Owl.
        \\.hare.high: Hare, high and Owl.
        \\
    );
}

test "§10.6: what goes together, what no take has, and what prints nothing" {
    try expect_list(
        \\        | {if coins > 1: Many / One} is {if coins > 1: many / one}.
        \\        | {if @random(1, 2) == 1: a / b}{if @random(1, 2) == 1: a / b}
        \\        | {if coins > 1: Rain}
        \\        | {card.name} says {card.cry}.
        \\        | {if coins > 1: {coins} coins / {named(card)}}, {@stopping: so / no}.
        \\        | {if coins > 9: {coins} / Few} coins.
        \\        | It is {weather}.
        \\
    ,
        \\.1.1: Many is many.
        \\.2.2: One is one.
        \\.1.1: aa
        \\.1.2: ab
        \\.2.1: ba
        \\.2.2: bb
        \\.1: Rain
        \\.owl: Owl says Hoo.
        \\free: […] coins, so.
        \\.2: Few coins.
        \\free: […] coins.
        \\free: It is […].
        \\
    );
}

test "§10.6: a line with too many takes is listed once" {
    const three = "{if @random(1, 2) == 1: a / b}" ++ "{if @random(1, 2) == 1: a / b}" ++
        "{if @random(1, 2) == 1: a / b}";
    const nine = three ++ three ++ three;
    try expect_list("        | " ++ nine ++ "\n", "too_many: aaaaaaaaa\n");
    try expect_list("        | {@random(1, 2)}" ++ nine ++ "\n", "too_many: […]aaaaaaaaa\n");
}

const german = [_]Pair{
    .{
        "It {if coins == 1: pours / rains}, {@once: my / dear} {card.name}.",
        &.{"{@once: Mein / Lieber} {card.name}, es {if coins == 1: gießt / regnet}."},
    },
    .{ "Coin, {tide}.", &.{ "{tide}: Münze.", "{tide}: Münzen." } },
    .{ "Off {if coins > 1: I / we} go", &.{"Los"} },
    .{ "Owl", &.{"Eule"} },
    .{ "low", &.{"Ebbe"} },
};

test "§10.6: a translation has takes of its own" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture = try fixture_of(arena_state.allocator(),
        \\        | It {if coins == 1: pours / rains}, {@once: my / dear} {card.name}.
        \\        | {coins} coins.
        \\
    );
    try fixture.translate("de", &.{ german[0], german[2], german[3] });
    try testing.expectEqualStrings(
        \\.1.owl.1: Mein Eule, es gießt.
        \\.1.owl.2: Mein Eule, es regnet.
        \\.1.hare.1: Mein Hare, es gießt.
        \\.1.hare.2: Mein Hare, es regnet.
        \\.2.owl.1: Lieber Eule, es gießt.
        \\.2.owl.2: Lieber Eule, es regnet.
        \\.2.hare.1: Lieber Hare, es gießt.
        \\.2.hare.2: Lieber Hare, es regnet.
        \\.0.owl.1: Eule, es gießt.
        \\.0.owl.2: Eule, es regnet.
        \\.0.hare.1: Hare, es gießt.
        \\.0.hare.2: Hare, es regnet.
        \\: Los
        \\untranslated: 3
        \\
    , try list_of(&fixture, try kreate_testing.german_of(&fixture)));
}

test "§10.6: every line that a run prints has its take in the list" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture = try fixture_of(arena_state.allocator(),
        \\        | It {if coins == 1: pours / rains}, {@once: my / dear} {card.name}.
        \\        | {@plural(coins): Coin / Coins}, {tide}.
        \\        | {@shuffle: One / Two}{@cycle: ! / ? / .}
        \\        show(.hare)
        \\        if coins == 1: card = .hare
        \\        if coins == 3: tide = .high
        \\        coins = @random(1, 3)
        \\
    );
    try expect_listed(&fixture, null, "en");
    const shuffled: Pair = .{
        "{@shuffle: One / Two}{@cycle: ! / ? / .}",
        &.{"{@cycle: ¡ / ¿ / -}{@shuffle: Eins / Zwei}"},
    };
    try fixture.translate("de", &(german ++ .{shuffled}));
    try expect_listed(&fixture, try kreate_testing.german_of(&fixture), "de");
}

const picks_count = 20;

/// Plays the cue over and over in the language `code`, that of `pack`: each line it prints
/// has its take in the list, with the same words.
fn expect_listed(fixture: *const Fixture, pack: ?*const Pack, code: []const u8) !void {
    const arena = fixture.arena;
    const units = try units_of(fixture);
    const found = try voice.collect(arena, &units, pack);
    const story = try kreate_testing.story_in(arena, fixture, pack);
    try story.start(story.find_area("a").?, &.{}, &.{ .words = &.{} });
    var seen: u32 = 0;
    for (0..picks_count) |_| {
        _ = try story.step();
        const printed = &story.run.output;
        for (printed.lines[0..printed.lines_count]) |*line| {
            // The routine's isn't translated, and so has the source's take.
            if (!std.mem.eql(u8, line.language, code)) {
                try testing.expectEqualStrings("en", line.language);
                try testing.expectEqualStrings("Hare!", printed.text_of(line.text));
                continue;
            }
            const suffix = printed.text_of(line.take)[line.line_id.?.text().len..];
            const row = for (found.rows) |*row| {
                if (units.list[row.unit].message != line.message) continue;
                if (std.mem.eql(u8, row.suffix, suffix)) break row;
            } else {
                std.debug.print("no take '{s}'\n", .{suffix});
                return error.TestUnexpectedResult;
            };
            try testing.expectEqualStrings(row.text, printed.text_of(line.text));
            seen += 1;
        }
        try story.pick(0);
    }
    try testing.expectEqual(picks_count * @as(u32, if (pack == null) 4 else 3), seen);
}
