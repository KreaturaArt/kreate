//! A translation that comes back (catalog_import.zig): what the language's own catalog takes
//! of it, what is refused, and how a file is read that another tool wrote.

const std = @import("std");
const testing = std.testing;
const catalog_testing = @import("catalog_testing.zig");

const Fixture = catalog_testing.Fixture;
const changed = catalog_testing.changed;
const ferry = catalog_testing.ferry;
const german = catalog_testing.german;
const german_entries = catalog_testing.german_entries;

test "a first import, and an export with nothing changed imports to the same bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    // A tool filled in the export.
    const filled = try fixture.exported(german);
    try testing.expect(std.mem.indexOf(u8, filled, "#. at most 20 characters") != null);
    const first = try fixture.import("", filled);
    try testing.expectEqualStrings("taken 7, same 0, older 0, fuzzy 0, gone 0\n", first.said);
    try testing.expectEqualStrings(german, first.text);
    const again = try fixture.import(first.text, try fixture.exported(first.text));
    try testing.expectEqualStrings("taken 0, same 7, older 0, fuzzy 0, gone 0\n", again.said);
    try testing.expectEqualStrings(german, again.text);
    // One that isn't translated yet changes nothing either.
    const nothing = try fixture.import(german, try fixture.exported(""));
    try testing.expectEqualStrings("taken 0, same 0, older 0, fuzzy 0, gone 0\n", nothing.said);
    const translator = "\"Last-Translator: a translator\\n\"\n";
    const bare = try std.mem.replaceOwned(u8, arena, german, translator, "");
    try testing.expectEqualStrings(bare["# Two of us.\n".len..], nothing.text);
}

test "an entry that breaks a rule is told at its line, and the others are taken" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    const given = try changed(arena, german, &.{
        .{ "msgstr[1] \"{coins} Münzen.\"", "msgstr[1] \"\"" },
        .{ "Die Möwe schreit.", "Die alte Möwe schreit." },
        .{ "Es ist {tide}.", "Es ist." },
        .{ "Gewürz", "Gewürzwaren" },
        .{ "\"Hasen\"", "\"Häschen\"" },
        .{ "Flut", "Die\\nFlut" },
        .{ "msgctxt \"item.Tide.low\"\n", "" },
    });
    const own = try changed(arena, german, &.{.{ "Die Möwe schreit.", "Eine Möwe schreit." }});
    const result = try fixture.import(own, given);
    try testing.expectEqualStrings(
        \\16: W8QXC: the form of 'other' is empty
        \\23: 9HGGF: 22 characters: the text may have 20
        \\31: TPEAJ: 11 characters: the text may have 9
        \\42: item.Tide.high: a name is one line, without control characters
        \\45: : no line ID
        \\27: DXE6Q: '{tide}' of the text isn't in the translation
        \\taken 2, same 0, older 0, fuzzy 0, gone 0
        \\
    , result.said);
    try testing.expectEqualStrings(try changed(arena, own, &.{
        .{ "Es ist {tide}.", "Es ist." },
        .{ "\"Hasen\"", "\"Häschen\"" },
    }), result.text);
}

test "a story that changed: what is fuzzy, older or gone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var before: Fixture = undefined;
    try before.init(arena, ferry, "de", null);
    var fixture: Fixture = undefined;
    const script = try changed(arena, ferry, &.{
        .{ "coin / coins}.", "coin / coins}!" },
        .{ "The gull cries.", "A gull cries." },
        .{ "    | It is {tide}.\n", "" },
    });
    try fixture.init(arena, script, "de", &before);
    // The old catalog is fuzzy in an export; the translator did the gull.
    const exported = try fixture.exported(german);
    try testing.expectEqual(2, std.mem.count(u8, exported, "#, fuzzy\n"));
    const given = try changed(arena, exported, &.{.{
        \\#, fuzzy
        \\#| msgid "The gull cries."
        \\
        ,
        "",
    }});
    const done = try fixture.import(german, given);
    try testing.expectEqualStrings("taken 1, same 2, older 0, fuzzy 1, gone 0\n", done.said);
    const start = std.mem.indexOf(u8, german, "msgctxt \"DXE6Q\"").?;
    const end = std.mem.indexOf(u8, german, "msgctxt \"TPEAJ\"").?;
    const items = std.mem.indexOf(u8, german, "\nmsgctxt \"item.Tide.high\"").?;
    const expected = try std.mem.concat(arena, u8, &.{ german[0..start], german[end..items] });
    try testing.expectEqualStrings(
        try changed(arena, expected, &.{.{ "The gull cries.", "A gull cries." }}),
        done.text,
    );
    // The old file again: what is newer stays.
    const old = try fixture.import(done.text, try changed(arena, german, &.{
        .{ "Die Möwe schreit.", "Die Möwe ruft." },
    }));
    try testing.expectEqualStrings("taken 0, same 3, older 1, fuzzy 0, gone 3\n", old.said);
    try testing.expectEqualStrings(done.text, old.text);
}

test "the forms of another tool's header are put in kreate's order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    const result = try fixture.import("",
        \\msgid ""
        \\msgstr "Language: de\nPlural-Forms: nplurals=2; plural=n==1;\n"
        \\
        \\msgctxt "W8QXC"
        \\msgid "{coins} coin."
        \\msgid_plural "{coins} coins."
        \\msgstr[0] "{coins} Münzen."
        \\msgstr[1] "{coins} Münze."
        \\
    );
    try testing.expectEqualStrings("taken 1, same 0, older 0, fuzzy 0, gone 0\n", result.said);
    // The fingerprint is found by the texts, which are the story's.
    try testing.expect(std.mem.endsWith(u8, result.text,
        \\#. fingerprint: b932d4a7
        \\msgctxt "W8QXC"
        \\msgid "{coins} coin."
        \\msgid_plural "{coins} coins."
        \\msgstr[0] "{coins} Münze."
        \\msgstr[1] "{coins} Münzen."
        \\
    ));
}

test "a file that can't be read as the language's is refused whole" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    const none = "taken 0, same 0, older 0, fuzzy 0, gone 0\n";
    for ([_][2][]const u8{
        .{ "Language: fr", "a catalog of 'fr', not of 'de'" },
        .{ "Plural-Forms: nplurals=2; plural=n>4;", "'Plural-Forms' has no form of its own for " ++
            "'other', which the language has: keep the header of the export" },
        .{ "Plural-Forms: nplurals=INTEGER; plural=EXPRESSION;", "'Plural-Forms' isn't " ++
            "'nplurals=N; plural=EXPRESSION;' for each number" },
    }) |case| {
        const given = try std.mem.concat(arena, u8, &.{
            "msgid \"\"\nmsgstr \"", case[0], "\\n\"\n", german_entries,
        });
        const result = try fixture.import("", given);
        const expected = try std.fmt.allocPrint(arena, "1: : {s}\n{s}", .{ case[1], none });
        try testing.expectEqualStrings(expected, result.said);
    }
}
