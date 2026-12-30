//! A language's data between its catalog and its files (grammar_catalog.zig): exports and
//! imports of a story whose words another language has its own of.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const catalog_import = @import("catalog_import.zig");
const catalog_testing = @import("catalog_testing.zig");
const grammar_catalog = @import("grammar_catalog.zig");
const grammar_units = @import("grammar_units.zig");
const language_overlays = @import("language_overlays.zig");
const line_testing = @import("line_testing.zig");
const po = @import("po.zig");
const po_read = @import("po_read.zig");
const story_files = @import("story_files.zig");
const story_templates = @import("story_templates.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const changed = catalog_testing.changed;

const schema =
    \\$ = {:}Noun
    \\struct Noun {
    \\    /// Before the noun.
    \\    article: bytes,
    \\    gender: ?Gender,
    \\    cases: []bytes,
    \\}
    \\/// kreate: enum
    \\union Gender { m, f, n }
    \\
;
const nouns =
    \\{
    \\    "lamp": .{ .article = "the", .cases = ["lamp", "lamp's"] },
    \\    "ox": .{ .article = "the", .cases = ["ox"] },
    \\}
    \\
;
const overlay_path = "l10n/de/nouns.ziggy";

/// The story with a table, and what German has: its catalog's file and its data file.
const Fixture = struct {
    arena: Allocator,
    texts: catalog.Texts = undefined,
    files: []const story_files.File = undefined,
    target: catalog.Target,
    own: []const u8 = "",
    overlay: []const u8 = "",
    data: grammar_catalog.Data = undefined,

    fn init(fixture: *Fixture, arena: Allocator) !void {
        fixture.* = .{
            .arena = arena,
            .target = .{ .code = "de", .language = try .find("de") },
        };
        try fixture.set_table(nouns);
    }

    /// The story with `table` for its nouns.
    fn set_table(fixture: *Fixture, table: []const u8) !void {
        const arena = fixture.arena;
        const story = try arena.create(line_testing.Story);
        story.* = try line_testing.story_of(arena, &[_]Entry{
            .{ .path = "story.krt", .bytes = "area a\ncue c\n    | \nend cue\nend area\n" },
            .{ .path = "nouns.ziggy-schema", .bytes = schema },
            .{ .path = "nouns.ziggy", .bytes = table },
            .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
            .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
        });
        try testing.expectEqual(0, story.units.list.len);
        const linked = story.units.linked;
        fixture.files = story.files;
        fixture.texts = .{
            .units = &story.units,
            .lines = &.{},
            .items = &.{},
            .grammar = try grammar_units.collect(arena, linked, &.{overlay_path}),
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

    /// The catalog with the values of the data file.
    fn own_entries(fixture: *Fixture) ![]const po.Entry {
        const arena = fixture.arena;
        const entries = try arena.dupe(Entry, &.{
            .{ .path = overlay_path, .bytes = fixture.overlay },
        });
        fixture.data = .{
            .language = .{
                .linked = fixture.texts.units.linked,
                .code = "de",
                .entries = if (fixture.overlay.len == 0) &.{} else entries,
                .under = &.{},
            },
            .overlays = undefined,
        };
        var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
        const language = &fixture.data.language;
        fixture.data.overlays =
            try language_overlays.read(testing.allocator, arena, language, &faults);
        const own = try fixture.entries_of(fixture.own);
        return grammar_catalog.own_entries(
            arena,
            &fixture.texts.grammar,
            own,
            fixture.data.overlays,
        );
    }

    fn exported(fixture: *Fixture) ![]const u8 {
        const own = try fixture.own_entries();
        const merged = try catalog.merge(fixture.arena, &fixture.texts, &fixture.target, own);
        return fixture.write(merged.entries);
    }

    /// Imports `given`, and gives what is said of it.
    fn import(fixture: *Fixture, given: []const u8) ![]const u8 {
        const arena = fixture.arena;
        const own = try fixture.own_entries();
        const story: catalog_import.Story = .{
            .files = fixture.files,
            .texts = &fixture.texts,
            .lock = &.{},
            .target = &fixture.target,
            .data = &fixture.data,
        };
        const returned: catalog_import.Returned = .{ .entries = try fixture.entries_of(given) };
        const gpa = testing.allocator;
        const reading = try catalog_import.read(gpa, arena, &story, &returned, .{});
        const merged = try catalog_import.merge(arena, &story, own, &reading);
        const files = try grammar_catalog.files_of(
            arena,
            &fixture.data,
            &fixture.texts.grammar,
            merged.entries,
        );
        var said: std.Io.Writer.Allocating = .init(arena);
        for (reading.faults) |fault| {
            try said.writer.print("{s}: {s}\n", .{ fault.context, fault.message });
        }
        for (files) |*file| {
            try testing.expectEqualStrings(overlay_path, file.path);
            fixture.overlay = file.bytes;
            const lost = if (file.has_lost_comments) ", without its comments" else "";
            try said.writer.print("wrote {s}{s}\n", .{ file.path, lost });
        }
        try said.writer.print("taken {d}, same {d}, older {d}, fuzzy {d}, gone {d}\n", .{
            merged.taken, merged.same, merged.older, reading.fuzzy, reading.gone,
        });
        fixture.own = try fixture.write(merged.entries);
        return said.written();
    }
};

/// The entries of `text` after its header.
fn body_of(text: []const u8) []const u8 {
    return text[std.mem.indexOf(u8, text, "\n\n").? + 2 ..];
}

test "§10.1.7: values go to a translator, and come back into the language's file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena);
    const empty = try fixture.exported();
    try testing.expectEqualStrings(
        \\#. nouns › lamp · language data
        \\#. a text
        \\#. note: Before the noun.
        \\#. fingerprint: d4d3d48e
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.lamp.article"
        \\msgid "the"
        \\msgstr ""
        \\
        \\#. nouns › lamp · language data
        \\#. one of m, f, n; null for none
        \\#. fingerprint: d4d3d48e
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.lamp.gender"
        \\msgid "null"
        \\msgstr ""
        \\
        \\#. nouns › lamp · language data
        \\#. a text
        \\#. fingerprint: d4d3d48e
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.lamp.cases[0]"
        \\msgid "lamp"
        \\msgstr ""
        \\
        \\#. nouns › lamp · language data
        \\#. a text
        \\#. fingerprint: d4d3d48e
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.lamp.cases[1]"
        \\msgid "lamp's"
        \\msgstr ""
        \\
        \\#. nouns › ox · language data
        \\#. a text
        \\#. note: Before the noun.
        \\#. fingerprint: 3415841b
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.ox.article"
        \\msgid "the"
        \\msgstr ""
        \\
        \\#. nouns › ox · language data
        \\#. one of m, f, n; null for none
        \\#. fingerprint: 3415841b
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.ox.gender"
        \\msgid "null"
        \\msgstr ""
        \\
        \\#. nouns › ox · language data
        \\#. a text
        \\#. fingerprint: 3415841b
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.ox.cases[0]"
        \\msgid "ox"
        \\msgstr ""
        \\
    , body_of(empty));

    const filled = try changed(arena, empty, &.{
        .{
            "msgctxt \"data.nouns.lamp.article\"\nmsgid \"the\"\nmsgstr \"\"",
            "msgctxt \"data.nouns.lamp.article\"\nmsgid \"the\"\nmsgstr \"die\"",
        },
        .{
            "msgctxt \"data.nouns.lamp.gender\"\nmsgid \"null\"\nmsgstr \"\"",
            "msgctxt \"data.nouns.lamp.gender\"\nmsgid \"null\"\nmsgstr \"f\"",
        },
        .{
            "msgid \"lamp's\"\nmsgstr \"\"",
            "msgid \"lamp's\"\nmsgstr \"Lampen\"",
        },
    });
    try testing.expectEqualStrings(
        \\wrote l10n/de/nouns.ziggy
        \\taken 3, same 0, older 0, fuzzy 0, gone 0
        \\
    , try fixture.import(filled));
    try testing.expectEqualStrings(
        \\{
        \\    "lamp": .{ .article = "die", .cases = ["lamp", "Lampen"], .gender = .f },
        \\}
        \\
    , fixture.overlay);
    try testing.expectEqualStrings(
        \\#. fingerprint: d4d3d48e
        \\msgctxt "data.nouns.lamp.article"
        \\msgid "the"
        \\msgstr "die"
        \\
        \\#. fingerprint: d4d3d48e
        \\msgctxt "data.nouns.lamp.gender"
        \\msgid "null"
        \\msgstr "f"
        \\
        \\#. fingerprint: d4d3d48e
        \\msgctxt "data.nouns.lamp.cases[1]"
        \\msgid "lamp's"
        \\msgstr "Lampen"
        \\
    , body_of(fixture.own));

    // The same again changes nothing, nor does the export of what there is.
    const own = fixture.own;
    const overlay = fixture.overlay;
    for ([_][]const u8{ filled, try fixture.exported() }) |given| {
        try testing.expectEqualStrings(
            "taken 0, same 3, older 0, fuzzy 0, gone 0\n",
            try fixture.import(given),
        );
        try testing.expectEqualStrings(own, fixture.own);
        try testing.expectEqualStrings(overlay, fixture.overlay);
    }

    // What the file has of the story for an element isn't German when the story's changes.
    try fixture.set_table(try changed(arena, nouns, &.{.{ "[\"lamp\"", "[\"lantern\"" }}));
    const later = try fixture.exported();
    const untranslated = "msgid \"lantern\"\nmsgstr \"\"\n";
    try testing.expect(std.mem.indexOf(u8, later, untranslated) != null);
    try testing.expectEqual(3, std.mem.count(u8, later, "#, fuzzy\n"));
}

test "a value that the schema or the story refuses is told, and the others are taken" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena);
    const said = try fixture.import(
        \\msgctxt "data.nouns.lamp.article"
        \\msgid "the"
        \\msgstr "null"
        \\
        \\msgctxt "data.nouns.lamp.gender"
        \\msgid "null"
        \\msgstr "x"
        \\
        \\msgctxt "data.nouns.lamp.cases[1]"
        \\msgid "lamp's"
        \\msgstr "Lampen"
        \\
        \\msgctxt "data.nouns.ox.gender"
        \\msgid "null"
        \\msgstr "die Kuh"
        \\
        \\msgctxt "data.nouns.ox.cases[1]"
        \\msgid "ox"
        \\msgstr "Ochse"
        \\
    );
    try testing.expectEqualStrings(
        \\data.nouns.lamp.article: null for a type that isn't optional
        \\data.nouns.lamp.gender: Gender has no case 'x'
        \\data.nouns.ox.gender: no name, as 'lamp'
        \\wrote l10n/de/nouns.ziggy
        \\taken 1, same 0, older 0, fuzzy 0, gone 1
        \\
    , said);
    try testing.expectEqualStrings(
        \\{
        \\    "lamp": .{ .cases = ["lamp", "Lampen"] },
        \\}
        \\
    , fixture.overlay);
}

