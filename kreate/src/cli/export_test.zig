//! `kreate export` (export.zig) on a real folder: a language's first catalog, one merged with
//! a story that changed, and what it refuses. What each entry becomes is catalog_test.zig's.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const Folder = @import("folder_testing.zig").Folder;

const story =
    \\area pier
    \\    cue look
    \\        | The tide is out.
    \\        | A gull.
    \\    end cue
    \\end area
    \\
;

const wrote_all = "wrote l10n/lines.ziggy\nwrote l10n/lines.ziggy-schema\n" ++
    "wrote l10n/story.pot\n2 lines, 0 declarations\n";

/// The story with its manifest.
fn write_story(folder: *Folder) !void {
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.krt", story);
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
}

test "kreate export: a first catalog, and one of a story that changed" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    try folder.expect_run(&.{ "lines", "story" }, .ok, wrote_all, "");
    try folder.expect_run(&.{ "export", "de", "story" }, .ok,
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
        \\#. pier › look · text 1 of 2
        \\#. the cue plays once a visit
        \\#: story.krt
        \\msgctxt "51JVG"
        \\msgid "The tide is out."
        \\msgstr ""
        \\
        \\#. pier › look · text 2 of 2
        \\#. the cue plays once a visit
        \\#: story.krt
        \\msgctxt "33NYY"
        \\msgid "A gull."
        \\msgstr ""
        \\
    , "");

    try folder.write("story/l10n/de.po",
        \\msgid ""
        \\msgstr "Language: de\n"
        \\
        \\msgctxt "33NYY"
        \\msgid "A gull."
        \\msgstr "Eine Möwe."
        \\
    );
    const changed = try std.mem.replaceOwned(
        u8,
        folder.arena_state.allocator(),
        story,
        "A gull.",
        "A heron.",
    );
    try folder.write("story/story.krt", changed);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\33NYY changed · pier.look at story.krt:4:9
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    const before = try folder.read("story/l10n/de.po");
    const arguments = [_][]const u8{
        "export", "--format", "po", "-o", "out/de.po", "de", "story/story.krt",
    };
    try folder.expect_run(&arguments, .ok,
        \\wrote out/de.po: 2 texts, 1 not translated, 1 fuzzy
        \\
    , "");
    const catalog = try folder.read("out/de.po");
    try testing.expect(std.mem.indexOf(u8, catalog,
        \\#, fuzzy
        \\#| msgid "A gull."
        \\msgctxt "33NYY"
        \\msgid "A heron."
        \\msgstr "Eine Möwe."
        \\
    ) != null);
    // Only an import writes it.
    try testing.expectEqualStrings(before, try folder.read("story/l10n/de.po"));
}

test "kreate export: what it refuses" {
    var folder: Folder = .init();
    defer folder.deinit();
    const usage = "usage: kreate export CODE [DIR] [--mod MOD] [--format po|csv|xliff] [-o FILE]\n";
    for ([_][]const []const u8{
        &.{"export"},
        &.{ "export", "de", "story", "more" },
        &.{ "export", "de", "--format", "doc" },
        &.{ "export", "de", "-o" },
    }) |arguments| try folder.expect_run(arguments, .usage, "", usage);
    const arguments = [_][]const u8{ "export", "de", "story" };
    try folder.expect_run(&arguments, .failed, "", "kreate: no story at 'story'\n");
    try write_story(&folder);
    try folder.expect_run(&arguments, .failed, "",
        \\kreate: the story's texts have no line IDs: run 'kreate lines'
        \\
    );
    try folder.expect_run(&.{ "lines", "story" }, .ok, wrote_all, "");
    try folder.expect_run(&.{ "export", "en", "story" }, .failed, "",
        \\kreate: 'en' is the language the story is written in
        \\
    );
    try folder.expect_run(&.{ "export", "de_AT", "story" }, .failed, "",
        \\kreate: 'de_AT' is none of the languages in story.ziggy
        \\
    );
    try folder.write("story/l10n/de.po", "msgid \"\"\nmsgtxt \"\"\n");
    try folder.expect_run(&arguments, .failed, "",
        \\l10n/de.po:2:1: 'msgtxt' is no keyword of a catalog
        \\
    );
    try folder.write("story/l10n/de.po", "");
    try folder.write("story/story.krt",
        \\area pier
        \\    cue look
        \\        | New.
        \\    end cue
        \\end area
        \\
    );
    try folder.expect_run(&arguments, .failed, "",
        \\story.krt:3:9: a text without a line ID: run 'kreate lines'
        \\
    );
}
