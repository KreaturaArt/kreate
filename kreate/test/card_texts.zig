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
const Fight = struct { buff: u8 = 0, omens: u8 = 0 };

/// The slots of a card's rules text, by the core's rules: the numbers it would play now.
fn text_slots(card: *const Card, fight: Fight) CardText {
    std.debug.assert(card.power <= 99);
    std.debug.assert(fight.omens <= 99);
    var slots: CardText = .{
        .damage = @as(i32, card.power) + fight.buff,
        .draws = 0,
        .summons = null,
    };
    switch (card.ability) {
        .none, .burrow => {},
        .flying => slots.draws = @as(i32, 1) + fight.omens,
        .light_candle => slots.summons = .moth,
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
        \\Flies past the card in its way and deals 2 damage. Spend it to draw 1 card.
        \\Lights a candle when you play it. When it burns out, this card takes its place: Moth.
        \\
    , shown.written());

    // A buff and two omens: the same texts with the numbers of the moment.
    shown.clearRetainingCapacity();
    try show_deck(&texts, &cards, .{ .buff = 2, .omens = 2 }, &shown.writer);
    try testing.expectEqualStrings(
        \\Flies past the card in its way. Spend it to draw 3 cards.
        \\Deals 3 damage to the card across from it.
        \\Flies past the card in its way and deals 4 damage. Spend it to draw 3 cards.
        \\Lights a candle when you play it. When it burns out, this card takes its place: Moth.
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
    const german = "Fliegt an der Karte im Weg vorbei. Opfere sie, um 1 Karte zu ziehen.\n" ++
        "Fügt der Karte gegenüber 3 Schaden zu.\n" ++
        "Fliegt an der Karte im Weg vorbei und verursacht 4 Schaden. " ++
        "Opfere sie, um 1 Karte zu ziehen.\n" ++
        "Zündet beim Ausspielen eine Kerze an. " ++
        "Brennt sie aus, kommt diese Karte an ihre Stelle: Motte.\n";
    try testing.expectEqualStrings(german, shown.written());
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
    const slots: CardText = .{ .damage = 1, .draws = 1, .summons = null };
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
    const slots: CardText = .{ .damage = 4, .draws = 1, .summons = .owl };
    inline for (comptime std.enums.values(CardKind)) |kind| {
        try texts.render(.cards, kind, .rules, slots, &typed);
        try texts.named.render("cards." ++ @tagName(kind) ++ ".rules", &.{
            .{ .name = "damage", .value = .{ .whole = 4 } },
            .{ .name = "draws", .value = .{ .whole = 1 } },
            .{ .name = "summons", .value = .{ .item = "owl" } },
        }, &named);
        try testing.expectEqualStrings(typed.text(), named.text());
    }
}
