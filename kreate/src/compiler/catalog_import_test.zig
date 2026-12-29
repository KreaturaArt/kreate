//! A translation that comes back (catalog_import.zig): what the language's own catalog takes
//! of it, what is refused, and how a file is read that another tool wrote.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const catalog_import = @import("catalog_import.zig");
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const line_testing = @import("line_testing.zig");
const po = @import("po.zig");
const po_read = @import("po_read.zig");
const printed_items = @import("printed_items.zig");
const story_files = @import("story_files.zig");
const unit_lines = @import("unit_lines.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;

const ferry =
    \\var coins = 3
    \\enum Tide: .low, .high
    \\var tide = .low
    \\
    \\area pier
    \\cue ferry
    \\    | {coins} {@plural(coins): coin / coins}.
    \\    | The gull cries.
    \\    # length_max: 20
    \\    | Rain.
    \\    | It is {tide}.
    \\end cue
    \\end area
    \\
;
const wares = [_]Entry{
    .{ .path = "wares.ziggy-schema", .bytes =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: text 9
    \\    sign: bytes,
    \\    /// kreate: plural
    \\    hare: []bytes,
    \\}
    \\
    },
    .{ .path = "wares.ziggy", .bytes =
    \\.sign = "Spice",
    \\.hare = ["hare", "hares"],
    \\
    },
};

/// The story, a language, and its catalog's file.
const Fixture = struct {
    arena: Allocator,
    texts: catalog.Texts,
    lock: line_lock.Lock,
    files: []const story_files.File,
    target: catalog.Target,

    fn init(
        fixture: *Fixture,
        arena: Allocator,
        script: []const u8,
        code: []const u8,
        before: ?*const Fixture,
    ) !void {
        const entries = [_]Entry{.{ .path = "story.krt", .bytes = script }} ++ wares;
        const story = try arena.create(line_testing.Story);
        story.* = try line_testing.story_of(arena, &entries);
        const units = &story.units;
        const result = try line_match.match(arena, units, .{
            .versions = if (before) |found| &.{found.lock} else &.{},
        });
        const found = try unit_lines.of(arena, units.list, &result.lock);
        const lines = try arena.alloc(*const line_lock.Line, found.len);
        for (lines, found) |*line, maybe_line| line.* = maybe_line.?;
        const printed = try printed_items.collect(arena, units);
        fixture.* = .{
            .arena = arena,
            .texts = .{ .units = units, .lines = lines, .items = printed.items },
            .lock = result.lock,
            .files = story.files,
            .target = .{ .code = code, .language = try .find(code) },
        };
    }

    fn story_of(fixture: *const Fixture) catalog_import.Story {
        return .{
            .files = fixture.files,
            .texts = &fixture.texts,
            .lock = &fixture.lock,
            .target = &fixture.target,
        };
    }

    fn entries_of(fixture: *const Fixture, text: []const u8) ![]const po.Entry {
        var diagnostic: kreate_data.Diagnostic = .{};
        return po_read.read(fixture.arena, "de.po", text, &diagnostic);
    }

    fn write(fixture: *const Fixture, entries: []const po.Entry) ![]const u8 {
        var text: std.Io.Writer.Allocating = .init(fixture.arena);
        try po.write(entries, &text.writer);
        return text.written();
    }

    /// What `kreate export` writes with the catalog `own`.
    fn exported(fixture: *const Fixture, own: []const u8) ![]const u8 {
        const before = try fixture.entries_of(own);
        const merged = try catalog.merge(fixture.arena, &fixture.texts, &fixture.target, before);
        return fixture.write(merged.entries);
    }

    /// Imports `given` over the catalog `own`: the new one, and what is said of it.
    fn import(fixture: *const Fixture, own: []const u8, given: []const u8) !Imported {
        const story = fixture.story_of();
        const arena = fixture.arena;
        const entries = try fixture.entries_of(given);
        const reading = try catalog_import.read(testing.allocator, arena, &story, entries, .{});
        const before = try fixture.entries_of(own);
        const merged = try catalog_import.merge(arena, &story, before, &reading);
        var said: std.Io.Writer.Allocating = .init(arena);
        for ([_][]const catalog_import.Remark{ reading.faults, reading.notes }) |remarks| {
            for (remarks) |remark| {
                try said.writer.print("{d}: {s}: {s}\n", .{
                    remark.line, remark.context, remark.message,
                });
            }
        }
        try said.writer.print("taken {d}, same {d}, older {d}, fuzzy {d}, gone {d}\n", .{
            merged.taken, merged.same, merged.older, reading.fuzzy, reading.gone,
        });
        return .{ .text = try fixture.write(merged.entries), .said = said.written() };
    }
};

const Imported = struct { text: []const u8, said: []const u8 };

const german_header =
    \\#. msgstr[0] is the form of CLDR's 'one'
    \\#. msgstr[1] is the form of CLDR's 'other'
    \\msgid ""
    \\msgstr ""
    \\"Language: de\n"
    \\"MIME-Version: 1.0\n"
    \\"Content-Type: text/plain; charset=UTF-8\n"
    \\"Content-Transfer-Encoding: 8bit\n"
    \\"Plural-Forms: nplurals=2; plural=(n == 1) ? 0 : 1;\n"
    \\"X-Source-Language: en\n"
    \\
;

/// A catalog of all of `ferry`'s texts, as an import writes it.
const german = "# Two of us.\n" ++ german_header ++
    "\"Last-Translator: a translator\\n\"\n\n" ++ german_entries;
const german_entries =
    \\#. fingerprint: b932d4a7
    \\msgctxt "W8QXC"
    \\msgid "{coins} coin."
    \\msgid_plural "{coins} coins."
    \\msgstr[0] "{coins} Münze."
    \\msgstr[1] "{coins} Münzen."
    \\
    \\# Hoarse.
    \\msgctxt "9HGGF"
    \\msgid "The gull cries."
    \\msgstr "Die Möwe schreit."
    \\
    \\msgctxt "DXE6Q"
    \\msgid "It is {tide}."
    \\msgstr "Es ist {tide}."
    \\
    \\msgctxt "TPEAJ"
    \\msgid "Spice"
    \\msgstr "Gewürz"
    \\
    \\#. fingerprint: 490bce90
    \\msgctxt "GDS7F"
    \\msgid "hare"
    \\msgid_plural "hares"
    \\msgstr[0] "Hase"
    \\msgstr[1] "Hasen"
    \\
    \\msgctxt "item.Tide.high"
    \\msgid "high"
    \\msgstr "Flut"
    \\
    \\msgctxt "item.Tide.low"
    \\msgid "low"
    \\msgstr "Ebbe"
    \\
;

/// `text` with each of `changes`, which it has once.
fn changed(arena: Allocator, text: []const u8, changes: []const [2][]const u8) ![]const u8 {
    var result = text;
    for (changes) |change| {
        try testing.expectEqual(1, std.mem.count(u8, result, change[0]));
        result = try std.mem.replaceOwned(u8, arena, result, change[0], change[1]);
    }
    return result;
}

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
        \\16: W8QXC: msgstr[1] is empty
        \\23: 9HGGF: 22 characters: the text may have 20
        \\31: TPEAJ: 11 characters: the text may have 9
        \\42: item.Tide.high: a name is one line, without control characters
        \\45: : no line ID: 'msgctxt' has it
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
