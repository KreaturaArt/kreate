//! Paths into data (story_paths.zig): each step and each error, through the whole link.

const std = @import("std");
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    power: int,
    \\    deck: []int,
    \\    /// kreate: item CardKind
    \\    grows_into: any,
    \\    payload: any,
    \\    /// kreate: character
    \\    voice: ?bytes,
    \\    rarity: Rarity,
    \\    /// kreate: template Slots
    \\    rules: ?bytes,
    \\
    \\    struct Slots { damage: int }
    \\    union Rarity { common, rare }
    \\}
;

const cards =
    \\{
    \\    "moth": .{ .power = 1, .deck = [1], .grows_into = .adder, .payload = 1, .voice = null,
    \\        .rarity = .common },
    \\    "adder": .{ .power = 2, .deck = [], .grows_into = .adder, .payload = 2, .voice = null,
    \\        .rarity = .rare },
    \\}
;

const outcomes_schema =
    \\$ = {:}Outcome
    \\
    \\struct Outcome {
    \\    cost: int,
    \\    /// kreate: item CardKind
    \\    card: any,
    \\}
;

const game_schema =
    \\$ = Game
    \\
    \\struct Game {
    \\    /// kreate: enum
    \\    union Moment { begins, ends }
    \\}
;

fn data_entries(comptime script: []const u8) [7]Entry {
    return .{
        .{ .path = "cards.ziggy", .bytes = cards },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "outcomes.ziggy", .bytes = "{ \"pay_toll\": .{ .cost = 3, .card = .moth } }\n" },
        .{ .path = "outcomes.ziggy-schema", .bytes = outcomes_schema },
        .{ .path = "room.krt", .bytes = "enum Room: .kitchen\n" },
        .{ .path = "story.krt", .bytes = script },
    };
}

test "a path steps into fields, map entries and the entries of items" {
    try expect_diagnostics(&data_entries(
        \\var a = cards.moth.power + cards.moth.grows_into.power
        \\var b = [cards.moth.grows_into] + .moth
        \\var c = @count(.CardKind.adder.deck) + .moth.power + outcomes.pay_toll.card.power
        \\function strength(kind: .CardKind) = kind.power
        \\
    ), "");
}

test "a field or key that isn't there, and a step into an array or a scalar" {
    try expect_diagnostics(&data_entries(
        \\var a = cards.mothh.power
        \\var b = cards.moth.powr
        \\var c = cards.moth.deck.first
        \\var d = cards.moth.power.x
        \\var e = outcomes.pay_tol.cost
        \\function strength(kind: .CardKind) = kind.powr
        \\
    ),
        \\story.krt:1:9: 'cards' has no entry 'mothh'
        \\story.krt:1:9: note: did you mean 'moth'?
        \\story.krt:2:9: 'powr' is not a field of 'Card'
        \\story.krt:2:9: note: did you mean 'power'?
        \\story.krt:3:9: 'deck' is an array: '@field' reads its elements by number
        \\story.krt:4:9: 'power' has no fields, so no 'x'
        \\story.krt:5:9: 'outcomes' has no entry 'pay_tol'
        \\story.krt:5:9: note: did you mean 'pay_toll'?
        \\story.krt:6:38: 'powr' is not a field of 'Card'
        \\story.krt:6:38: note: did you mean 'power'?
        \\
    );
}

test "what a path can't reach: any, a path for the host, an unmarked union's case" {
    try expect_diagnostics(&data_entries(
        \\var a = cards.moth.payload
        \\var b = cards.moth.voice
        \\var c = cards.moth.rarity
        \\var d = cards.moth.rarity.x
        \\var e = cards.moth.rules
        \\function rules(kind: .CardKind) = kind.rules
        \\
    ),
        \\story.krt:1:9: 'payload' is 'any', which only 'kreate: item' makes readable
        \\story.krt:2:9: 'voice' is a path for the host, not a value
        \\story.krt:3:9: 'rarity' is a case of an unmarked union, not a value
        \\story.krt:4:9: 'rarity' is a case of an unmarked union, not a value
        \\story.krt:5:9: 'rules' is a text template, which the host renders, not a value
        \\story.krt:6:35: 'rules' is a text template, which the host renders, not a value
        \\
    );
}

test "only an item of a keyed map's enum has an entry to step into" {
    try expect_diagnostics(&data_entries(
        \\var a = .kitchen.power
        \\var b = .begins.x
        \\function f(r: .Room) = r.x
        \\
    ),
        \\story.krt:1:9: '.kitchen' is an item of 'Room', an enum without entries
        \\story.krt:2:9: '.begins' is an item of 'Moment', an enum without entries
        \\story.krt:3:24: 'r' holds an item of 'Room', an enum without entries
        \\
    );
}

test "a variable's steps follow its type: an item's entry, or a data value" {
    try expect_diagnostics(&data_entries(
        \\var kind = .moth
        \\var room = .kitchen
        \\var card = cards.adder
        \\var count = 1
        \\var name = "moth"
        \\function f() = kind.power + kind.grows_into.power + card.power + card.deck
        \\function g() = kind.powr + room.x + count.x + name.size + card.powr
        \\
    ),
        \\story.krt:7:16: 'powr' is not a field of 'Card'
        \\story.krt:7:16: note: did you mean 'power'?
        \\story.krt:7:28: 'room' holds an item of 'Room', an enum without entries
        \\story.krt:7:37: 'count' has no fields, so no 'x'
        \\story.krt:7:47: 'name' has no fields, so no 'size'
        \\story.krt:7:59: 'powr' is not a field of 'Card'
        \\story.krt:7:59: note: did you mean 'power'?
        \\
    );
}
