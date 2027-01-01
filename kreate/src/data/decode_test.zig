//! decode.zig's tests: a core's own types shaped like card-game's (`Card` with defaults
//! where the schema has `?T`, `u8` for `int`, fields the core doesn't need left out), keyed
//! maps into `std.EnumArray` and `Entry` slices, items, and every agreement error.

const std = @import("std");
const testing = std.testing;
const decode_module = @import("decode.zig");
const decode = decode_module.decode;
const Entry = @import("type_table.zig").Entry;
const types_max = @import("type_table.zig").types_max;
const Items = @import("items.zig").Items;
const keys_of = @import("items.zig").keys_of;
const KeyedEntry = @import("type_table.zig").KeyedEntry;
const document_module = @import("document.zig");
const schema_module = @import("schema.zig");
const Diagnostic = @import("diagnostic.zig").Diagnostic;

const Fixture = struct {
    nodes: [512]document_module.Node = undefined,
    declarations: [32]schema_module.Declaration = undefined,
    members: [128]schema_module.Member = undefined,
    types: [128]schema_module.Type = undefined,
    default_nodes: [64]document_module.Node = undefined,
    output: [4096]u8 = undefined,
    diagnostic: Diagnostic = .{},
    items: []const Items = &.{},

    fn run(fixture: *Fixture, comptime T: type, schema: []const u8, document: []const u8) !T {
        return decode(T, .{
            .document_path = "test.ziggy",
            .document = document,
            .schema_path = "test.ziggy-schema",
            .schema = schema,
            .items = fixture.items,
        }, .{
            .nodes = &fixture.nodes,
            .declarations = &fixture.declarations,
            .members = &fixture.members,
            .types = &fixture.types,
            .default_nodes = &fixture.default_nodes,
        }, &fixture.output, &fixture.diagnostic);
    }

    /// The decode's error message, or "" if it decoded.
    fn message(
        fixture: *Fixture,
        comptime T: type,
        schema: []const u8,
        document: []const u8,
    ) []const u8 {
        _ = fixture.run(T, schema, document) catch return fixture.diagnostic.message();
        return "";
    }
};

const cards_schema =
    \\$ = CardsFile
    \\struct CardsFile { cards: []Card }
    \\struct Card {
    \\    id: bytes,
    \\    cost: int,
    \\    kind: CardKind,
    \\    ops: []Op,
    \\    upgraded: ?Upgrade,
    \\    text: ?bytes,
    \\    exhaust: ?bool,
    \\    weight: ?float,
    \\}
    \\struct Upgrade { cost: ?int, ops: ?[]Op }
    \\union CardKind { attack, skill }
    \\union Op { damage: int, block: int, repeat: Repeat, discard_all }
    \\struct Repeat { times: int, ops: []Op }
;

const Op = union(enum) {
    damage: u16,
    block: u16,
    repeat: Repeat,
    discard_all,
    // A tag the schema doesn't have yet is fine: no document can hold it.
    scry: u8,
};
const Repeat = struct { times: u8, ops: []const Op };
const Card = struct {
    id: []const u8,
    cost: u8,
    kind: enum { attack, skill, power },
    ops: []const Op,
    upgraded: ?struct { cost: ?u8 = null, ops: ?[]const Op = null } = null,
    exhaust: bool = false,
    weight: f32 = 1,
};
const CardsFile = struct { cards: []const Card };

