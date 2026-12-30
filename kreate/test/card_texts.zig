//! The card texts of samples/cardgame-workflow/README.md, "A card's rules text": a core that
//! shows its deck in a menu, with the linked story's texts and no story running (spec
//! §3.6.11, §11.1.11, §11.3.3), in English and in German.

const std = @import("std");
const testing = std.testing;
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const cardgame = @import("cardgame-workflow");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const CardKind = cardgame.CardKind;
const CardText = cardgame.data.cards.Card.CardText;

/// The core's own card: the fields its rules use (README.md, "The core's own types").
const Card = struct {
    cost: u8,
    power: u8,
    health: u8,
    ability: enum { none, flying, burrow, light_candle },
};
const Cards = std.EnumArray(CardKind, Card);

/// What changes the numbers of a card while the game runs.
const Fight = struct { buff: u8 = 0, omens: u8 = 0, candle_burns: bool = false };

/// The slots of a card's rules text, by the core's rules: the numbers it would play now.
fn text_slots(card: *const Card, fight: Fight) CardText {
    std.debug.assert(card.power <= 99);
    std.debug.assert(fight.omens <= 99);
    var slots: CardText = .{
        .damage = @as(i32, card.power) + fight.buff,
        .draws = 0,
        .against_fliers = 1.5,
        .lit = fight.candle_burns,
        .leaves = 0,
        .summons = null,
    };
    switch (card.ability) {
        .none, .burrow => {},
        .flying => slots.draws = @as(i32, 1) + fight.omens,
        .light_candle => {
            slots.leaves = 1 + @as(i32, @intFromBool(fight.omens > 0));
            slots.summons = .moth;
        },
    }
    return slots;
}

fn load_embedded(arena: std.mem.Allocator) !*const kreate.Linked {
    const image = cardgame.image();
    const bytes: usize = @intCast(try kreate.load_memory_bytes(image));
    const linked = try arena.create(kreate.Linked);
    linked.* = try kreate.load_trusted(image, try arena.alignedAlloc(u8, alignment, bytes));
    return linked;
}

fn decode_cards(arena: std.mem.Allocator) !Cards {
    const io = testing.io;
    const cwd = std.Io.Dir.cwd();
    const path = "../samples/cardgame-workflow/cards.ziggy";
    var diagnostic: kreate_data.Diagnostic = .{};
    return kreate_data.decode(Cards, .{
        .document_path = "cards.ziggy",
        .document = try cwd.readFileAlloc(io, path, arena, .unlimited),
        .schema_path = "cards.ziggy-schema",
        .schema = try cwd.readFileAlloc(io, path ++ "-schema", arena, .unlimited),
    }, .{
        .nodes = try arena.alloc(kreate_data.document.Node, 512),
        .declarations = try arena.alloc(kreate_data.schema.Declaration, 32),
        .members = try arena.alloc(kreate_data.schema.Member, 64),
        .types = try arena.alloc(kreate_data.schema.Type, 64),
    }, try arena.alloc(u8, 16 * 1024), &diagnostic);
}

/// The deck menu: each card's rules text, a line each.
fn show_deck(
    texts: *const cardgame.Texts,
    cards: *const Cards,
    fight: Fight,
    writer: *std.Io.Writer,
) !void {
    var rendered: kreate.Rendered = .{};
    for (std.enums.values(CardKind)) |kind| {
        const slots = text_slots(cards.getPtrConst(kind), fight);
        try texts.render(.cards, kind, .rules, slots, &rendered);
        try writer.print("{s}\n", .{rendered.text()});
    }
}

test "§11.1.11: card-game's core shows its cards' rules texts with no story running" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena);
    const cards = try decode_cards(arena);
    const texts: cardgame.Texts = try .init(linked);
    var shown: std.Io.Writer.Allocating = .init(arena);
    try show_deck(&texts, &cards, .{}, &shown.writer);
    try testing.expectEqualStrings(
        \\Flies past the card in its way. Spend it to draw 1 card.
        \\Deals 1 damage to the card across from it.
        \\Flier. Deals 2 damage, and 1.5 times that to another flier.
        \\Spend it to draw 1 card.
        \\Lights a candle when you play it.
        \\When it burns out, it leaves 1 moth.
        \\
    , shown.written());

    // A buff and two omens: the same texts with the numbers of the moment.
    shown.clearRetainingCapacity();
    try show_deck(&texts, &cards, .{ .buff = 2, .omens = 2, .candle_burns = true }, &shown.writer);
    try testing.expectEqualStrings(
        \\Flies past the card in its way. Spend it to draw 3 cards.
        \\Deals 3 damage to the card across from it.
        \\Flier. Deals 4 damage, and 1.5 times that to another flier.
        \\Spend it to draw 3 cards.
        \\Its candle burns.
        \\When it burns out, it leaves 2 moths.
        \\
    , shown.written());
}

