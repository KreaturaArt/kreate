//! What operators, conditions, variables and built-ins take (story_operands.zig,
//! story_code_ends.zig, story_keys.zig), through the whole link: each kind of fault with its
//! message and place, and what is left to the run.

const std = @import("std");
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;

const declarations =
    \\enum Relic: .bone, .coin
    \\extern function hp = 70
    \\extern function name = "Ada"
    \\extern function owns(relic: .Relic) = false
    \\function same(value) = value
    \\var gold = 5
    \\var share = 0.5
    \\var known = []
    \\
;

fn expect_story(comptime script: []const u8, expected: []const u8) !void {
    try story_testing.expect_diagnostics(&.{
        .{ .path = "deck.ziggy", .bytes = ".{ .cards = { \"moth\": 1 }, .sizes = [1, 2] }" },
        .{ .path = "deck.ziggy-schema", .bytes =
        \\$ = Deck
        \\
        \\struct Deck { cards: {:}int, sizes: []int }
        \\
        },
        .{ .path = "names.krt", .bytes = declarations },
        .{ .path = "story.krt", .bytes = script },
    }, expected);
}

test "conditions take truth values" {
    try expect_story(
        \\function worth
        \\    if hp: 1
        \\    else if 3: 2
        \\    else: 0
        \\end function
        \\area yard
        \\    cue first
        \\        needs hp
        \\        needs 1
        \\        needs owns(.bone) and gold
        \\        | You have {if name: a name / none}.
        \\        if owns(.bone): | A bone.
        \\        else if hp: | Alive.
        \\        else if "x": | Not there.
        \\        if 2: gold + 1
        \\        if not hp or 1: gold + 1
        \\        do ? Go on
        \\            wants gold + 1
        \\            else: | No.
        \\            | On.
        \\    end cue
        \\end area
        \\
    ,
        \\story.krt:2:8: 'if' takes a truth value, not a whole number
        \\story.krt:3:5: 'if' takes a truth value, not a whole number
        \\story.krt:11:24: 'if' takes a truth value, not a text
        \\story.krt:8:15: 'needs' takes a truth value, not a whole number
        \\story.krt:9:9: 'needs' takes a truth value, not a whole number
        \\story.krt:10:31: 'and' takes a truth value, not a whole number
        \\story.krt:13:17: 'if' takes a truth value, not a whole number
        \\story.krt:14:14: 'if' takes a truth value, not a text
        \\story.krt:15:9: 'if' takes a truth value, not a whole number
        \\story.krt:16:16: 'not' takes a truth value, not a whole number
        \\story.krt:16:9: 'or' takes a truth value, not a whole number
        \\story.krt:18:19: 'wants' takes a truth value, not a whole number
        \\
    );
}

test "operators take what their table says" {
    try expect_story(
        \\function a = "x" < gold
        \\function b = gold + true
        \\function c = owns(.bone) == 3
        \\function d = share * name
        \\function e = known - 1.5
        \\function f = 1 - known
        \\function g = name has .bone
        \\function h(value) = value * true
        \\function i(value) = .bone < value and value
        \\function j = -name
        \\function k = not gold
        \\function l = owns(.bone) or hp
        \\function m = 3 and true
        \\function n = [gold, .bone]
        \\function o = deck.cards + "x"
        \\function p = deck.sizes == 2
        \\function q = [1]
        \\function r = same(gold) + true < same(1)
        \\
    ,
        \\story.krt:1:20: '<' takes two numbers or two sets, not a text and a whole number
        \\story.krt:2:14: '+' can't take a whole number and a truth value
        \\story.krt:3:14: '==' takes two values of one type, not a truth value and a whole number
        \\story.krt:4:14: '*' takes two numbers, not a decimal and a text
        \\story.krt:5:14: '-' can't take a set and a decimal
        \\story.krt:6:18: '-' can't take a whole number and a set
        \\story.krt:7:14: 'has' takes two sets or two texts, not a text and an item of 'Relic'
        \\story.krt:8:21: '*' takes two numbers, not a truth value
        \\story.krt:10:15: '-' takes a number, not a text
        \\story.krt:11:18: 'not' takes a truth value, not a whole number
        \\story.krt:12:29: 'or' takes a truth value, not a whole number
        \\story.krt:13:10: 'and' takes a truth value, not a whole number
        \\story.krt:14:15: a set holds items, not a whole number
        \\story.krt:15:14: '+' can't take data and a text
        \\story.krt:16:14: '==' takes two values of one type, not data and a whole number
        \\story.krt:17:10: a set holds items, not a whole number
        \\
    );
}