test "a core's own types: subset, defaults, narrower integers, recursive unions" {
    var fixture: Fixture = .{};
    const file = try fixture.run(CardsFile, cards_schema,
        \\.cards = [
        \\    .{ .id = "strike", .cost = 1, .kind = .attack, .ops = [.damage(6)],
        \\       .upgraded = .{ .ops = [.damage(9)] }, .text = "Hit." },
        \\    .{ .id = "flurry", .cost = 2, .kind = .skill, .exhaust = true, .weight = 2.5,
        \\       .ops = [.repeat(.{ .times = 3, .ops = [.block(1), .discard_all] })] },
        \\],
    );
    try testing.expectEqual(@as(usize, 2), file.cards.len);
    const strike = file.cards[0];
    try testing.expectEqualStrings("strike", strike.id);
    try testing.expectEqual(@as(u16, 6), strike.ops[0].damage);
    try testing.expectEqual(@as(?u8, null), strike.upgraded.?.cost);
    try testing.expectEqual(@as(u16, 9), strike.upgraded.?.ops.?[0].damage);
    try testing.expect(!strike.exhaust);
    try testing.expectEqual(@as(f32, 1), strike.weight);
    const flurry = file.cards[1];
    try testing.expect(flurry.exhaust);
    try testing.expectEqual(@as(f32, 2.5), flurry.weight);
    try testing.expectEqual(null, flurry.upgraded);
    const repeat = flurry.ops[0].repeat;
    try testing.expectEqual(@as(u8, 3), repeat.times);
    try testing.expectEqual(Op.discard_all, repeat.ops[1]);
}

test "§3.6.11: a text template decodes as its text" {
    const Rules = struct { rules: []const u8, more: ?[]const u8 };
    var fixture: Fixture = .{};
    const decoded = try fixture.run(Rules,
        \\$ = Card
        \\struct Card {
        \\    /// kreate: template Slots 8
        \\    rules: bytes,
        \\    /// kreate: template Slots
        \\    more: ?bytes,
        \\
        \\    struct Slots { damage: int }
        \\}
    ,
        \\.rules = "Deal {damage} damage."
    );
    try testing.expectEqualStrings("Deal {damage} damage.", decoded.rules);
    try testing.expectEqual(null, decoded.more);
}

const keyed_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text 16
    \\    name: bytes,
    \\    power: int,
    \\    /// kreate: item CardKind
    \\    grows_into: any,
    \\    /// kreate: item CardKind
    \\    eats: []any,
    \\}
;

const keyed_document =
    \\{
    \\    "moth": .{ .name = "Wick", .power = 1, .grows_into = .adder, .eats = [] },
    \\    "adder": .{ .name = "Adder", .power = 2, .grows_into = .adder, .eats = [.moth] },
    \\}
;

test "keyed maps into an EnumArray or Entry slices, items into enums or names" {
    var fixture: Fixture = .{};
    const CardKind = enum { moth, adder };
    const Keyed = struct { power: i32, grows_into: CardKind, eats: []const CardKind };
    const by_kind = try fixture.run(std.EnumArray(CardKind, Keyed), keyed_schema, keyed_document);
    try testing.expectEqual(@as(i32, 2), by_kind.get(.adder).power);
    try testing.expectEqual(CardKind.adder, by_kind.get(.moth).grows_into);
    try testing.expectEqual(CardKind.moth, by_kind.get(.adder).eats[0]);
    const Named = struct { name: []const u8, grows_into: []const u8 };
    const ordered = try fixture.run([]const Entry(Named), keyed_schema, keyed_document);
    try testing.expectEqualStrings("moth", ordered[0].key);
    try testing.expectEqualStrings("Adder", ordered[1].value.name);
    try testing.expectEqualStrings("adder", ordered[0].value.grows_into);
}

const CardId = enum(u16) { _ };

const gifts_schema =
    \\$ = Gifts
    \\struct Gifts {
    \\    /// kreate: enum GiftId
    \\    gifts: {:}Gift,
    \\    /// kreate: item GiftId
    \\    first: any,
    \\    struct Gift {
    \\        /// kreate: item CardKind
    \\        cards: []any,
    \\        /// kreate: item CardKind
    \\        best: any,
    \\        /// kreate: item Season
    \\        season: any,
    \\    }
    \\    /// kreate: enum
    \\    union Season { spring, autumn }
    \\}
;

const gifts_document =
    \\.gifts = {
    \\    "basket": .{ .cards = [.adder, .moth], .best = .adder, .season = .autumn },
    \\    "box": .{ .cards = [], .best = .moth, .season = .spring },
    \\},
    \\.first = .box,
