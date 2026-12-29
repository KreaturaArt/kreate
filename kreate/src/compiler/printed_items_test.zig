//! The items a story's lines may print (printed_items.zig, item_flow.zig, spec §10.1.5).

const std = @import("std");
const testing = std.testing;
const line_testing = @import("line_testing.zig");
const printed_items = @import("printed_items.zig");
const story_files = @import("story_files.zig");

const Entry = story_files.Entry;

/// Expects the paths of the items that the story prints, and `line:column` of each unit that
/// prints a value of an unknown kind, a space between two.
fn expect_printed(entries: []const Entry, items: []const u8, unknown: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const units = try line_testing.units_of(arena, entries);
    const printed = try printed_items.collect(arena, &units);
    var paths: std.Io.Writer.Allocating = .init(arena);
    for (printed.items, 0..) |item, index| {
        if (index > 0) try paths.writer.writeByte(' ');
        try paths.writer.writeAll(item.path);
    }
    try testing.expectEqualStrings(items, paths.written());
    var places: std.Io.Writer.Allocating = .init(arena);
    for (printed.unknown, 0..) |unit, index| {
        const at = units.list[unit].at;
        if (index > 0) try places.writer.writeByte(' ');
        try places.writer.print("{d}:{d}", .{ at.line, at.column });
    }
    try testing.expectEqualStrings(unknown, places.written());
}

/// A story of these declarations and the rows of one cue.
fn story(comptime declarations: []const u8, comptime rows: []const u8) [1]Entry {
    return .{.{ .path = "story.krt", .bytes = "enum Tide: .low, .high\n" ++
        "enum Mood: .calm, .cross\n" ++ declarations ++
        "area pier\n    cue look\n        " ++ rows ++ "\n    end cue\nend area\n" }};
}

const tides = "item.Tide.high item.Tide.low";
const moods = "item.Mood.calm item.Mood.cross";

test "§10.1.5: an item, a set, a variable, and what never prints an item" {
    try expect_printed(&story("", "| {.Tide}"), tides, "");
    try expect_printed(&story("", "| {.low + .calm}"), moods ++ " " ++ tides, "");
    try expect_printed(&story("var tide = .low\n", "| {tide}"), tides, "");
    // What an effect adds to an empty set.
    try expect_printed(&story("var known = []\n",
        \\| {known}
        \\        known + .cross
    ), moods, "");
    const reads = "| {@count(known)} {if known has .low: a}";
    try expect_printed(&story("var known = []\n", reads), "", "");
    try expect_printed(&story("var tide = .low\n", "| {@lowest(.Tide)} {tide == .low}"), tides, "");
    // Only the tags whose key is marked are translated.
    try expect_printed(&story("var tide = .low\n", "| A line.\n        # tide: {tide}"), "", "");
}

test "§10.1.5: a function's result, and what a call gives a parameter" {
    try expect_printed(&story("function now = .low\n", "| {now}"), tides, "");
    try expect_printed(&story(
        \\function now(n)
        \\    if n == 1: .low
        \\    else: .calm
        \\end function
        \\
    , "| {now(1)}"), moods ++ " " ++ tides, "");
    try expect_printed(&story("function name(tide: .Tide) = | {tide}\n", "| A."), tides, "");
    // The calls tell what it is: a number, items, or what another function's parameter is.
    try expect_printed(&story("function name(n) = | {n}\n", "| {name(3)}"), "", "");
    try expect_printed(&story("function name(n) = | {n}\n", "| {name(.low)}"), tides, "");
    try expect_printed(&story(
        \\function first(n) = | {second(n)}
        \\function second(n) = | {n}
        \\
    , "| {first(.low)}"), tides, "");
    // The text that `+` makes is no item.
    try expect_printed(&story("", "| {\"a\" + .low}"), "", "");
}

test "§10.1.5: a value that nothing tells the enum of is told" {
    // No call of the story's.
    try expect_printed(&story("function name(n) = | {n}\n", "| A."), "", "3:20");
    try expect_printed(&story("function twice(n) = | {n * 2}\n", "| A."), "", "");
    // The host may return any item.
    try expect_printed(&story("extern function met = []\n", "| {met}"), "", "6:9");
    try expect_printed(&story("extern function met = .low\n", "| {met}"), tides, "");
    try expect_printed(&story("extern function met = 0\n", "| {met}"), "", "");
}

test "§10.1.5: what the data holds" {
    const schema: Entry = .{ .path = "cards.ziggy-schema", .bytes =
        \\/// kreate: enum CardKind
        \\$ = {:}Card
        \\struct Card {
        \\    /// kreate: text
        \\    name: bytes,
        \\    /// kreate: item Tide
        \\    tide: any,
        \\    cost: int,
        \\}
        \\
    };
    const document: Entry = .{ .path = "cards.ziggy", .bytes =
        \\{
        \\    "moth": .{ .name = "Moth", .tide = .low, .cost = 1 },
        \\}
        \\
    };
    const functions =
        \\function cost(kind: .CardKind) = kind.cost
        \\function tide(kind) = kind.tide
        \\function read(kind, key) = @field(cards, kind, key)
        \\var held = .moth
        \\
    ;
    for ([_][3][]const u8{
        .{ "| {.moth.name} {.moth.cost} {cost(held)}", "", "" },
        .{ "| {.moth.tide}", tides, "" },
        .{ "| {held}", "item.CardKind.moth", "" },
        .{ "| {held.tide}", tides, "" },
        .{ "| {tide(held)}", tides, "" },
        .{ "| {@field(cards, held, \"cost\")}", "", "" },
        .{ "| {@field(held, \"tide\")}", tides, "" },
        // A key that a call gives may name any field.
        .{ "| {read(.moth, \"cost\")}", tides, "" },
    }) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const text = try std.fmt.allocPrint(
            arena_state.allocator(),
            "enum Tide: .low, .high\n{s}area pier\n    cue look\n        {s}\n    end cue\n" ++
                "end area\n",
            .{ functions, case[0] },
        );
        const entries = [_]Entry{ .{ .path = "story.krt", .bytes = text }, schema, document };
        try expect_printed(&entries, case[1], case[2]);
    }
}
