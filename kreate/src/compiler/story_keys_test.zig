//! `@field`'s keys and typed arguments (story_keys.zig), through the whole link.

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
    \\    rarity: Rarity,
    \\    payload: any,
    \\    /// kreate: area
    \\    spot: ?bytes,
    \\    /// kreate: item CardKind
    \\    eats: []any,
    \\    /// kreate: template Slots
    \\    rules: ?bytes,
    \\
    \\    struct Slots { damage: int }
    \\
    \\    union Rarity { common, rare }
    \\}
;

const cards =
    \\{
    \\    "moth": .{ .power = 1, .deck = [1, 2], .rarity = .common, .payload = 1, .spot = null,
    \\        .eats = [.adder] },
    \\    "adder": .{ .power = 2, .deck = [], .rarity = .rare, .payload = 2, .spot = null,
    \\        .eats = [] },
    \\}
;

const prices_schema =
    \\$ = Prices
    \\
    \\struct Prices {
    \\    kitchen: int,
    \\    hall: int,
    \\    seasons: {:}int,
    \\}
;

const prices =
    \\.{ .kitchen = 3, .hall = 4, .seasons = { "spring": 1 } }
;

fn data_entries(comptime script: []const u8) [6]Entry {
    return .{
        .{ .path = "cards.ziggy", .bytes = cards },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
        .{ .path = "prices.ziggy", .bytes = prices },
        .{ .path = "prices.ziggy-schema", .bytes = prices_schema },
        .{ .path = "room.krt", .bytes = "enum Room: .kitchen, .hall\nenum Spot: .yard, .cellar\n" },
        .{ .path = "story.krt", .bytes = script },
    };
}

test "literal keys step into fields, entries and elements" {
    try expect_diagnostics(&data_entries(
        \\var a = @field(cards, "moth", "power") + @field(cards.moth.deck, 1)
        \\var b = @field(cards, .adder, "power") + @field(.moth, "deck", 0)
        \\var c = @field(prices, "seasons", "spring") + @field(cards.moth.deck, 0)
        \\
    ), "");
}

test "a literal key the data lacks" {
    try expect_diagnostics(&data_entries(
        \\var a = @field(cards, "mothh")
        \\var b = @field(cards.moth, "powr")
        \\var c = @field(cards.moth.deck, "first")
        \\var d = @field(cards.moth, 0)
        \\var e = @field(cards.moth.deck, 2) + @field(cards.moth.deck, -1)
        \\var f = @field(cards.moth.power, "x")
        \\var g = @field(prices, "seasons", "winter")
        \\
    ),
        \\story.krt:1:23: 'cards' has no entry 'mothh'
        \\story.krt:1:23: note: did you mean 'moth'?
        \\story.krt:2:28: 'powr' is not a field of 'Card'
        \\story.krt:2:28: note: did you mean 'power'?
        \\story.krt:3:33: 'deck' is an array: '@field' reads its elements by number
        \\story.krt:4:28: 'moth' isn't an array: '@field' reads its fields and entries by name
        \\story.krt:5:33: 'deck' has 2 elements, none at 2
        \\story.krt:5:62: 'deck' has 2 elements, none at -1
        \\story.krt:6:34: 'power' has no fields, so no 'x'
        \\story.krt:7:35: 'seasons' has no entry 'winter'
        \\
    );
}

test "a literal key that reaches what is no value" {
    try expect_diagnostics(&data_entries(
        \\var a = @field(cards.moth, "payload")
        \\var b = @field(cards, .moth, "spot")
        \\var c = @field(cards.moth, "rarity")
        \\var d = @field(cards.moth, "rarity", "x")
        \\var e = @field(cards.moth, "rules")
        \\function maybe(key: text) = @field(cards.moth, key)
        \\
    ),
        \\story.krt:1:28: 'payload' is 'any', which only 'kreate: item' makes readable
        \\story.krt:2:30: 'spot' is a path for the host, not a value
        \\story.krt:3:28: 'rarity' is a case of an unmarked union, not a value
        \\story.krt:4:28: 'rarity' is a case of an unmarked union, not a value
        \\story.krt:5:28: 'rules' is a text template, which the host renders, not a value
        \\
    );
}

test "a list of items is a set" {
    try expect_diagnostics(&data_entries(
        \\var a = cards.moth.eats has .moth and @count(cards.moth.eats) == 1
        \\var b = @field(cards.moth, "eats", 0)
        \\var c = cards.moth.eats.power
        \\function said(t: text) = t
        \\var d = said(.moth.eats)
        \\var e = @field(cards.moth.eats, "power")
        \\
    ),
        \\story.krt:3:9: 'eats' is a set of items, not one item
        \\story.krt:2:36: 'eats' isn't an array: '@field' reads its fields and entries by name
        \\story.krt:5:14: 'moth.eats' holds an item of 'CardKind', not a text, the type of 't'
        \\
    );
}

test "an enum key is proven, left to the run, or walked on" {
    try expect_diagnostics(&data_entries(
        \\function cost(room: .Room) = @field(prices, room)
        \\function maybe(spot: .Spot) = @field(prices, spot)
        \\function power(kind: .CardKind) = @field(cards, kind, "power")
        \\function wrong(room: .Room) = @field(prices, room, "x")
        \\function season(room: .Room) = @field(prices, "seasons", room)
        \\
    ),
        \\story.krt:4:52: 'room' has no fields, so no 'x'
        \\
    );
}

