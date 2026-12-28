//! The types of variables and functions (story_types.zig): from literals, items, sets, data,
//! calls, built-ins and operators.

const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_types = story_testing.expect_types;

test "literals, items, sets and operators give their types" {
    try expect_types(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove
        \\enum Mood: .calm
        \\var a = 1
        \\var b = 1.5
        \\var f = true
        \\var h = .saffron
        \\var i = .Spice - [.clove]
        \\var j = [.calm, .clove]
        \\var k = []
        \\area pier
        \\    var c = a + b
        \\    var d = a * 2
        \\    var e = "x" + a
        \\    var g = a < 2 and f
        \\    var l = h + 1
        \\    var m = -b
        \\    var n = not f
        \\    var o = .saffron has i
        \\    var p = pier.look or n
        \\    var q = c
        \\    cue look
        \\        | Look.
        \\    end cue
        \\end area
        \\
        },
    },
        \\a whole
        \\b decimal
        \\f truth
        \\h set Spice
        \\i set Spice
        \\j set
        \\k set
        \\c decimal
        \\d whole
        \\e text
        \\g truth
        \\l set Spice
        \\m decimal
        \\n truth
        \\o truth
        \\p truth
        \\q decimal
        \\
    );
}

test "functions give their value's type, or their table's when the arms agree" {
    try expect_types(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove
        \\function days = 3
        \\function line = | Day {days}.
        \\function price(spice)
        \\    if spice == .saffron: 3
        \\    else: 2
        \\end function
        \\function odd(n)
        \\    if n > 0: 1
        \\    else: "none"
        \\end function
        \\function triangle(n)
        \\    if n <= 0: 0
        \\    else: n + triangle(n - 1)
        \\end function
        \\function pick(spice: .Spice) = spice
        \\function either(spice: .Spice) = spice + @random_item(.Spice)
        \\var a = price(.clove) * days
        \\var b = odd(1)
        \\var c = triangle(3)
        \\var d = pick(.clove)
        \\var e = line
        \\
        },
    },
        \\days whole
        \\line text
        \\price whole
        \\odd unknown
        \\triangle unknown
        \\pick set Spice
        \\either set Spice
        \\a whole
        \\b unknown
        \\c unknown
        \\d set Spice
        \\e text
        \\
    );
}

test "built-ins give their types (§7)" {
    try expect_types(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove
        \\function a = @min(1, 2)
        \\function b = @max(1, 2.5)
        \\function c = @mod(7, 2) + @int(1.5) + @count(.Spice) + @value(.clove)
        \\function d = @floor(1.5) + @float(1)
        \\function e = @lowest(.Spice)
        \\function f = @item(.Spice, 1)
        \\function g = @range(.Spice, 1, 2)
        \\function h = @turns() + @choice_count() + @random(1, 6)
        \\function i = @times(pier) + @picks_since(pier)
        \\area pier
        \\    cue look
        \\        | Look.
        \\    end cue
        \\end area
        \\
        },
    },
        \\a whole
        \\b decimal
        \\c whole
        \\d decimal
        \\e set Spice
        \\f set Spice
        \\g set Spice
        \\h whole
        \\i whole
        \\
    );
}

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    power: int,
    \\    weight: float,
    \\    rare: bool,
    \\    name: bytes,
    \\    /// kreate: plural
    \\    plural: []bytes,
    \\    deck: []int,
    \\    /// kreate: item CardKind
    \\    grows_into: any,
    \\    kind: Kind,
    \\
    \\    /// kreate: enum
    \\    union Kind { beast, spell }
    \\}
;

const cards =
    \\{
    \\    "moth": .{ .power = 1, .weight = 0.5, .rare = false, .name = "Moth",
    \\        .plural = ["moth", "moths"], .deck = [], .grows_into = .moth, .kind = .beast },
    \\}
;

test "data gives its schema's types" {
    try expect_types(&.{
        .{ .path = "cards.ziggy", .bytes = cards },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
        .{ .path = "story.krt", .bytes =
        \\function a = cards.moth.power
        \\function b = .moth.weight
        \\function c = cards.moth.rare
        \\function d = cards.moth.name
        \\function e = cards.moth.plural
        \\function f = cards.moth.deck
        \\function g = cards.moth.grows_into
        \\function h = cards.moth.kind
        \\function i = cards.moth
        \\function j = cards
        \\function k(card: .CardKind) = card.power
        \\
        },
    },
        \\a whole
        \\b decimal
        \\c truth
        \\d text
        \\e plural
        \\f data cards type 8
        \\g set CardKind
        \\h set Kind
        \\i data cards type 1
        \\j data cards type 0
        \\k whole
        \\
    );
}
