//! `kreate stats` (stats.zig) on a real folder. What counts is word_count.zig's and
//! story_stats.zig's.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const Folder = @import("folder_testing.zig").Folder;

const manifest = compiler.story_templates.manifest;

fn write_story(folder: *Folder) !void {
    try folder.write("story/story.krt",
        \\var coins = 2
        \\character wren
        \\    | Old Wren
        \\end character
        \\area pier
        \\    cue look
        \\        wren: | You have {coins} {@plural(coins): coin / coins}.
        \\        | The sea is calm.
        \\    end cue
        \\end area
        \\
    );
    try folder.write("story/town/inn.krt",
        \\area rest
        \\    cue sleep
        \\        wren: | Sleep well.
        \\    end cue
        \\end area
        \\
    );
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
}

const english =
    \\texts               number    words  characters
    \\lines                    3       10          47
    \\characters' names        1        2           8
    \\in all                   4       12          55
    \\
    \\lines spoken by     number    words  characters
    \\nobody                   1        4          16
    \\wren                     2        6          31
    \\
    \\folders             number    words  characters
    \\town/                    1        2          11
    \\
    \\2 areas, 2 cues, 0 options, 0 functions, 0 routines, 1 variable
    \\
;
const german =
    \\texts               number    words  characters   in de        words  characters
    \\lines                    3       10          47     60 %          6          37
    \\characters' names        1        2           8      0 %          0           0
    \\in all                   4       12          55     50 %          6          37
    \\
    \\lines spoken by     number    words  characters   in de        words  characters
    \\nobody                   1        4          16      0 %          0           0
    \\wren                     2        6          31    100 %          6          37
    \\
    \\folders             number    words  characters   in de        words  characters
    \\town/                    1        2          11    100 %          2          12
    \\
    \\2 areas, 2 cues, 0 options, 0 functions, 0 routines, 1 variable
    \\
;

test "the numbers of a story, and of its translation" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    try testing.expectEqualStrings(english, try folder.run(&.{ "stats", "story" }));
    try folder.expect_run(&.{ "stats", "story", "--language", "de" }, .failed, "", "kreate: " ++
        "the story's texts have no line IDs: run 'kreate lines'\n");

    _ = try folder.run(&.{ "lines", "story" });
    _ = try folder.run(&.{ "export", "de", "story", "-o", "de.po" });
    const exported = try folder.read("de.po");
    const arena = folder.arena_state.allocator();
    const counted = try std.mem.replaceOwned(u8, arena, exported,
        \\msgstr[0] ""
        \\msgstr[1] ""
    ,
        \\msgstr[0] "Du hast {coins} Taler."
        \\msgstr[1] "Du hast {coins} Talerchen."
    );
    const whole = try std.mem.replaceOwned(u8, arena, counted,
        \\msgid "Sleep well."
        \\msgstr ""
    ,
        \\msgid "Sleep well."
        \\msgstr "Schlaf schön"
    );
    try folder.write("de.po", whole);
    _ = try folder.run(&.{ "import", "de", "de.po", "story" });
    try testing.expectEqualStrings(
        german,
        try folder.run(&.{ "stats", "story", "--language", "de" }),
    );
    // The language that it is written in has no catalog.
    try testing.expectEqualStrings(
        english,
        try folder.run(&.{ "stats", "--language", "en", "story" }),
    );
}

test "a command line that 'kreate stats' doesn't take" {
    var folder: Folder = .init();
    defer folder.deinit();
    const usage = "usage: kreate stats [DIR] [--language CODE]\n";
    try folder.expect_run(&.{ "stats", "a", "b" }, .usage, "", usage);
    try folder.expect_run(&.{ "stats", "--language" }, .usage, "", usage);
}

test "a language that the story hasn't got" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    _ = try folder.run(&.{ "lines", "story" });
    try folder.expect_run(&.{ "stats", "story", "--language", "fr" }, .failed, "", "kreate: " ++
        "'fr' is none of the languages in story.ziggy\n");
}