;

const Gift = struct { cards: []const CardId, best: ?CardId = null, season: u8 };
const Gifts = struct { gifts: []const Entry(Gift), first: u32 };

test "§11.3.4.2: an item into its place among its enum's items, from its own map or given" {
    var fixture: Fixture = .{};
    const Fed = struct { grows_into: CardId, eats: []const u16 };
    const cards = try fixture.run([]const Entry(Fed), keyed_schema, keyed_document);
    try testing.expectEqual(1, @backingInt(cards[0].value.grows_into));
    try testing.expectEqualSlices(u16, &.{0}, cards[1].value.eats);

    var other: Fixture = .{};
    var keys: [8][]const u8 = undefined;
    other.items = &.{.{ .enum_name = "CardKind", .names = keys_of(cards, &keys) }};
    const gifts = try other.run(Gifts, gifts_schema, gifts_document);
    const basket = gifts.gifts[0].value;
    try testing.expectEqualStrings("adder", cards[@backingInt(basket.cards[0])].key);
    try testing.expectEqualStrings("moth", cards[@backingInt(basket.cards[1])].key);
    try testing.expectEqual(1, @backingInt(basket.best.?));
    try testing.expectEqual(1, basket.season);
    try testing.expectEqual(0, @backingInt(gifts.gifts[1].value.best.?));
    try testing.expectEqual(1, gifts.first);

    // A key moved in the file moves the places with it.
    const moved =
        \\{
        \\    "adder": .{ .name = "Adder", .power = 2, .grows_into = .adder, .eats = [.moth] },
        \\    "moth": .{ .name = "Wick", .power = 1, .grows_into = .adder, .eats = [] },
        \\}
    ;
    const after = try fixture.run([]const Entry(Fed), keyed_schema, moved);
    try testing.expectEqual(0, @backingInt(after[1].value.grows_into));
    try testing.expectEqualSlices(u16, &.{1}, after[0].value.eats);
}

test "an item that has no place is an error that names its field" {
    var fixture: Fixture = .{};
    const message = fixture.message(Gifts, gifts_schema, gifts_document);
    try testing.expectEqualStrings("the Zig type decode_test.CardId holds the place of an " ++
        "item of CardKind, whose items the decode isn't given", message);
    fixture.items = &.{.{ .enum_name = "CardKind", .names = &.{"moth"} }};
    try testing.expectEqualStrings(
        "the field 'cards' holds '.adder', which is no item of CardKind",
        fixture.message(Gifts, gifts_schema, gifts_document),
    );
    try testing.expectEqual(2, fixture.diagnostic.line);
    const none = ".gifts = {}, .first = .box";
    try testing.expectEqualStrings(
        "the field 'first' holds '.box', which is no item of GiftId",
        fixture.message(Gifts, gifts_schema, none),
    );
    // A core's own tags stand for no item.
    const Marked = enum(u8) { nothing = 1, _ };
    const First = struct { first: Marked };
    const taken = fixture.message(First, gifts_schema, gifts_document);
    const start = "the place 1 of '.box' is the tag 'nothing' of the Zig type ";
    try testing.expect(std.mem.startsWith(u8, taken, start));
    const Small = struct { first: u0 };
    try testing.expectEqualStrings(
        "the place 1 of '.box' is out of range for the Zig type u0",
        fixture.message(Small, gifts_schema, gifts_document),
    );
}

const events_schema =
    \\$ = Events
    \\struct Events {
    \\    /// kreate: area
    \\    first: bytes,
    \\    /// kreate: area
    \\    last: ?bytes,
    \\    title: bytes,
    \\    /// kreate: area
    \\    weights: {:}int,
    \\}
;

