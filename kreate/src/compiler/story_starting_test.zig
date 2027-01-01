//! Starting values on the shipped data (story_starting.zig), through the runtime's evaluator:
//! each operator and built-in a starting value may use, functions, data, and the limits.

const std = @import("std");
const story_files = @import("story_files.zig");
const story_tree_test = @import("story_tree_test.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_values = story_testing.expect_values;

test "literals and operators" {
    try expect_values(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove, .mace = 5
        \\var a = 7 / 2 + 1
        \\var b = 1.5 * 2
        \\var c = "coins: " + 7
        \\var d = 2 < 3 and not false
        \\var e = .Spice - [.clove]
        \\var f = [.saffron] + 1
        \\var g = .mace has [.mace] or false
        \\var h = -2.25
        \\
        },
    },
        \\a 4
        \\b 3
        \\c "coins: 7"
        \\d true
        \\e [saffron, mace]
        \\f [clove]
        \\g true
        \\h -2.25
        \\
    );
}

test "the built-ins a starting value may use" {
    try expect_values(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove, .mace = 5
        \\var a = @min(3, 2) + @max(1, 4)
        \\var b = @max(1, 2.5)
        \\var c = @mod(-7, 3)
        \\var d = @int(-2.75) + @int(3)
        \\var e = @floor(-2.5) + @float(1)
        \\var f = @count(.Spice)
        \\var g = @lowest(.Spice) + @highest(.Spice)
        \\var h = @range(.Spice, 2, 5)
        \\var i = @value(.mace)
        \\var j = @item(.Spice, 2) + @item(.Spice, 3)
        \\var k = @lowest([])
        \\
        },
    },
        \\a 6
        \\b 2.5
        \\c 2
        \\d 1
        \\e -2
        \\f 3
        \\g [saffron, mace]
        \\h [clove, mace]
        \\i 5
        \\j [clove]
        \\k []
        \\
    );
}

test "functions: values, tables, parameters, recursion and text lines" {
    try expect_values(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove
        \\function days = 3
        \\function price(spice)
        \\    if spice == .saffron: 5
        \\    else if spice == .clove: 2
        \\    else: 0
        \\end function
        \\function triangle(n)
        \\    if n <= 0: 0
        \\    else: n + triangle(n - 1)
        \\end function
        \\function both(x, y) = x * 10 + y
        \\function line(n) = | Day {n}{if n > 1: s / } of {@plural(n): one coin / {n} coins}.
        \\var a = price(.clove) * days
        \\var b = triangle(10)
        \\var c = both(1, 2)
        \\var d = line(1)
        \\var e = line(3)
        \\character mara
        \\    | Mara
        \\    var trust = price(.saffron)
        \\end character
        \\
        },
    },
        \\a 6
        \\b 55
        \\c 12
        \\d "Day 1 of one coin."
        \\e "Day 3s of 3 coins."
        \\trust 5
        \\
    );
}

const market_schema =
    \\$ = Market
    \\
    \\struct Market {
    \\    start_coins: int,
    \\    tax: float,
    \\    open: bool,
    \\    name: bytes,
    \\    /// kreate: enum Spice
    \\    spices: {:}Spice,
    \\    days: []int,
    \\
    \\    struct Spice {
    \\        base_price: int,
    \\        /// kreate: plural
    \\        plural: []bytes,
    \\        /// kreate: item Spice
    \\        rival: any,
    \\        rarity: Rarity,
    \\    }
    \\
    \\    /// kreate: enum
    \\    union Rarity { common, rare }
    \\}
;

const market =
    \\.{
    \\    .start_coins = 7,
    \\    .tax = 0.25,
    \\    .open = true,
    \\    .name = "Saff\u00f6n",
    \\    .spices = {
    \\        "saffron": .{ .base_price = 9, .plural = ["saffron", "saffrons"], .rival = .clove,
    \\            .rarity = .rare },
    \\        "clove": .{ .base_price = 2, .plural = ["clove", "cloves"], .rival = .saffron,
    \\            .rarity = .common },
    \\    },
    \\    .days = [3, 5, 8],
    \\}
;

test "data: fields, entries, items, @field, @count and @plural_of" {
    try expect_values(&.{
        .{ .path = "market.ziggy", .bytes = market },
        .{ .path = "market.ziggy-schema", .bytes = market_schema },
        .{ .path = "story.krt", .bytes =
        \\function price(spice: .Spice) = spice.base_price
        \\function name_of(spice) = @field(market.spices, spice, "plural")
        \\var a = market.start_coins + market.tax
        \\var b = market.open
        \\var c = market.name
        \\var d = .saffron.base_price + price(.clove)
        \\var e = market.spices.clove.rival
        \\var f = .clove.rival.base_price
        \\var g = .saffron.rarity
        \\var h = @field(market.days, 2) + @count(market.days) + @count(market.spices)
        \\var i = @plural_of(2, name_of(.clove)) + " and " + @plural_of(1, .saffron.plural)
        \\var j = market.spices
        \\
        },
    },
        \\a 7.25
        \\b true
        \\c "Saffön"
        \\d 11
        \\e [saffron]
        \\f 9
        \\g [rare]
        \\h 13
        \\i "cloves and saffron"
        \\j data market
        \\
    );
}

