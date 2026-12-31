//! `kreate import` (import.zig) on a real folder: a translation that comes back, one with
//! faults, and the check for CI. What becomes of each entry is catalog_import_test.zig's.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;

const story =
    \\var coins = "three"
    \\area pier
    \\    cue look
    \\        | The tide is out.
    \\        | {coins} coins.
    \\    end cue
    \\end area
    \\
;

const wrote_all = "wrote l10n/lines.ziggy\nwrote l10n/lines.ziggy-schema\n" ++
    "wrote l10n/story.pot\n2 lines, 0 declarations\n";

fn write_story(folder: *Folder, languages: []const u8) !void {
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.krt", story);
    try folder.write("story/" ++ manifest.path, languages);
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
    try folder.expect_run(&.{ "lines", "story" }, .ok, wrote_all, "");
}

test "kreate import: a translation comes back" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder, ".languages = [\"en\", \"de\", \"cs\"],\n");
    const exporting = [_][]const u8{ "export", "de", "story", "-o", "de.po" };
    try folder.expect_run(&exporting, .ok,
        \\wrote de.po: 2 texts, 2 not translated, 0 fuzzy
        \\
    , "");
    // Nothing is translated, so there is nothing to write.
    const importing = [_][]const u8{ "import", "de", "de.po", "story" };
    try folder.expect_run(&importing, .ok,
        \\0 translations taken
        \\de: 2 texts, 0 translated, 0 fuzzy, 2 not translated
        \\
    , "");
    try testing.expectError(error.FileNotFound, folder.read("story/l10n/de.po"));
    const empty = try folder.read("de.po");
    const tide = "msgid \"The tide is out.\"\nmsgstr \"";
    const coins = "msgid \"{coins} coins.\"\nmsgstr \"";
    const half = try std.mem.replaceOwned(u8, arena, empty, tide, tide ++ "Es ist Ebbe.");
    try folder.write("de.po", try std.mem.replaceOwned(u8, arena, half, coins, coins ++ "{x}"));
    try folder.expect_run(&importing, .failed,
        \\wrote l10n/de.po
        \\1 translation taken, 1 refused
        \\de: 2 texts, 1 translated, 0 fuzzy, 1 not translated
        \\
    ,
        \\de.po:23: 2EMTF: 'x' is not declared
        \\
    );
    const catalog = try folder.read("story/l10n/de.po");
    try folder.write("de.po", try std.mem.replaceOwned(u8, arena, half, coins, coins ++ "Geld"));
    try folder.expect_run(&importing, .ok,
        \\de.po:23: 2EMTF: '{coins}' of the text isn't in the translation
        \\wrote l10n/de.po
        \\1 translation taken, 1 as the catalog has it
        \\de: 2 texts, 2 translated, 0 fuzzy, 0 not translated
        \\
    , "");
    try testing.expect(!std.mem.eql(u8, catalog, try folder.read("story/l10n/de.po")));
    try folder.expect_run(&.{ "import", "--check", "story" }, .ok,
        \\l10n/de.po:17: 2EMTF: '{coins}' of the text isn't in the translation
        \\de: 2 texts, 2 translated, 0 fuzzy, 0 not translated
        \\cs: 2 texts, 0 translated, 0 fuzzy, 2 not translated
        \\
    , "");
    // An export with nothing changed imports to the same bytes.
    const whole = try folder.read("story/l10n/de.po");
    try folder.expect_run(&exporting, .ok,
        \\wrote de.po: 2 texts, 0 not translated, 0 fuzzy
        \\
    , "");
    try folder.expect_run(&importing, .ok,
        \\de.po:23: 2EMTF: '{coins}' of the text isn't in the translation
        \\0 translations taken, 2 as the catalog has it
        \\de: 2 texts, 2 translated, 0 fuzzy, 0 not translated
        \\
    , "");
    try testing.expectEqualStrings(whole, try folder.read("story/l10n/de.po"));
    // A number can't be left out.
    const counted = try std.mem.replaceOwned(u8, arena, story, "\"three\"", "3");
    try folder.write("story/story.krt", counted);
    try folder.expect_run(&.{ "import", "--check", "story" }, .failed,
        \\de: 2 texts, 2 translated, 0 fuzzy, 0 not translated
        \\cs: 2 texts, 0 translated, 0 fuzzy, 2 not translated
        \\
    ,
        \\l10n/de.po:17: 2EMTF: '{coins}' isn't in the translation, and a number can't be left out
        \\
    );
}

