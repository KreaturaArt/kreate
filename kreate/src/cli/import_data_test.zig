//! A language's data on a real folder (spec §10.1.7): `kreate export` writes its values, and
//! `kreate import` the files that the game reads. What becomes of each value is
//! grammar_catalog_test.zig's.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const Folder = @import("folder_testing.zig").Folder;

const nouns =
    \\{
    \\    "bell": .{ .the = "the bell", .weight = 3 },
    \\    "lantern": .{ .the = "the lantern", .weight = 1 },
    \\}
    \\
;

/// A story in English, German and Austria's, which has a table that German has its own of.
fn write_story(folder: *Folder) !void {
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.krt",
        \\function the(noun) = @field(nouns, noun, "the")
        \\area fair
        \\    cue look
        \\        | You see {the("lantern")}.
        \\    end cue
        \\end area
        \\
    );
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\", \"de_AT\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
    try folder.write("story/nouns.ziggy", nouns);
    try folder.write("story/nouns.ziggy-schema",
        \\$ = {:}Noun
        \\struct Noun {
        \\    the: bytes,
        \\    weight: int,
        \\}
        \\
    );
    try folder.write("story/l10n/de/nouns.ziggy", "// Die Hauptwörter.\n");
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\1 line, 0 declarations
        \\
    , "");
}

/// Exports to `name`, and writes there `to` for `from`.
fn export_changed(
    folder: *Folder,
    code: []const u8,
    name: []const u8,
    changes: []const [2][]const u8,
) !void {
    const arena = folder.arena_state.allocator();
    const format = if (std.mem.endsWith(u8, name, ".xlf")) "xliff" else name[name.len - 3 ..];
    const is_po = std.mem.endsWith(u8, name, ".po");
    const said = try folder.run(&.{
        "export", code, "story", "--format", if (is_po) "po" else format, "-o", name,
    });
    try testing.expect(std.mem.startsWith(u8, said, "wrote "));
    var text = try folder.read(name);
    for (changes) |change| {
        try testing.expectEqual(1, std.mem.count(u8, text, change[0]));
        text = try std.mem.replaceOwned(u8, arena, text, change[0], change[1]);
    }
    try folder.write(name, text);
}

test "§10.1.7: an export's values come back as the file the game reads" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    try export_changed(&folder, "de", "de.po", &.{
        .{ "(\\\"lantern\\\")}.\"\nmsgstr \"\"", "(\\\"lantern\\\")}.\"\n" ++
            "msgstr \"Du siehst {the(\\\"lantern\\\")}.\"" },
        .{ "msgid \"the lantern\"\nmsgstr \"\"", "msgid \"the lantern\"\nmsgstr \"die Laterne\"" },
        .{ "msgid \"the bell\"\nmsgstr \"\"", "msgid \"the bell\"\nmsgstr \"die Glocke\"" },
        .{ "msgid \"3\"\nmsgstr \"\"", "msgid \"3\"\nmsgstr \"drei\"" },
    });
    const importing = [_][]const u8{ "import", "de", "de.po", "story" };
    try folder.expect_run(&importing, .failed,
        \\wrote l10n/de/nouns.ziggy
        \\wrote l10n/de.po
        \\3 translations taken, 1 refused
        \\de: 5 texts, 3 translated, 0 fuzzy, 2 not translated
        \\
    ,
        \\de.po:32: data.nouns.bell.weight: no number, 'true' or 'false'
        \\
    );
    try testing.expectEqualStrings(
        \\// Die Hauptwörter.
        \\{
        \\    "bell": .{ .the = "die Glocke" },
        \\    "lantern": .{ .the = "die Laterne" },
        \\}
        \\
    , try folder.read("story/l10n/de/nouns.ziggy"));

    // The game prints it, for each language its own.
    try folder.write("story/tests/fair.krtest",
        \\start fair
        \\expect | You see the lantern.
        \\expect ended
        \\language de
        \\start fair
        \\expect | Du siehst die Laterne.
        \\
    );
    try folder.expect_run(&.{ "test", "story" }, .ok, "kreate: 1 test passed\n", "");

    // An export with nothing changed imports to the same bytes, whatever its format.
    const catalog = try folder.read("story/l10n/de.po");
    const overlay = try folder.read("story/l10n/de/nouns.ziggy");
    const reads_xliff = @import("cli_options").reads_xliff;
    const names = [_][]const u8{ "de.po", "de.csv", "de.xlf" };
    for (names[0..if (reads_xliff) 3 else 2]) |name| {
        try export_changed(&folder, "de", name, &.{});
        try folder.expect_run(&.{ "import", "de", name, "story" }, .ok,
            \\0 translations taken, 3 as the catalog has it
            \\de: 5 texts, 3 translated, 0 fuzzy, 2 not translated
            \\
        , "");
        try testing.expectEqualStrings(catalog, try folder.read("story/l10n/de.po"));
        try testing.expectEqualStrings(overlay, try folder.read("story/l10n/de/nouns.ziggy"));
    }

    // Austria's own file has what differs from German.
    try export_changed(&folder, "de_AT", "at.csv", &.{
        .{ "the bell,", "the bell,s Glockerl" },
    });
    try folder.expect_run(&.{ "import", "de_AT", "at.csv", "story" }, .ok,
        \\wrote l10n/de_AT/nouns.ziggy
        \\wrote l10n/de_AT.po
        \\1 translation taken
        \\de_AT: 5 texts, 1 translated, 0 fuzzy, 4 not translated
        \\
    , "");
    try testing.expectEqualStrings(
        \\{
        \\    "bell": .{ .the = "s Glockerl" },
        \\}
        \\
    , try folder.read("story/l10n/de_AT/nouns.ziggy"));
}