test "§3.6.8: an area's path into a tag of the core's enum, in a field and as a key" {
    var fixture: Fixture = .{};
    const Area = enum { ferry, @"map.glade" };
    const Events = struct {
        first: Area,
        last: ?Area,
        title: []const u8,
        weights: []const KeyedEntry(Area, u8),
    };
    const events = try fixture.run(Events, events_schema,
        \\.first = "map.glade", .last = null, .title = "x",
        \\.weights = { "map.glade": 3, "ferry": 1 },
    );
    try testing.expectEqual(Area.@"map.glade", events.first);
    try testing.expectEqual(null, events.last);
    try testing.expectEqual(2, events.weights.len);
    try testing.expectEqual(Area.@"map.glade", events.weights[0].key);
    try testing.expectEqual(1, events.weights[1].value);

    const Fields = struct { first: Area };
    const rest = ", .title = \"x\", .weights = {}";
    const type_name = "the Zig enum " ++ @typeName(Area) ++ " has no tag 'glade'";
    try testing.expectEqualStrings(
        type_name,
        fixture.message(Fields, events_schema, ".first = \"glade\"" ++ rest),
    );
    // Text that isn't marked is no path, and no other map's keys are.
    const Title = struct { title: Area };
    const message = fixture.message(Title, events_schema, ".first = \"ferry\"" ++ rest);
    try testing.expect(std.mem.endsWith(u8, message, "doesn't fit the schema's bytes"));
    const Keyed = []const KeyedEntry(enum { moth, adder }, u8);
    try testing.expectError(error.TypeMismatch, fixture.run(Keyed, keyed_schema, keyed_document));
}

/// `damage` without the payload the schema gives it.
const PlainDamage = union(enum) { damage, block: u8, repeat: Repeat, discard_all };

test "every disagreement names the Zig type and the schema's place" {
    var fixture: Fixture = .{};
    const document = ".cards = []";
    const cases = .{
        .{ struct { cards: []const struct { id: []const u8, price: u8 } }, "the Zig field " },
        .{ struct { cards: []const struct { exhaust: bool } }, "needs a default or a `?`" },
        .{ struct { cards: []const struct { cost: []const u8 } }, "doesn't fit the schema's int" },
        .{ struct { cards: []const struct { kind: enum { attack } } }, "has no case 'skill'" },
        .{
            struct { cards: []const struct { ops: []const union(enum) { damage: u16 } } },
            "has no case 'block'",
        },
        .{
            struct { cards: []const struct { ops: []const PlainDamage } },
            "has no case 'damage'",
        },
        .{ struct { cards: u8 }, "doesn't fit the schema's []Card" },
    };
    inline for (cases) |case| {
        const message = fixture.message(case[0], cards_schema, document);
        if (std.mem.indexOf(u8, message, case[1]) == null) {
            std.debug.print("expected '{s}' in: '{s}'\n", .{ case[1], message });
            return error.TestUnexpectedMessage;
        }
    }
}

test "values the Zig type can't hold, and a full output buffer" {
    var fixture: Fixture = .{};
    const Small = struct { cards: []const struct { cost: u4 } };
    const card = ".id = \"x\", .kind = .attack, .ops = []";
    try testing.expectEqualStrings(
        "20 is out of range for the Zig type u4",
        fixture.message(Small, cards_schema, ".cards = [.{ " ++ card ++ ", .cost = 20 }]"),
    );
    const CardKind = enum { moth };
    const Keyed = struct { power: i32 };
    try testing.expectEqualStrings(
        "the Zig enum decode_test.test.values the Zig type can't hold, and a full output " ++
            "buffer.CardKind has no tag 'adder'",
        fixture.message(std.EnumArray(CardKind, Keyed), keyed_schema, keyed_document),
    );
    var tiny: Fixture = .{};
    const result = decode(CardsFile, .{
        .document_path = "test.ziggy",
        .document = ".cards = [.{ " ++ card ++ ", .cost = 1 }]",
        .schema_path = "test.ziggy-schema",
        .schema = cards_schema,
    }, .{
        .nodes = &tiny.nodes,
        .declarations = &tiny.declarations,
        .members = &tiny.members,
        .types = &tiny.types,
    }, tiny.output[0..8], &tiny.diagnostic);
    try testing.expectError(error.OutputBufferFull, result);
}

