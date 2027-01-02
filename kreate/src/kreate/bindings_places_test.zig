//! An item's number on both sides of a core (spec §11.3.3, §11.3.4.2): a core that keeps its
//! cards by their place in the data it decodes itself with kreate_data takes the number of the
//! item that a host routine is called with as that place, so the two must agree.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const bindings = @import("bindings.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const script =
    \\extern routine add_card(card: .Card)
    \\area camp
    \\    cue deal
    \\        add_card(.hare)
    \\        add_card(.moth)
    \\        add_card(.adder)
    \\        | Dealt.
    \\    end cue
    \\end area
    \\
;

const cards_schema =
    \\$ = CardsFile
    \\
    \\struct CardsFile {
    \\    hand: int,
    \\    /// kreate: enum Card
    \\    cards: {:}Card,
    \\
    \\    struct Card { power: int, grows_into: ?bytes }
    \\}
    \\
;

const written =
    \\.hand = 3,
    \\.cards = {
    \\    "moth": .{ .power = 1 },
    \\    "adder": .{ .power = 2 },
    \\    "hare": .{ .power = 3 },
    \\},
    \\
;

/// The last key moved to the front.
const moved =
    \\.hand = 3,
    \\.cards = {
    \\    "hare": .{ .power = 3 },
    \\    "moth": .{ .power = 1 },
    \\    "adder": .{ .power = 2 },
    \\},
    \\
;

const Camp = enum { camp };

/// The bindings that `kreate bind --zig` writes of the story whose map's keys are `Card`'s.
fn names_of(comptime Card: type) bindings.Names {
    const Value = struct { power: i32, grows_into: ?[]const u8 };
    const CardsFile = struct { hand: i32, cards: std.EnumArray(Card, Value) };
    return .{
        .enums = &.{.{ .name = "Card", .type = Card }},
        .level = enum {},
        .actor = union(enum) { character: enum {}, prop: enum {} },
        .area = Camp,
        .area_settings = union(Camp) { camp },
        .event = union(enum) { moth, adder, hare },
        .functions = &.{},
        .routines = &.{.{ .path = "add_card", .parameters = &.{Card} }},
        .data_file = enum { cards },
        .data = &.{.{ .path = "cards", .type = CardsFile, .texts = &.{} }},
    };
}

/// A core's own types for the same file.
const CoreCard = struct { power: u8 };
const CoreCards = struct { cards: []const kreate_data.Entry(CoreCard) };

/// The core's cards, decoded without the story.
fn decode_cards(arena: std.mem.Allocator, document: []const u8) !CoreCards {
    var diagnostic: kreate_data.Diagnostic = .{};
    return kreate_data.decode(CoreCards, .{
        .document_path = "cards.ziggy",
        .document = document,
        .schema_path = "cards.ziggy-schema",
        .schema = cards_schema,
    }, .{
        .nodes = try arena.alloc(kreate_data.document.Node, 64),
        .declarations = try arena.alloc(kreate_data.schema.Declaration, 8),
        .members = try arena.alloc(kreate_data.schema.Member, 16),
        .types = try arena.alloc(kreate_data.schema.Type, 16),
    }, try arena.alloc(u8, 4096), &diagnostic);
}

/// Plays the story over `document` with the bindings of `Card`, and expects each dealt card's
/// number to be its key's place in the core's own decode.
fn expect_places(arena: std.mem.Allocator, comptime Card: type, document: []const u8) !void {
    const Core = struct { dealt: [4]Card = undefined, dealt_count: u32 = 0 };
    const Host = struct {
        pub fn add_card(core: *Core, card: Card) void {
            core.dealt[core.dealt_count] = card;
            core.dealt_count += 1;
        }
    };
    const Bound = bindings.Bound(names_of(Card), *Core, Host);
    const linked = try kreate_testing.link(arena, &.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "cards.ziggy", .bytes = document },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
    });
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    var core: Core = .{};
    var bound: Bound = undefined;
    try bound.init(&core, &.{ .linked = linked }, try arena.alignedAlloc(u8, alignment, bytes));
    try bound.start(.camp);
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.write_steps(&bound.story, &text.writer, &.{});
    try testing.expectEqualStrings("Dealt.\n= ran out in camp\n", text.written());

    const own = try decode_cards(arena, document);
    try testing.expectEqual(3, own.cards.len);
    try testing.expectEqual(3, core.dealt_count);
    const keys = [_][]const u8{ "hare", "moth", "adder" };
    for (core.dealt[0..core.dealt_count], keys, [_]u8{ 3, 1, 2 }) |card, key, power| {
        const place = @backingInt(card);
        try testing.expectEqualStrings(key, own.cards[place].key);
        try testing.expectEqual(power, own.cards[place].value.power);
        // What the bindings' own decode gives for it is the same card.
        try testing.expectEqual(power, bound.data(.cards).cards.get(card).power);
    }
}

test "§11.3.4.2: an item that a host routine takes is its key's place in the core's decode" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try expect_places(arena, enum { moth, adder, hare }, written);
    // The key moved, and the bindings written again.
    try expect_places(arena, enum { hare, moth, adder }, moved);
}
