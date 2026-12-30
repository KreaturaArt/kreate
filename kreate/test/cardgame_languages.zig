//! A core of samples/cardgame-workflow that is played in several languages (spec §10.5,
//! §11.1.9): the moments' values and the cards' forms in the story's lines, the game's own
//! strings, and what a player sees who changes the language while the story runs.

const std = @import("std");
const testing = std.testing;
const kreate = @import("kreate");
const cardgame = @import("cardgame-workflow");
const load_embedded = @import("card_texts.zig").load_embedded;

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const CardKind = cardgame.CardKind;

/// The rules of the core aren't at work here: every extern gives its fallback of host.krt.
const Game = struct {};
const Bound = cardgame.Bound(*Game, struct {});

fn bound_of(arena: std.mem.Allocator, game: *Game) !*Bound {
    const linked = try load_embedded(arena);
    const bound = try arena.create(Bound);
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    try bound.init(game, linked, try arena.alignedAlloc(u8, alignment, bytes));
    return bound;
}

test "§9.5: an attempt's miles and stops print as each language writes them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var game: Game = .{};
    const bound = try bound_of(arena, &game);

    const Case = struct { cardgame.Language, []const u8 };
    for ([_]Case{
        .{ .en, "Hollis writes in his ledger: 3.5 miles, fight, rest." },
        .{ .de, "Hollis schreibt in sein Buch: 3,5 Meilen, Kampf, Rast." },
    }) |case| {
        const language, const ledger = case;
        try bound.set_language(language);
        try testing.expectEqual(.started, try bound.happen(.attempt_lost, .{
            .miles = 3.5,
            .stops = .initMany(&.{ .rest, .fight }),
        }));
        _ = try bound.story.step();
        const output = &bound.story.run.output;
        try testing.expectEqual(2, output.lines_count);
        try testing.expectEqualStrings(ledger, output.text_of(output.lines[1].text));
        try testing.expect(bound.story.idle());
    }
}

test "§10.1.7: every card has the forms that a translated line may need, in both languages" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var game: Game = .{};
    const bound = try bound_of(arena, &game);

    var words: [64]u64 = undefined;
    for (std.enums.values(cardgame.Language)) |language| {
        try bound.set_language(language);
        inline for (comptime std.enums.values(CardKind)) |kind| {
            // A new card without its line in grammar.ziggy, or without its German, stops here.
            inline for (.{ ".accusative", ".its" }) |form| {
                var heap: kreate.Heap = .{ .words = &words };
                const path = "grammar." ++ @tagName(kind) ++ form;
                const found = try bound.story.get_value(path, &heap);
                const text = heap.text_bytes((found orelse return error.TestNoForm).text);
                try testing.expect(text.len > 0);
                const english = std.mem.startsWith(u8, text, "the ") or
                    std.mem.eql(u8, text, "its");
                try testing.expectEqual(language == .en, english);
            }
        }
    }
}

test "§18.15: the core shows the game's own strings in the story's language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var game: Game = .{};
    const bound = try bound_of(arena_state.allocator(), &game);
    const Hud = cardgame.data.ui.Ui.Hud;
    const purse: Hud.Gold = .{ .amount = 12 };
    const last: Hud.Candles = .{ .amount = 1, .last = true };

    const Case = struct { cardgame.Language, []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ .en, "Your deck", "12 gold", "Last candle" },
        .{ .de, "Dein Stapel", "12 Gold", "Letzte Kerze" },
        // Austria has a word of its own for the deck, and the rest from the German.
        .{ .de_AT, "Dein Stoß", "12 Gold", "Letzte Kerze" },
    }) |case| {
        const language, const deck, const gold, const candle = case;
        try bound.set_language(language);
        try testing.expectEqualStrings(deck, bound.text(.ui, .menu, .deck));
        var rendered: kreate.Rendered = .{};
        const texts = bound.texts();
        try texts.render(.ui, .hud, .gold, purse, &rendered);
        try testing.expectEqualStrings(gold, rendered.text());
        try testing.expectEqual(0, rendered.spans().len);
        // The last candle is a keyword, which the core draws in its own colour.
        try texts.render(.ui, .hud, .candles, last, &rendered);
        try testing.expectEqualStrings(candle, rendered.text());
        try testing.expectEqualStrings("keyword", rendered.spans()[0].style);
    }
}