test "§10.2.5: an entry that changed has its values fuzzy, and a file with a fault is told" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder);
    try folder.write("story/l10n/de/nouns.ziggy",
        \\{
        \\    // Aus Messing.
        \\    "bell": .{ .the = "die Glocke", .weight = 3 },
        \\    "lantern": .{ .the = "die Laterne", .weight = 1 },
        \\}
        \\
    );
    const checking = [_][]const u8{ "import", "--check", "story" };
    try folder.expect_run(&checking, .ok,
        \\de: 5 texts, 4 translated, 0 fuzzy, 1 not translated
        \\de_AT: 5 texts, 0 translated, 0 fuzzy, 5 not translated
        \\
    , "");
    // An import, of whatever it is, writes down what they were made from.
    try export_changed(&folder, "de", "de.po", &.{});
    const importing = [_][]const u8{ "import", "de", "de.po", "story" };
    try folder.expect_run(&importing, .ok,
        \\wrote l10n/de.po
        \\0 translations taken, 4 as the catalog has it
        \\de: 5 texts, 4 translated, 0 fuzzy, 1 not translated
        \\
    , "");

    const heavier = try std.mem.replaceOwned(u8, arena, nouns, "= 3", "= 4");
    try folder.write("story/nouns.ziggy", heavier);
    try folder.expect_run(&checking, .failed, "", "kreate: the data that a language has its " ++
        "own of changed: run 'kreate lines'\n");
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\source changed · nouns.bell at nouns.ziggy:2:5
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    try folder.expect_run(&checking, .ok,
        \\de: 5 texts, 2 translated, 2 fuzzy, 1 not translated
        \\de_AT: 5 texts, 0 translated, 0 fuzzy, 5 not translated
        \\
    , "");
    try folder.expect_run(&.{ "build", "story", "--strict", "-o", "story.kreate.bin" }, .failed, "",
        \\l10n/de.po:14: a strict build refuses data.nouns.bell.the: the text has changed since
        \\l10n/de.po:19: a strict build refuses data.nouns.bell.weight: the text has changed since
        \\
    );

    const weight = "#, fuzzy\n#| msgid \"3\"\nmsgctxt \"data.nouns.bell.weight\"\n" ++
        "msgid \"4\"\nmsgstr \"";
    try export_changed(&folder, "de", "de.po", &.{
        .{ weight ++ "3", "msgctxt \"data.nouns.bell.weight\"\nmsgid \"4\"\nmsgstr \"4" },
    });
    try folder.expect_run(&importing, .ok,
        \\wrote l10n/de/nouns.ziggy, without the comments among its values
        \\wrote l10n/de.po
        \\1 translation taken, 2 as the catalog has it, 1 fuzzy
        \\de: 5 texts, 3 translated, 1 fuzzy, 1 not translated
        \\
    , "");

    try folder.write("story/l10n/de/nouns.ziggy", "{\n    \"bell\": .{ .the = 4 },\n}\n");
    try folder.expect_run(&checking, .failed, "",
        \\l10n/de/nouns.ziggy:2:23: expected a string, found an int
        \\
    );
}
