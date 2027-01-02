//! Typed renders of text templates (bindings_texts.zig, spec §11.3.3), by bindings written
//! here as `kreate bind --zig` writes them: with no story and by a playing one, as the string
//! form renders them, and a story whose templates differ is refused.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");
const texts_module = @import("texts.zig");

const Entry = compiler.story_files.Entry;
const Linked = compiler.story_linked.Linked;
const Rendered = texts_module.Rendered;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: template CardText
    \\    rules: bytes,
    \\
    \\    struct CardText {
    \\        damage: int,
    \\        weight: ?float,
    \\        burns: bool,
    \\        player: bytes,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

const cards_document =
    \\{
    \\    "owl": .{ .name = "Owl", .rules = "{@em: Deal} {damage}, {weight}, {burns}, {player}." },
    \\    "fox": .{ .name = "Fox", .rules = "Summon {summons.name}." },
    \\}
    \\
;

const menu_schema =
    \\$ = Menu
    \\struct Menu {
    \\    top: Bar,
    \\    size: int,
    \\    struct Bar {
    \\        /// kreate: template Slots
    \\        gold: ?bytes,
    \\        struct Slots { amount: int }
    \\    }
    \\}
    \\
;

const files = [_]Entry{
    .{ .path = "cards.ziggy", .bytes = cards_document },
    .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
    .{ .path = "menu.ziggy", .bytes = ".top = .{ .gold = \"{amount} gold\" }, .size = 1\n" },
    .{ .path = "menu.ziggy-schema", .bytes = menu_schema },
    .{ .path = "story.krt", .bytes = "" },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"ja\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
};

const CardKind = enum { owl, fox };
const Card = struct {
    name: []const u8,
    rules: []const u8,

    const CardText = struct {
        damage: i32,
        weight: ?f32,
        burns: bool,
        player: []const u8,
        summons: ?CardKind,
    };
};
const Menu = struct {
    top: Bar,
    size: i32,

    const Bar = struct {
        gold: ?[]const u8,

        const Slots = struct { amount: i32 };
    };
};

/// The bindings, whose cards' slots are `CardText`.
fn names_with(comptime CardText: type) bindings.Names {
    return .{
        .language = enum { en, de, ja },
        .enums = &.{.{ .name = "CardKind", .type = CardKind }},
        .level = enum {},
        .actor = union(enum) { character: enum {}, prop: enum {} },
        .area = enum {},
        .area_settings = union(enum) {},
        .event = union(enum) { owl, fox },
        .functions = &.{},
        .routines = &.{},
        .data_file = enum { cards, menu },
        .data = &.{
            .{
                .path = "cards",
                .type = std.EnumArray(CardKind, Card),
                .texts = &.{.{ .type = Card, .field = "name" }},
                .templates = &.{.{ .type = Card, .field = "rules", .slots = CardText }},
            },
            .{
                .path = "menu",
                .type = Menu,
                .templates = &.{
                    .{ .type = Menu.Bar, .field = "gold", .slots = Menu.Bar.Slots },
                },
            },
        },
    };
}

const names = names_with(Card.CardText);
const Texts = bindings.Texts(names);

/// Renders both cards and the menu's gold by the bindings' names and by their paths.
fn expect_renders(texts: *const Texts, owl_expected: []const u8) !void {
    var rendered: Rendered = .{};
    var named: Rendered = .{};
    const slots: Card.CardText = .{
        .damage = 6,
        .weight = 0.5,
        .burns = true,
        .player = "Wren",
        .summons = .owl,
    };
    try texts.render(.cards, .owl, .rules, slots, &rendered);
    try testing.expectEqualStrings(owl_expected, rendered.text());
    try texts.named.render("cards.owl.rules", &.{
        .{ .name = "damage", .value = .{ .whole = 6 } },
        .{ .name = "weight", .value = .{ .decimal = 0.5 } },
        .{ .name = "burns", .value = .{ .truth = true } },
        .{ .name = "player", .value = .{ .text = "Wren" } },
    }, &named);
    try testing.expectEqualStrings(rendered.text(), named.text());
    try testing.expectEqualSlices(u8, "", rendered.spans()[0].style);
    try testing.expectEqual(4, rendered.spans()[0].end);
    // The entry may be one that the core has at run time.
    var card: CardKind = .fox;
    _ = &card;
    try texts.render(.cards, card, .rules, slots, &rendered);
    try testing.expectEqualStrings("Summon Owl.", rendered.text());
    var alone = slots;
    alone.summons = null;
    const failure = texts.render(.cards, card, .rules, alone, &rendered);
    try testing.expectError(error.SlotNull, failure);
    try testing.expectEqualStrings("summons", rendered.slot);
    try texts.render(.menu, .top, .gold, .{ .amount = -3 }, &rendered);
    try testing.expectEqualStrings("-3 gold", rendered.text());
}

test "a core renders the templates typed, with no story and by a playing one's texts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &files);
    const shown = "Deal 6, 0.5, true, Wren.";
    const texts: Texts = try .init(&.{ .linked = linked });
    try expect_renders(&texts, shown);

    const Bound = bindings.Bound(names, *u32, struct {});
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    var core: u32 = 0;
    var bound: Bound = undefined;
    try bound.init(&core, &.{ .linked = linked }, try arena.alignedAlloc(u8, alignment, bytes));
    const own = bound.texts();
    try expect_renders(&own, shown);
}

