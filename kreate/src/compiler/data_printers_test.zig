//! The lines that print a text of the story's data (data_printers.zig, spec §10.3.4).

const std = @import("std");
const testing = std.testing;
const data_printers = @import("data_printers.zig");
const line_testing = @import("line_testing.zig");
const story_files = @import("story_files.zig");

const Entry = story_files.Entry;

const schema: Entry = .{ .path = "cards.ziggy-schema", .bytes =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: plural
    \\    many: []bytes,
    \\    /// kreate: template Rules
    \\    rules: ?bytes,
    \\
    \\    struct Rules {
    \\        draws: int,
    \\        /// kreate: item CardKind
    \\        next: any,
    \\    }
    \\}
    \\
};
const document: Entry = .{ .path = "cards.ziggy", .bytes =
    \\{
    \\    "hare": .{ .name = "Hare", .many = ["hare", "hares"], .rules = null },
    \\    "moth": .{ .name = "Moth", .many = ["moth", "moths"],
    \\        .rules = "Draw {draws} {@plural_of(draws, next.many)}." },
    \\}
    \\
};

const declarations =
    \\function name(kind: .CardKind) = | {kind.name}
    \\function held(kind) = kind.name
    \\var card = .moth
    \\var word = ""
    \\area pier
    \\    cue look
    \\
;

/// Expects who prints each text of the data, a line each: `cards.hare name: 1:34 8:9`.
fn expect_printers(comptime rows: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const script = declarations ++ "        " ++ rows ++ "\n    end cue\nend area\n";
    const entries = [_]Entry{ .{ .path = "story.krt", .bytes = script }, schema, document };
    const units = try line_testing.units_of(arena, &entries);
    const printers = try data_printers.collect(arena, &units);
    var written: std.Io.Writer.Allocating = .init(arena);
    for (units.list) |*unit| {
        const found = try printers.of(arena, unit);
        if (found.len == 0) continue;
        try written.writer.print("{s} {s}:", .{ unit.owner, unit.field });
        for (found) |printer| {
            const at = units.list[printer].at;
            try written.writer.print(" {d}:{d}", .{ at.line, at.column });
        }
        try written.writer.writeByte('\n');
    }
    try testing.expectEqualStrings(expected, written.written());
}

// What the function `name` and the template print in each of them.
const both_names = "cards.hare name: 1:34\n";
const both_many = "cards.hare many: 4:18\n";

test "a line prints the entry it names, or any" {
    try expect_printers("| {cards.moth.name}", both_names ++ both_many ++
        "cards.moth name: 1:34 7:9\ncards.moth many: 4:18\n");
    try expect_printers("| {.moth.name}", both_names ++ both_many ++
        "cards.moth name: 1:34 7:9\ncards.moth many: 4:18\n");
    try expect_printers("| {card.name}", "cards.hare name: 1:34 7:9\n" ++ both_many ++
        "cards.moth name: 1:34 7:9\ncards.moth many: 4:18\n");
    try expect_printers("| {@plural_of(2, card.many)}", both_names ++
        "cards.hare many: 4:18 7:9\ncards.moth name: 1:34\ncards.moth many: 4:18 7:9\n");
}

test "a value is followed through functions and variables, and a comparison prints none" {
    try expect_printers("| {held(.moth)}", "cards.hare name: 1:34 7:9\n" ++ both_many ++
        "cards.moth name: 1:34 7:9\ncards.moth many: 4:18\n");
    try expect_printers(
        \\| {word}
        \\        word = "a " + .hare.name
    , "cards.hare name: 1:34 7:9\n" ++ both_many ++
        "cards.moth name: 1:34\ncards.moth many: 4:18\n");
    try expect_printers("| {if card.name == \"Moth\": a}", both_names ++ both_many ++
        "cards.moth name: 1:34\ncards.moth many: 4:18\n");
}