test "a list or a map left out decodes to an empty one, or to the Zig default" {
    var fixture: Fixture = .{};
    const schema =
        \\$ = A
        \\struct A { list: []int, map: {:}int, given: []int, maybe: []int, optional: ?[]int }
    ;
    const A = struct {
        list: []const u16,
        map: []const Entry(u8),
        given: []const u16 = &.{ 1, 2 },
        maybe: ?[]const u16,
        optional: ?[]const u16,
    };
    const decoded = try fixture.run(A, schema, ".{}");
    try testing.expectEqual(0, decoded.list.len);
    try testing.expectEqual(0, decoded.map.len);
    try testing.expectEqualSlices(u16, &.{ 1, 2 }, decoded.given);
    try testing.expectEqual(0, decoded.maybe.?.len);
    try testing.expectEqual(null, decoded.optional);
    const Suit = enum { sun, moon };
    const B = struct { map: std.EnumArray(Suit, u8) };
    const message = fixture.message(B, "$ = B struct B { map: {:}int }", ".{}");
    try testing.expect(std.mem.startsWith(u8, message, "missing field 'map': the Zig enum "));
}

test "a `?any` item left out or null decodes to null" {
    var fixture: Fixture = .{};
    const schema =
        \\$ = A
        \\struct A {
        \\    /// kreate: item Season
        \\    first: ?any,
        \\    /// kreate: item Season
        \\    second: ?any,
        \\    /// kreate: item Season
        \\    third: ?any,
        \\    /// kreate: enum
        \\    union Season { spring, autumn }
        \\}
    ;
    const Season = enum { spring, autumn };
    const A = struct { first: ?Season, second: ?Season, third: ?Season };
    const decoded = try fixture.run(A, schema, ".first = .autumn, .second = null");
    try testing.expectEqual(Season.autumn, decoded.first.?);
    try testing.expectEqual(null, decoded.second);
    try testing.expectEqual(null, decoded.third);
    const Plain = struct { first: Season };
    const message = fixture.message(Plain, schema, ".first = .autumn");
    const wanted = "Plain.first needs a default or a `?`: the schema's A.first is optional";
    try testing.expect(std.mem.endsWith(u8, message, wanted));
}

/// A core's struct that reaches as many types as a decode allows: itself and one integer type
/// for each field, `u1` to `u255`. The tests that decode it set no branch quota of their own,
/// as a core doesn't.
const Wide = wide: {
    @setEvalBranchQuota(100_000);
    var names: [types_max - 1][]const u8 = undefined;
    var types: [types_max - 1]type = undefined;
    for (&names, &types, 1..) |*name, *T, bits| {
        name.* = std.fmt.comptimePrint("bits_{d}", .{bits});
        T.* = @Int(.unsigned, bits);
    }
    const final = names;
    break :wide @Struct(.auto, null, &final, &types, &@splat(.{}));
};

test "ea8ee8b: a core's type reaches as many types as the table holds, without a quota" {
    var schema_bytes: [16 * 1024]u8 = undefined;
    var document_bytes: [16 * 1024]u8 = undefined;
    var schema: std.Io.Writer = .fixed(&schema_bytes);
    var document: std.Io.Writer = .fixed(&document_bytes);
    try schema.writeAll("$ = Wide\nstruct Wide {\n");
    for (1..types_max) |bits| {
        try schema.print("    bits_{d}: int,\n", .{bits});
        try document.print(".bits_{d} = 1,\n", .{bits});
    }
    try schema.writeAll("}\n");
    const Large = struct {
        var nodes: [2 * types_max]document_module.Node = undefined;
        var members: [types_max]schema_module.Member = undefined;
        var types: [2 * types_max]schema_module.Type = undefined;
    };
    var fixture: Fixture = .{};
    const decoded = try decode(Wide, .{
        .document_path = "wide.ziggy",
        .document = document.buffered(),
        .schema_path = "wide.ziggy-schema",
        .schema = schema.buffered(),
    }, .{
        .nodes = &Large.nodes,
        .declarations = &fixture.declarations,
        .members = &Large.members,
        .types = &Large.types,
    }, &fixture.output, &fixture.diagnostic);
    try testing.expectEqual(1, decoded.bits_1);
    try testing.expectEqual(1, decoded.bits_255);
    try testing.expectEqual(0, decode_module.output_bytes_max_of_source(Wide, ""));
}

