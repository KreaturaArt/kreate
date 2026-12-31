//! What a translated line's code may name and read (translated_story.zig, spec §10.1.6.3,
//! §10.1.6.4): each rule kept, and broken.

const std = @import("std");
const testing = std.testing;
const line_testing = @import("line_testing.zig");
const story_files = @import("story_files.zig");
const translated_story = @import("translated_story.zig");

const Entry = story_files.Entry;
const Text = translated_story.Text;

const cabin = [_]Entry{
    .{ .path = "story.krt", .bytes =
    \\character keeper
    \\    | The Keeper
    \\end character
    \\
    \\var coins = 3
    \\var day = 1
    \\var mood = greeting + "!"
    \\extern function weather = 1
    \\function name_of(kind) = @field(cards, kind, "name")
    \\function akk(kind) = @field(cards, kind, "accusative")
    \\function late = day > 3
    \\function greeting = | Hello.
    \\function gull = | {@cycle: A / The} gull
    \\function lucky = @random(1, 6) + coins
    \\
    \\area pier
    \\cue ferry
    \\    | A ferry.
    \\end cue
    \\end area
    \\
    \\routine farewell(spent)
    \\    keeper: | {name_of(spent)} goes quietly.
    \\    | {coins} coins, {coins + 1} tomorrow.
    \\    | {@random(1, 6)}, and {weather}.
    \\    | Plain.
    \\end routine
    \\
    },
    .{ .path = "cards.ziggy", .bytes =
    \\{ "moth": .{ .name = "The moth", .accusative = "The moth" } }
    \\
    },
    .{ .path = "cards.ziggy-schema", .bytes =
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    name: bytes,
    \\    accusative: bytes,
    \\}
    \\
    },
};

/// Each text of the cabin that is translated, with what the check says of it.
const Case = struct {
    text: []const u8,
    translation: []const u8,
    fault: ?[]const u8 = null,
    dropped: []const []const u8 = &.{},
};

fn expect_cases(entries: []const Entry, cases: []const Case) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try line_testing.story_of(arena, entries);
    const texts = try arena.alloc(Text, cases.len);
    for (texts, cases) |*text, case| {
        const unit = for (story.units.list, 0..) |*unit, index| {
            if (std.mem.eql(u8, unit.forms[0], case.text)) break index;
        } else return error.TextNotFound;
        text.* = .{ .unit = @intCast(unit), .text = case.translation };
    }
    try translated_story.check(testing.allocator, arena, story.files, &story.units, texts);
    for (texts, cases) |*text, case| {
        try testing.expectEqualStrings(case.fault orelse "", text.fault orelse "");
        try testing.expectEqual(case.dropped.len, text.dropped.len);
        for (case.dropped, text.dropped) |code, own| try testing.expectEqualStrings(code, own);
    }
}

const quiet = "{name_of(spent)} goes quietly.";
const counted = "{coins} coins, {coins + 1} tomorrow.";
const random = "{@random(1, 6)}, and {weather}.";

test "a value may move, and another may stand for it" {
    try expect_cases(&cabin, &.{
        .{ .text = "The Keeper", .translation = "Der Wärter" },
        .{ .text = quiet, .translation = "Der Tisch frisst {akk(spent)}." },
        .{ .text = counted, .translation = "Morgen {coins + 1}, heute {coins}." },
        .{ .text = random, .translation = "{weather} und {@random(1, 6)}" },
    });
    try expect_cases(&cabin, &.{
        .{ .text = counted, .translation = "{coins * 2}, {if late: spät / früh}" },
    });
}

test "a value that is gone is told, and refused if it is a number" {
    try expect_cases(&cabin, &.{
        // A parameter without a type, and what a function gives for it, may be anything.
        .{ .text = quiet, .translation = "Still.", .dropped = &.{"name_of(spent)"} },
        .{
            .text = counted,
            .translation = "{ coins }",
            .fault = "'{coins + 1}' isn't in the translation, and a number can't be left out",
        },
        // What stands for it has to read what it reads.
        .{
            .text = random,
            .translation = "{@random(1, 6)}{1 + 1}",
            .fault = "'{weather}' isn't in the translation, and a number can't be left out",
        },
    });
    // One choice that prints it is enough, as in a form for one.
    try expect_cases(&cabin, &.{
        .{
            .text = counted,
            .translation = "{@plural(coins): Eine Münze / {coins} Münzen}, morgen {coins + 1}.",
        },
        .{ .text = random, .translation = "{if weather > 2: {weather}, }{@random(1, 6)}" },
    });
}

test "a value reads no more than the text does" {
    try expect_cases(&cabin, &.{
        .{
            .text = quiet,
            .translation = "{akk(spent)} {day}",
            .fault = "'{day}' reads the variable 'day', and the text doesn't",
        },
        .{
            .text = counted,
            .translation = "{late}",
            .fault = "'{late}' reads the variable 'day', and the text doesn't",
        },
        .{
            .text = "Plain.",
            .translation = "{weather}",
            .fault = "'{weather}' calls the extern function 'weather', and the text doesn't",
        },
        .{
            .text = random,
            .translation = "{@plural(coins): a / b}",
            .fault = "'{@plural(coins): …}' reads the variable 'coins', and the text doesn't",
        },
    });
    try expect_cases(&cabin, &.{
        .{
            .text = "Plain.",
            .translation = "{name_of(spent)}",
            .fault = "'{name_of(spent)}' reads 'spent', and the text doesn't",
        },
        .{
            .text = quiet,
            .translation = "{@this_visit(pier.ferry)}",
            .fault = "'{@this_visit(pier.ferry)}' reads the history of 'ferry', " ++
                "and the text doesn't",
        },
    });
}

test "a condition may read anything, and changes nothing" {
    try expect_cases(&cabin, &.{
        .{ .text = "Plain.", .translation = "{if weather > day: A / {if @turns() > 1: B}}" },
        .{
            .text = quiet,
            .translation = "{if lucky > 3: {akk(spent)}}",
            .fault = "'{if lucky > 3: …}' uses '@random', and the text doesn't",
        },
        .{
            .text = counted,
            .translation = "{if gull == gull: {coins}{coins + 1}}",
            .fault = "'{if gull == gull: …}' prints a variation, which counts how often, " ++
                "and the text doesn't",
        },
        .{ .text = random, .translation = "{if lucky > 3: {weather}, {@random(1, 6)}}" },
    });
}

test "code that the story couldn't have is refused where it stands" {
    try expect_cases(&cabin, &.{
        .{ .text = "The Keeper", .translation = "Der Wärter" },
        .{
            .text = quiet,
            .translation = "{name_of(spent}",
            .fault = "expected ',' or ')'",
        },
        .{
            .text = counted,
            .translation = "{münzen} {coins}",
            .fault = "this inline code doesn't read as code tokens",
        },
        .{
            .text = "Plain.",
            .translation = "{muenzen}",
            .fault = "'muenzen' is not declared",
        },
        .{
            .text = random,
            .translation = "{weather(1)}",
            .fault = "'weather' is a function, which takes no inputs: read it without '( … )'",
        },
    });
}

test "a text that breaks the story elsewhere is found" {
    try expect_cases(&cabin, &.{
        .{ .text = "The Keeper", .translation = "Der Wärter" },
        .{
            .text = "Hello.",
            .translation = "Hallo{if day > 1: !}",
            .fault = "'mood' calls 'greeting', which reads the variable 'day' (story.krt:6)",
        },
        .{ .text = "Plain.", .translation = "Schlicht." },
        .{ .text = quiet, .translation = "{akk(spent)}" },
    });
}