test "§11.1.11: the same core shows its cards in German, with no story running" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cards = try decode_cards(arena);
    var texts: cardgame.Texts = try .init(try load_embedded(arena));
    const bytes: usize = @intCast(texts.language_memory_bytes());
    try texts.set_language(.de, try arena.alignedAlloc(u8, alignment, bytes));
    var shown: std.Io.Writer.Allocating = .init(arena);
    try show_deck(&texts, &cards, .{ .buff = 2 }, &shown.writer);
    try testing.expectEqualStrings(
        \\Fliegt an der Karte im Weg vorbei. Opfere sie, um 1 Karte zu ziehen.
        \\Fügt der Karte gegenüber 3 Schaden zu.
        \\Flieger. Verursacht 4 Schaden, bei einem anderen Flieger 1,5-mal so viel.
        \\Opfere sie, um 1 Karte zu ziehen.
        \\Zündet beim Ausspielen eine Kerze an.
        \\Ist sie abgebrannt, hinterlässt sie 1 Motte.
        \\
    , shown.written());
    try texts.set_language(.en, &.{});
    shown.clearRetainingCapacity();
    try show_deck(&texts, &cards, .{ .buff = 2 }, &shown.writer);
    try testing.expect(std.mem.startsWith(u8, shown.written(), "Flies past"));
}

test "§10.5: card-game's core plays an event in two languages, in the same states" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena);
    const Bound = cardgame.Bound(*u32, struct {});
    var game: u32 = 0;
    var both: [2]Bound = undefined;
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    for (&both) |*bound| {
        try bound.init(&game, linked, try arena.alignedAlloc(u8, alignment, bytes));
        bound.story.seed(11);
    }
    try both[1].set_language(.de);
    var rendered: kreate.Rendered = .{};
    const cards = try decode_cards(arena);
    const slots = text_slots(cards.getPtrConst(.stoat), .{});
    const names = [_][]const u8{ "Stoat", "Hermelin" };
    const rules = [_][]const u8{
        "Deals 1 damage to the card across from it.",
        "Fügt der Karte gegenüber 1 Schaden zu.",
    };
    for ([_]u32{ 0, 1 }) |pick| {
        for (&both, names, rules) |*bound, name, rule| {
            try bound.start(.@"map.moth_glade");
            _ = try bound.story.step();
            // The story's own texts follow its language, while a menu waits too.
            try bound.texts().render(.cards, .stoat, .rules, slots, &rendered);
            try testing.expectEqualStrings(rule, rendered.text());
            try testing.expectEqualStrings(name, bound.text(.cards, .stoat, .name));
            try bound.story.pick(pick);
            _ = try bound.story.step();
            try testing.expect(bound.story.idle());
        }
        const hash = try both[0].story.state_hash();
        try testing.expectEqual(hash, try both[1].story.state_hash());
    }
}

test "§11.1.11: a card's rules text is the same by its path as by the bindings' names" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const texts: cardgame.Texts = try .init(try load_embedded(arena));
    var typed: kreate.Rendered = .{};
    var named: kreate.Rendered = .{};
    const slots: CardText = .{
        .damage = 4,
        .draws = 1,
        .against_fliers = 1.5,
        .lit = true,
        .leaves = 2,
        .summons = .owl,
    };
    inline for (comptime std.enums.values(CardKind)) |kind| {
        try texts.render(.cards, kind, .rules, slots, &typed);
        try texts.named.render("cards." ++ @tagName(kind) ++ ".rules", &.{
            .{ .name = "damage", .value = .{ .whole = 4 } },
            .{ .name = "draws", .value = .{ .whole = 1 } },
            .{ .name = "against_fliers", .value = .{ .decimal = 1.5 } },
            .{ .name = "lit", .value = .{ .truth = true } },
            .{ .name = "leaves", .value = .{ .whole = 2 } },
            .{ .name = "summons", .value = .{ .item = "owl" } },
        }, &named);
        try testing.expectEqualStrings(typed.text(), named.text());
    }
    // The core draws a keyword as its style says.
    try texts.render(.cards, .owl, .rules, slots, &typed);
    try testing.expectEqual(1, typed.spans().len);
    const span = typed.spans()[0];
    try testing.expectEqualStrings("Flier.", typed.text()[span.start..span.end]);
    try testing.expectEqualStrings("keyword", span.style);
}

test "§9.5: an attempt's miles and stops print as each language writes them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena);
    const Bound = cardgame.Bound(*u32, struct {});
    var game: u32 = 0;
    var bound: Bound = undefined;
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    try bound.init(&game, linked, try arena.alignedAlloc(u8, alignment, bytes));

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
    const linked = try load_embedded(arena);
    const Bound = cardgame.Bound(*u32, struct {});
    var game: u32 = 0;
    var bound: Bound = undefined;
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    try bound.init(&game, linked, try arena.alignedAlloc(u8, alignment, bytes));

    var words: [64]u64 = undefined;
    for ([_]cardgame.Language{ .en, .de }) |language| {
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