test "a list or a map that a struct leaves out is an empty one" {
    try expect_values(&.{
        .{ .path = "deck.ziggy", .bytes = "{ \"wick\": .{}, \"moth\": .{ .costs = [4] } }" },
        .{ .path = "deck.ziggy-schema", .bytes =
        \\/// kreate: enum Card
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    costs: []int,
        \\    names: {:}bytes,
        \\    /// kreate: item Card
        \\    eats: []any,
        \\    maybe: ?[]int,
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\function costs_of(card: .Card) = @count(card.costs)
        \\function cost(n) = @field(deck.wick.costs, n)
        \\var a = @count(deck.wick.costs) + @count(@field(deck.wick, "names"))
        \\var b = costs_of(.wick) + costs_of(.moth)
        \\var c = .wick.eats
        \\var d = cost(0)
        \\var e = @count(deck.wick.maybe)
        \\var g = deck.wick.maybe
        \\var f = deck.wick.names
        \\
        },
    },
        \\a 0
        \\b 1
        \\c []
        \\d error DataMissing
        \\e error DataNull
        \\g error DataNull
        \\f data deck
        \\
    );
}

test "a `?any` item that is left out or null is the empty set" {
    try expect_values(&.{
        .{ .path = "deck.ziggy", .bytes =
        \\{
        \\    "wick": .{},
        \\    "moth": .{ .grows_into = .wick },
        \\    "owl": .{ .grows_into = null },
        \\}
        },
        .{ .path = "deck.ziggy-schema", .bytes =
        \\/// kreate: enum Card
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    /// kreate: item Card
        \\    grows_into: ?any,
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\var a = deck.wick.grows_into
        \\var b = .owl.grows_into
        \\var c = .moth.grows_into
        \\var d = @count(@field(deck.owl, "grows_into")) + @count(.moth.grows_into)
        \\var e = .wick.grows_into == .wick
        \\
        },
    },
        \\a []
        \\b []
        \\c [wick]
        \\d 1
        \\e false
        \\
    );
}

test "a field with a default that a struct leaves out reads as its default" {
    try expect_values(&.{
        .{ .path = "deck.ziggy", .bytes =
        \\{
        \\    "wick": .{},
        \\    "moth": .{ .cost = 4, .ratio = 2, .lit = false, .bonus = null, .grows_into = .moth },
        \\}
        },
        .{ .path = "deck.ziggy-schema", .bytes =
        \\/// kreate: enum Card
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    cost: int = 0,
        \\    ratio: float = 0.5,
        \\    lit: bool = true,
        \\    bonus: ?int = 3,
        \\    gone: ?int = null,
        \\    /// kreate: item Card
        \\    grows_into: ?any = .wick,
        \\    rarity: Rarity = .common,
        \\
        \\    /// kreate: enum
        \\    union Rarity { common, rare }
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\function cost_of(card: .Card) = card.cost
        \\var a = deck.wick.cost + cost_of(.moth)
        \\var b = deck.wick.ratio + .moth.ratio
        \\var c = .wick.lit and not .moth.lit
        \\var d = .wick.bonus
        \\var e = .moth.bonus
        \\var f = .wick.gone
        \\var g = [.wick.grows_into, .moth.grows_into]
        \\var h = @field(deck.wick, "rarity") == .common
        \\
        },
    },
        \\a 4
        \\b 2.5
        \\c true
        \\d 3
        \\e error DataNull
        \\f error DataNull
        \\g [wick, moth]
        \\h true
        \\
    );
}

test "a run-time error a starting value meets is its value here" {
    try expect_values(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove
        \\function same(value) = value
        \\function forever(n) = forever(n + 1)
        \\function deep(n)
        \\    if n > 0: deep(n - 1) + 1
        \\    else: 0
        \\end function
        \\function fib(n)
        \\    if n < 2: n
        \\    else: fib(n - 1) + fib(n - 2)
        \\end function
        \\function piece = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        \\function part = piece + piece + piece + piece
        \\function whole_text = part + part + part + part
        \\var a = 1 / (1 - 1)
        \\var b = @mod(1, 1 - 1)
        \\var c = @value(.Spice)
        \\var d = 1 + same(true)
        \\var e = deep(31)
        \\var f = deep(32)
        \\var g = forever(0)
        \\var h = whole_text
        \\var j = fib(10) + fib(30)
        \\var i = @int(3000000000.5)
        \\
        },
    },
        \\a error DivisionByZero
        \\b error ModulusNotPositive
        \\c error NotOneItem
        \\d error TypeMismatch
        \\e 31
        \\f error DepthLimit
        \\g error DepthLimit
        \\h error TextTooLong
        \\j error StepLimit
        \\i error OutOfRange
        \\
    );
}

test "every sample story's shipped starting values are its golden dump" {
    try story_tree_test.expect_golden_dumps("values", story_testing.values_text);
}