const defaults_schema =
    \\$ = {:}Outcome
    \\struct Outcome {
    \\    cost_gold: int = 0,
    \\    gain_gold: int = 5,
    \\    ratio: float = 0.5,
    \\    lit: bool = true,
    \\    bonus: ?int = 3,
    \\    reward: Reward = .nothing,
    \\    special: Reward = .gold(.some(2)),
    \\    union Reward { nothing, curse, gold: Amount }
    \\    union Amount { some: int }
    \\}
;

const Reward = union(enum) {
    nothing,
    curse,
    gold: union(enum) { some: i32 },
};

test "a field the document leaves out takes the schema's default" {
    const Outcome = struct {
        cost_gold: i32,
        gain_gold: u8 = 5,
        ratio: f32,
        lit: bool = true,
        bonus: ?i64,
        reward: Reward,
        special: Reward,
    };
    var fixture: Fixture = .{};
    const outcomes = try fixture.run([]const Entry(Outcome), defaults_schema,
        \\{ "a": .{}, "b": .{ .cost_gold = 10, .bonus = null, .reward = .curse, .lit = false } }
    );
    try testing.expectEqual(2, outcomes.len);
    const left_out = outcomes[0].value;
    try testing.expectEqual(0, left_out.cost_gold);
    try testing.expectEqual(5, left_out.gain_gold);
    try testing.expectEqual(0.5, left_out.ratio);
    try testing.expect(left_out.lit);
    try testing.expectEqual(3, left_out.bonus.?);
    try testing.expectEqual(Reward.nothing, left_out.reward);
    try testing.expectEqual(2, left_out.special.gold.some);
    const written = outcomes[1].value;
    try testing.expectEqual(10, written.cost_gold);
    try testing.expectEqual(null, written.bonus);
    try testing.expectEqual(Reward.curse, written.reward);
    try testing.expect(!written.lit);
}

test "a Zig field's own default must be the schema's" {
    var fixture: Fixture = .{};
    const cases = .{
        .{ struct { cost_gold: i32 = 1 }, "the Zig field decode_test", "has a default that " ++
            "differs from the schema's '0'" },
        .{ struct { ratio: f64 = 0.25 }, "", "differs from the schema's '0.5'" },
        .{ struct { lit: bool = false }, "", "differs from the schema's 'true'" },
        .{ struct { bonus: ?i64 = null }, "", "differs from the schema's '3'" },
        .{ struct { reward: Reward = .curse }, "", "differs from the schema's '.nothing'" },
        .{ struct { special: Reward = .nothing }, "", "which a decode can't compare with the " ++
            "schema's '.gold(.some(2))': give none" },
    };
    inline for (cases) |case| {
        const message = fixture.message([]const Entry(case[0]), defaults_schema, "{}");
        try testing.expect(std.mem.startsWith(u8, message, case[1]));
        try testing.expect(std.mem.endsWith(u8, message, case[2]));
    }
    const Same = struct { cost_gold: u16 = 0, ratio: f32 = 0.5, reward: Reward = .nothing };
    try testing.expectEqualStrings("", fixture.message([]const Entry(Same), defaults_schema, "{}"));
}

test "a default that the Zig type can't hold is an error at the schema" {
    var fixture: Fixture = .{};
    const schema = "$ = A struct A { big: int = 300 }";
    const message = fixture.message(struct { big: u8 }, schema, ".{}");
    try testing.expect(message.len > 0);
    try testing.expectEqualStrings("test.ziggy-schema", fixture.diagnostic.path);
}