test "kreate import: what it refuses changes nothing" {
    var folder: Folder = .init();
    defer folder.deinit();
    const usage = "usage: kreate import CODE FILE [DIR] [--mod MOD]\n" ++
        "       kreate import --check [DIR] [--mod MOD]\n";
    for ([_][]const []const u8{
        &.{"import"},
        &.{ "import", "de" },
        &.{ "import", "de", "de.po", "story", "more" },
        &.{ "import", "--check", "story", "more" },
        &.{ "import", "--force", "de", "de.po" },
    }) |arguments| try folder.expect_run(arguments, .usage, "", usage);
    try write_story(&folder, ".languages = [\"en\", \"de\"],\n");
    const importing = [_][]const u8{ "import", "de", "de.po", "story" };
    try folder.expect_run(&importing, .failed, "", "kreate: no file 'de.po'\n");
    const own = "msgctxt \"51JVG\"\nmsgid \"The tide is out.\"\nmsgstr \"Ebbe.\"\n";
    try folder.write("story/l10n/de.po", own);
    try folder.write("de.po", own ++ "msgtxt");
    try folder.expect_run(&importing, .failed, "",
        \\de.po:4:1: 'msgtxt' is no keyword of a catalog
        \\
    );
    const french = "msgid \"\"\nmsgstr \"Language: fr\\n\"\n\n";
    try folder.write("de.po", french ++ own);
    try folder.expect_run(&importing, .failed, "",
        \\de.po:1: a catalog of 'fr', not of 'de'
        \\
    );
    try testing.expectEqualStrings(own, try folder.read("story/l10n/de.po"));
    try folder.expect_run(&.{ "import", "en", "de.po", "story" }, .failed, "",
        \\kreate: 'en' is the language the story is written in
        \\
    );
}

test "kreate import --check: a fault fails, and what the story left behind doesn't" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder, ".languages = [\"en\", \"de\", \"fr\"],\n");
    const own = "msgctxt \"2EMTF\"\nmsgid \"{coins} coins.\"\nmsgstr \"{coins} {@em: Münzen}\"\n";
    try folder.write("story/l10n/de.po", own);
    try folder.write("story/l10n/fr.po", "msgid");
    const checking = [_][]const u8{ "import", "--check", "story" };
    try folder.expect_run(&checking, .failed,
        \\de: 2 texts, 1 translated, 0 fuzzy, 1 not translated
        \\
    ,
        \\l10n/de.po:2: 2EMTF: the text has no '{@em: …}'
        \\l10n/fr.po:1:1: no string follows 'msgid'
        \\
    );
    // The writer renames the variable: that is no fault of theirs, nor of the translator's.
    const if_only = try std.mem.replaceOwned(u8, arena, own, "@em: ", "if 1 == 1: ");
    try folder.write("story/l10n/de.po", if_only);
    try folder.write("story/l10n/fr.po", "");
    const renamed = try std.mem.replaceOwned(u8, arena, story, "coins", "money");
    try folder.write("story/story.krt", renamed);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\2EMTF changed · pier.look at story.krt:5:9
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    try folder.expect_run(&checking, .ok,
        \\l10n/de.po:2: 2EMTF: the old translation no longer fits: 'coins' is not declared
        \\de: 2 texts, 0 translated, 1 fuzzy, 1 not translated
        \\fr: 2 texts, 0 translated, 0 fuzzy, 2 not translated
        \\
    , "");
    // A limit that can't be held to is told where it stands.
    const limited = "is out.\n        # length_max: long\n";
    const wrong = try std.mem.replaceOwned(u8, arena, renamed, "is out.\n", limited);
    try folder.write("story/story.krt", wrong);
    try folder.expect_run(&checking, .failed,
        \\l10n/de.po:2: 2EMTF: the old translation no longer fits: 'coins' is not declared
        \\de: 2 texts, 0 translated, 1 fuzzy, 1 not translated
        \\fr: 2 texts, 0 translated, 0 fuzzy, 2 not translated
        \\
    ,
        \\story.krt:4:9: its 'length_max' is no whole number
        \\
    );
}

