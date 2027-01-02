//! Typed reads of the entries of a map in a field of a data file's root struct (spec §11.3.3):
//! its texts and its text templates, beside another map's, in the source language and another.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");
const texts_module = @import("texts.zig");

const Entry = compiler.story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const schema =
    \\$ = Deck
    \\struct Deck {
    \\    hand: int,
    \\    first: Card,
    \\    /// kreate: enum CardName
    \\    cards: {:}Card,
    \\    /// kreate: enum RelicName
    \\    relics: {:}Relic,
    \\}
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: template Slots
    \\    rules: bytes,
    \\    struct Slots { damage: int }
    \\}
    \\struct Relic {
    \\    /// kreate: text
    \\    name: ?bytes,
    \\    /// kreate: template Slots
    \\    rules: bytes,
    \\    struct Slots { heal: int }
    \\}
    \\
;

const document =
    \\.hand = 5,
    \\.first = .{ .name = "Club", .rules = "Club {damage}." },
    \\.cards = {
    \\    "strike": .{ .name = "Strike", .rules = "Deal {damage}." },
    \\    "guard": .{ .name = "Guard", .rules = "Block {damage}." },
    \\},
    \\.relics = {
    \\    "bell": .{ .name = "Bell", .rules = "Heal {heal}." },
    \\    "coin": .{ .name = null, .rules = "Nothing." },
    \\},
    \\
;

const files = [_]Entry{
    .{ .path = "deck.ziggy", .bytes = document },
    .{ .path = "deck.ziggy-schema", .bytes = schema },
    .{ .path = "story.krt", .bytes = "" },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
};

const CardName = enum { strike, guard };
const RelicName = enum { bell, coin };
const Card = struct {
    name: []const u8,
    rules: []const u8,

    const Slots = struct { damage: i32 };
};
const Relic = struct {
    name: ?[]const u8,
    rules: []const u8,

    const Slots = struct { heal: i32 };
};
const Deck = struct {
    hand: i32,
    first: Card,
    cards: std.EnumArray(CardName, Card),
    relics: std.EnumArray(RelicName, Relic),
};

fn names_with(comptime RelicSlots: type) bindings.Names {
    return .{
        .language = enum { en, de },
        .enums = &.{
            .{ .name = "CardName", .type = CardName },
            .{ .name = "RelicName", .type = RelicName },
        },
        .level = enum {},
        .actor = union(enum) { character: enum {}, prop: enum {} },
        .area = enum {},
        .area_settings = union(enum) {},
        .event = union(enum) { strike, guard, bell, coin },
        .functions = &.{},
        .routines = &.{},
        .data_file = enum { deck },
        .data = &.{.{
            .path = "deck",
            .type = Deck,
            .texts = &.{
                .{ .type = Card, .field = "name" },
                .{ .type = Relic, .field = "name" },
            },
            .templates = &.{
                .{ .type = Card, .field = "rules", .slots = Card.Slots },
                .{ .type = Relic, .field = "rules", .slots = RelicSlots },
            },
        }},
    };
}

const Bound = bindings.Bound(names_with(Relic.Slots), *u32, struct {});

test "2a80d71: a core reads and renders the texts of maps in a file's fields" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: compiler.pack_testing.Fixture = try .init_files(arena, &files);
    try fixture.translate("de", &.{
        .{ "Guard", &.{"Deckung"} },
        .{ "Bell", &.{"Glocke"} },
        .{ "Heal {heal}.", &.{"Heile {heal}."} },
    });
    const linked = fixture.linked;
    const german = try kreate_testing.load_pack(arena, linked, try fixture.pack_bytes("de"));
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    var core: u32 = 0;
    var bound: Bound = undefined;
    try bound.init(&core, &.{ .linked = linked, .packs = &.{german.*} }, memory);
    // An item that the core has at run time.
    var card: CardName = .guard;
    _ = &card;
    const strike: []const u8 = bound.text(.deck, .{ .cards, .strike }, .name);
    try testing.expectEqualStrings("Strike", strike);
    try testing.expectEqualStrings("Guard", bound.text(.deck, .{ .cards, card }, .name));
    try testing.expectEqualStrings("Bell", bound.text(.deck, .{ .relics, .bell }, .name).?);
    try testing.expectEqual(null, bound.text(.deck, .{ .relics, .coin }, .name));
    try testing.expectEqualStrings("Club", bound.text(.deck, .first, .name));

    try bound.set_language(.de);
    try testing.expectEqualStrings("Deckung", bound.text(.deck, .{ .cards, card }, .name));
    try testing.expectEqualStrings("Glocke", bound.text(.deck, .{ .relics, .bell }, .name).?);
    try testing.expectEqualStrings("Strike", bound.text(.deck, .{ .cards, .strike }, .name));
    try testing.expectEqual(null, bound.text(.deck, .{ .relics, .coin }, .name));

    const texts = bound.texts();
    var rendered: texts_module.Rendered = .{};
    try texts.render(.deck, .{ .cards, card }, .rules, .{ .damage = 6 }, &rendered);
    try testing.expectEqualStrings("Block 6.", rendered.text());
    try texts.render(.deck, .{ .relics, .bell }, .rules, .{ .heal = 2 }, &rendered);
    try testing.expectEqualStrings("Heile 2.", rendered.text());
    try texts.render(.deck, .first, .rules, .{ .damage = 1 }, &rendered);
    try testing.expectEqualStrings("Club 1.", rendered.text());
}

test "2a80d71: a map's templates with other slots than the bindings' are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const linked = try kreate_testing.link(arena_state.allocator(), &files);
    _ = try bindings.Texts(names_with(Relic.Slots)).init(&.{ .linked = linked });
    const Others = bindings.Texts(names_with(struct { healing: i32 }));
    try testing.expectError(error.BindingsDiffer, Others.init(&.{ .linked = linked }));
}