test "typed texts in a language of the bindings, and of the source's again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: compiler.pack_testing.Fixture = try .init_files(arena, &files);
    try fixture.translate("de", &.{
        .{ "Owl", &.{"Eule"} },
        .{ "Summon {summons.name}.", &.{"Ruft {summons.name}."} },
    });
    const linked = fixture.linked;
    const german = try kreate_testing.load_pack(arena, linked, try fixture.pack_bytes("de"));
    var texts: Texts = try .init(&.{ .linked = linked, .packs = &.{german.*} });
    const slots: Card.CardText = .{
        .damage = 6,
        .weight = null,
        .burns = true,
        .player = "Wren",
        .summons = .owl,
    };
    var rendered: Rendered = .{};
    try texts.set_language(.de);
    try texts.render(.cards, .fox, .rules, slots, &rendered);
    try testing.expectEqualStrings("Ruft Eule.", rendered.text());
    try texts.set_language(.en);
    try texts.render(.cards, .fox, .rules, slots, &rendered);
    try testing.expectEqualStrings("Summon Owl.", rendered.text());
    try testing.expectError(error.PackMissing, texts.set_language(.ja));

    // A language that the bundle lacks, or has of another story, leaves the texts as they are.
    try texts.set_language(.de);
    try testing.expectError(error.PackMissing, texts.set_language(.ja));
    var other: bindings.Texts(names) = try .init(&.{
        .linked = try kreate_testing.link(arena, &(files ++ .{
            Entry{ .path = "more.krt", .bytes = "var more = 1\n" },
        })),
        .packs = &.{german.*},
    });
    try testing.expectError(error.PackOfAnotherStory, other.set_language(.de));
    try texts.render(.cards, .fox, .rules, slots, &rendered);
    try testing.expectEqualStrings("Ruft Eule.", rendered.text());
}

test "a story whose template has other slots than the bindings is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // A slot renamed, dropped, added, and one of another type.
    const others = .{
        struct { harm: i32, weight: ?f32, burns: bool, player: []const u8, summons: ?CardKind },
        struct { weight: ?f32, burns: bool, player: []const u8, summons: ?CardKind },
        struct {
            damage: i32,
            draws: i32,
            weight: ?f32,
            burns: bool,
            player: []const u8,
            summons: ?CardKind,
        },
        struct { damage: i32, weight: f32, burns: bool, player: []const u8, summons: ?CardKind },
        struct { damage: i32, weight: ?f32, burns: i32, player: []const u8, summons: ?CardKind },
    };
    const linked = try kreate_testing.link(arena, &files);
    inline for (others) |CardText| {
        const own = comptime names_with(CardText);
        const made = bindings.Texts(own).init(&.{ .linked = linked });
        try testing.expectError(error.BindingsDiffer, made);
        const Bound = bindings.Bound(own, *u32, struct {});
        try testing.expectError(error.BindingsDiffer, Bound.memory_bytes(linked));
        var core: u32 = 0;
        var bound: Bound = undefined;
        const memory = try arena.alignedAlloc(u8, alignment, 4 * 1024 * 1024);
        const bound_made = bound.init(&core, &.{ .linked = linked }, memory);
        try testing.expectError(error.BindingsDiffer, bound_made);
        try testing.expectEqualStrings("cards.ziggy-schema", bound.diagnostic.path);
    }

    // A field that is a text now, and a file that is gone.
    var changed = files;
    const end = comptime std.mem.indexOf(u8, cards_schema, "\n    struct").?;
    const short = cards_schema[0..end] ++ "}\n";
    changed[1].bytes = try std.mem.replaceOwned(u8, arena, short, "template CardText", "text");
    const plain = try kreate_testing.link(arena, &changed);
    try testing.expectError(error.BindingsDiffer, Texts.init(&.{ .linked = plain }));
    const gone = try kreate_testing.link(arena, files[2..]);
    try testing.expectError(error.BindingsDiffer, Texts.init(&.{ .linked = gone }));
}