test "variables keep their starting value's type" {
    try expect_story(
        \\area yard
        \\    var seen = 0
        \\    cue first
        \\        gold = "x"
        \\        gold = name
        \\        gold + share
        \\        known + 1.5
        \\        known = owns(.bone)
        \\        share = same(1)
        \\        go hall(count = name)
        \\    end cue
        \\end area
        \\area hall
        \\    var count = 0
        \\    cue first
        \\        | Hall.
        \\    end cue
        \\end area
        \\
    ,
        \\story.krt:4:9: 'gold' holds a whole number, not a text
        \\story.krt:5:16: 'gold' holds a whole number, not a text
        \\story.krt:6:9: 'gold' holds a whole number, not a decimal
        \\story.krt:7:9: '+' can't take a set and a decimal
        \\story.krt:8:17: 'known' holds a set, not a truth value
        \\story.krt:10:25: 'count' holds a whole number, not a text
        \\
    );
}

test "built-ins take what they work on" {
    try expect_story(
        \\function a = @random(share, 6)
        \\function b = @min(gold, name)
        \\function c = @mod(share, 2) + @floor(true)
        \\function d = @count(name)
        \\function e = @lowest(gold)
        \\function f = @range(.Relic, "a", 2)
        \\function g = @item(.Relic, 1.5)
        \\function h = @plural_of(name, name)
        \\area yard
        \\    cue first
        \\        @seed_random(name)
        \\        | One{@pause(name)} {@plural(name): coin / coins}, {deck.cards}.
        \\        | {@style(gold): shaken} {@count(deck.cards)} {@range(.Relic, .bone, 2)}
        \\    end cue
        \\end area
        \\
    ,
        \\story.krt:1:22: '@random' takes a whole number, not a decimal
        \\story.krt:2:25: '@min' takes a number, not a text
        \\story.krt:3:19: '@mod' takes a whole number, not a decimal
        \\story.krt:3:10: '@floor' takes a number, not a truth value
        \\story.krt:4:21: '@count' takes a set, a map or an array, not a text
        \\story.krt:5:22: '@lowest' takes a set, not a whole number
        \\story.krt:6:10: '@range' takes a number or an item, not a text
        \\story.krt:7:10: '@item' takes a whole number, not a decimal
        \\story.krt:8:25: '@plural_of' takes a number, not a text
        \\story.krt:8:31: '@plural_of' takes a plural text, not a text
        \\story.krt:12:22: '@pause' takes a number, not a text
        \\story.krt:12:38: '@plural' takes a number, not a text
        \\story.krt:12:61: a line prints no data: print a value in it
        \\story.krt:13:19: '@style' takes a set, not a whole number
        \\story.krt:11:22: '@seed_random' takes a whole number, not a text
        \\
    );
}

test "literals that divide by zero or leave no range" {
    try expect_story(
        \\var a = 100 / 0
        \\function b = gold / 0.0 + 1 / 0
        \\function c = @random(6, 1)
        \\function d = @mod(gold, 0) + @mod(7, -1)
        \\area yard
        \\    cue first
        \\        needs 100 / 0 > 1
        \\        gold = 1 / 0
        \\        if hp > 0: | {1 / 0}
        \\        if @random(6, 1) > 2: gold + 1
        \\            also: gold + 1
        \\        else if 1 / 0 > 2: @seed_random(1)
        \\        @seed_random(1 / 0)
        \\    end cue
        \\end area
        \\area hall
        \\    cue first
        \\        @seed_random(2 / 0)
        \\    end cue
        \\end area
        \\
    ,
        \\story.krt:1:5: '/' divides by zero
        \\story.krt:2:14: '/' divides by zero
        \\story.krt:2:10: '/' divides by zero
        \\story.krt:3:10: '@random' takes the lower number first: none is from 6 to 1
        \\story.krt:4:19: '@mod' takes a divisor above zero
        \\story.krt:4:10: '@mod' takes a divisor above zero
        \\story.krt:9:20: '/' divides by zero
        \\story.krt:7:9: '/' divides by zero
        \\story.krt:8:9: '/' divides by zero
        \\story.krt:10:9: '@random' takes the lower number first: none is from 6 to 1
        \\story.krt:12:14: '/' divides by zero
        \\
    );
}

test "what the linker doesn't know is left to the run" {
    try expect_story(
        \\function a(value) = value + 1 < value or value
        \\function b = -same(name) + @random(same(1), same(2)) / same(0)
        \\function c = "x" + known + share + true + 1
        \\function d = known + 1 - .bone == [] and .bone has known and "ab" has "b"
        \\function e = gold < share and gold == 1.5 and .Relic > .bone
        \\function f = deck.cards == deck.cards
        \\function g = @min(1, 2.5) + @floor(1) + @int(share) + @value(.bone)
        \\area yard
        \\    cue first
        \\        needs same(gold)
        \\        gold = same(name)
        \\        if same(1): | {same(deck.cards)}
        \\    end cue
        \\end area
        \\
    , "");
}