test "a key that only the run knows leads to what every entry, element or field is" {
    try expect_diagnostics(&data_entries(
        \\function power(kind) = @field(cards, kind, "power")
        \\function wrong(kind) = @field(cards, kind, "powr")
        \\function rarity(kind) = @field(cards, kind, "rarity")
        \\function card(n) = @field(cards.moth.deck, n, "x")
        \\function price(place) = @field(prices, "seasons", place, "x")
        \\function eaten(n) = @field(cards.moth.eats, n, "power")
        \\function any(value, key) = @field(value, key, "powr")
        \\
    ),
        \\story.krt:2:44: 'powr' is not a field of 'Card'
        \\story.krt:2:44: note: did you mean 'power'?
        \\story.krt:3:45: 'rarity' is a case of an unmarked union, not a value
        \\story.krt:4:47: 'n' has no fields, so no 'x'
        \\story.krt:5:58: 'place' has no fields, so no 'x'
        \\
    );
    try expect_diagnostics(&.{
        .{ .path = "rooms.ziggy", .bytes =
        \\.{ .hall = .{ .name = "Hall" }, .yard = .{ .name = "Yard" }, .mixed = .{} }
        },
        .{ .path = "rooms.ziggy-schema", .bytes =
        \\$ = Rooms
        \\
        \\struct Rooms {
        \\    hall: Room,
        \\    yard: Room,
        \\    mixed: Mixed,
        \\}
        \\
        \\struct Room { name: bytes }
        \\
        \\struct Mixed { hall: ?Room, lit: ?bool }
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\function name_of(room) = @field(rooms, room, "nam")
        \\function mixed(room) = @field(rooms.mixed, room, "nam")
        \\
        },
    }, "");
    try expect_diagnostics(&.{
        .{ .path = "rooms.ziggy", .bytes =
        \\.{ .hall = .{ .name = "Hall" }, .yard = .{ .name = "Yard" } }
        },
        .{ .path = "rooms.ziggy-schema", .bytes =
        \\$ = Rooms
        \\
        \\struct Rooms { hall: Room, yard: Room }
        \\
        \\struct Room { name: bytes }
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\function name_of(room) = @field(rooms, room, "nam")
        \\
        },
    }, "story.krt:1:46: 'nam' is not a field of 'Room'\n" ++
        "story.krt:1:46: note: did you mean 'name'?\n");
}

test "§4.5.8: a literal passed to a parameter with a range is in it" {
    try expect_diagnostics(&data_entries(
        \\var hp = 5
        \\function part(n: int(1, 999)) = n
        \\extern routine lose_hp(amount: int(1, 999))
        \\function known = part(1) + part(999) + part(hp) + part(0 - 1)
        \\function under = part(0) + part(-25)
        \\area a
        \\    cue c
        \\        lose_hp(1000)
        \\        | {part(70000)}
        \\    end cue
        \\end area
        \\
    ),
        \\story.krt:5:18: the value for 'n' is 0, not from 1 to 999
        \\story.krt:5:28: the value for 'n' is -25, not from 1 to 999
        \\story.krt:9:12: the value for 'n' is 70000, not from 1 to 999
        \\story.krt:8:9: the value for 'amount' is 1000, not from 1 to 999
        \\
    );
}

test "a value passed to a parameter typed int, float, bool or text is of that type" {
    try expect_diagnostics(&data_entries(
        \\function whole(n: int) = n
        \\function part(x: float) = x
        \\function sure(yes: bool) = yes
        \\function said(t: text) = t
        \\function spot() = .yard
        \\function open(untyped) = whole(untyped)
        \\var a = whole(1) + whole(whole(2)) + open(3) + whole(@field(cards, "moth", "power"))
        \\var h = whole(.moth.power) + said(.moth.power)
        \\var b = part(1.5) + part(@float(1))
        \\var c = said("x" + 1)
        \\var d = sure(1 < 2)
        \\var e = whole(1.5) + part(1)
        \\var f = sure("yes")
        \\var g = said(whole(1)) + said(spot()) + said(true)
        \\
    ),
        \\story.krt:8:35: 'moth.power' holds a whole number, not a text, the type of 't'
        \\story.krt:12:9: the value for 'n' is a decimal, not a whole number
        \\story.krt:12:22: the value for 'x' is a whole number, not a decimal
        \\story.krt:13:9: the value for 'yes' is a text, not a truth value
        \\story.krt:14:14: 'whole' gives a whole number, not a text, the type of 't'
        \\story.krt:14:31: 'spot' gives an item of 'Spot', not a text, the type of 't'
        \\story.krt:14:41: the value for 't' is a truth value, not a text
        \\
    );
}

test "a value passed to a typed parameter holds an item of its enum" {
    try expect_diagnostics(&data_entries(
        \\function n() = 2
        \\function spot() = .yard
        \\function strength(kind: .CardKind) = 1
        \\function where(room: .Room) = 2
        \\function twice(kind: .CardKind) = strength(kind) + strength(.moth)
        \\var a = strength(n()) + strength(3) + where(spot()) + where(strength(.adder))
        \\var b = where(.kitchen + .hall) + where(@field(cards, "moth", "power"))
        \\
    ),
        \\story.krt:6:18: 'n' gives a whole number, not an item of 'CardKind', the type of 'kind'
        \\story.krt:6:25: the value for 'kind' is a whole number, not an item of 'CardKind'
        \\story.krt:6:45: 'spot' gives an item of 'Spot', not of 'Room', the type of 'room'
        \\story.krt:6:61: 'strength' gives a whole number, not an item of 'Room', the type of 'room'
        \\story.krt:7:35: the value for 'room' is a whole number, not an item of 'Room'
        \\
    );
}