test "kreate import --check: the German that samples/cabin/ is committed with is whole" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    var out: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = .cwd(),
        .out = &out.writer,
        .err = &out.writer,
    };
    const status = cli.run(&context, &.{ "import", "--check", "../samples/cabin" });
    try testing.expectEqualStrings(
        \\de: 52 texts, 52 translated, 0 fuzzy, 0 not translated
        \\
    , out.written());
    try testing.expectEqual(.ok, status);
    // It has the example of spec §10.1.6.4: another function for the card that is eaten.
    const german = try std.Io.Dir.cwd().readFileAlloc(
        testing.io,
        "../samples/cabin/l10n/de.po",
        arena,
        .unlimited,
    );
    const eaten = "msgid \"{card_name(spent)} goes quietly.\"\n" ++
        "msgstr \"Der Tisch frisst {akk(spent)}.\"\n";
    try testing.expect(std.mem.indexOf(u8, german, eaten) != null);
}

test "kreate import: a sheet comes back" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder, ".languages = [\"en\", \"de\"],\n");
    const exporting = [_][]const u8{ "export", "de", "story", "--format", "csv", "-o", "de.csv" };
    try folder.expect_run(&exporting, .ok,
        \\wrote de.csv: 2 texts, 2 not translated, 0 fuzzy
        \\
    , "");
    const empty = try folder.read("de.csv");
    const importing = [_][]const u8{ "import", "de", "de.csv", "story" };
    const tide = "The tide is out.,";
    const filled = try std.mem.replaceOwned(u8, arena, empty, tide, tide ++ "Es ist Ebbe.");
    const coins = "{coins} coins.,";
    try folder.write("de.csv", try std.mem.replaceOwned(u8, arena, filled, coins, coins ++ "{x}"));
    try folder.expect_run(&importing, .failed,
        \\wrote l10n/de.po
        \\1 translation taken, 1 refused
        \\de: 2 texts, 1 translated, 0 fuzzy, 1 not translated
        \\
    ,
        \\de.csv:4: 2EMTF: 'x' is not declared
        \\
    );
    // An export with nothing changed imports to the same bytes.
    const catalog = try folder.read("story/l10n/de.po");
    try folder.expect_run(&exporting, .ok,
        \\wrote de.csv: 2 texts, 1 not translated, 0 fuzzy
        \\
    , "");
    try folder.expect_run(&importing, .ok,
        \\0 translations taken, 1 as the catalog has it
        \\de: 2 texts, 1 translated, 0 fuzzy, 1 not translated
        \\
    , "");
    try testing.expectEqualStrings(catalog, try folder.read("story/l10n/de.po"));
    try folder.write("de.csv", "id,source\n");
    try folder.expect_run(&importing, .failed, "",
        \\de.csv:1:1: no column of the first row is named 'translation'
        \\
    );
}

test "kreate import: a file of a translation tool comes back" {
    if (!@import("cli_options").reads_xliff) return error.SkipZigTest;
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder, ".languages = [\"en\", \"de\"],\n");
    const exporting = [_][]const u8{
        "export", "de", "story", "--format", "xliff", "-o", "de.xlf",
    };
    try folder.expect_run(&exporting, .ok,
        \\wrote de.xlf: 2 texts, 2 not translated, 0 fuzzy
        \\
    , "");
    const empty = try folder.read("de.xlf");
    const tide = "<source>The tide is out.</source>";
    try folder.write("de.xlf", try std.mem.replaceOwned(u8, arena, empty, tide, tide ++
        "<target>Es ist Ebbe.</target>"));
    const importing = [_][]const u8{ "import", "de", "de.xlf", "story" };
    try folder.expect_run(&importing, .ok,
        \\wrote l10n/de.po
        \\1 translation taken
        \\de: 2 texts, 1 translated, 0 fuzzy, 1 not translated
        \\
    , "");
    // An export with nothing changed imports to the same bytes.
    const catalog = try folder.read("story/l10n/de.po");
    try folder.expect_run(&exporting, .ok,
        \\wrote de.xlf: 2 texts, 1 not translated, 0 fuzzy
        \\
    , "");
    try folder.expect_run(&importing, .ok,
        \\0 translations taken, 1 as the catalog has it
        \\de: 2 texts, 1 translated, 0 fuzzy, 1 not translated
        \\
    , "");
    try testing.expectEqualStrings(catalog, try folder.read("story/l10n/de.po"));
    try folder.write("de.xlf", "<!DOCTYPE xliff>");
    try folder.expect_run(&importing, .failed, "",
        \\de.xlf:1:1: an XLIFF file has no DTD: kreate reads none
        \\
    );
}