test "an entry that changed has all its values fuzzy, until each is looked at" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena);
    fixture.overlay =
        \\// Von Hand.
        \\{
        \\    // Die Lampe.
        \\    "lamp": .{ .article = "die", .cases = ["Lampe", "Lampen"] },
        \\    "ox": .{ .article = "der" },
        \\}
        \\
    ;
    // What only the file has is of the story as it is; an import of nothing keeps that.
    const bare = "msgid \"\"\nmsgstr \"Language: de\\n\"\n";
    try testing.expectEqualStrings(
        "taken 0, same 0, older 0, fuzzy 0, gone 0\n",
        try fixture.import(bare),
    );
    try testing.expectEqual(4, std.mem.count(u8, fixture.own, "msgctxt"));
    try fixture.set_table(try changed(arena, nouns, &.{.{ "\"lamp's\"", "\"lamps\"" }}));
    const exported = try fixture.exported();
    try testing.expectEqual(3, std.mem.count(u8, exported, "#, fuzzy\n"));
    const at = std.mem.indexOf(u8, exported, "msgctxt \"data.nouns.lamp.cases[1]\"").?;
    try testing.expectEqualStrings(
        \\msgctxt "data.nouns.lamp.cases[1]"
        \\msgid "lamps"
        \\msgstr "Lampen"
        \\
        \\#. nouns › ox · language data
        \\#. a text
        \\#. note: Before the noun.
        \\#. fingerprint: 3415841b
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.ox.article"
        \\msgid "the"
        \\msgstr "der"
        \\
        \\#. nouns › ox · language data
        \\#. one of m, f, n; null for none
        \\#. fingerprint: 3415841b
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.ox.gender"
        \\msgid "null"
        \\msgstr ""
        \\
        \\#. nouns › ox · language data
        \\#. a text
        \\#. fingerprint: 3415841b
        \\#: nouns.ziggy
        \\msgctxt "data.nouns.ox.cases[0]"
        \\msgid "ox"
        \\msgstr ""
        \\
    , exported[at..]);

    // The translator looks at one of them, and finds it good: the file stays as it is.
    const mended = try changed(arena, exported, &.{.{
        "#, fuzzy\n#| msgid \"lamp's\"\nmsgctxt \"data.nouns.lamp.cases[1]\"",
        "msgctxt \"data.nouns.lamp.cases[1]\"",
    }});
    const before = fixture.overlay;
    try testing.expectEqualStrings(
        \\taken 1, same 1, older 0, fuzzy 2, gone 0
        \\
    , try fixture.import(mended));
    try testing.expectEqualStrings(before, fixture.overlay);
    try testing.expectEqual(2, std.mem.count(u8, try fixture.exported(), "#, fuzzy\n"));

    // A person looks at the next, in the file; the translator corrects another.
    fixture.overlay = try changed(arena, before, &.{.{ "\"die\"", "\"der\"" }});
    const next = try fixture.exported();
    try testing.expectEqual(1, std.mem.count(u8, next, "#, fuzzy\n"));
    const said = try fixture.import(try changed(arena, next, &.{.{ "msgstr \"der\"\n\n#. " ++
        "nouns › ox · language data\n#. one of", "msgstr \"den\"\n\n#. " ++
        "nouns › ox · language data\n#. one of" }}));
    try testing.expectEqualStrings(
        \\wrote l10n/de/nouns.ziggy, without its comments
        \\taken 1, same 2, older 0, fuzzy 1, gone 0
        \\
    , said);
    try testing.expectEqualStrings(
        \\// Von Hand.
        \\{
        \\    "lamp": .{ .article = "der", .cases = ["Lampe", "Lampen"] },
        \\    "ox": .{ .article = "den" },
        \\}
        \\
    , fixture.overlay);
}
