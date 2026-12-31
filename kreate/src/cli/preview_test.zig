//! `kreate preview` (preview.zig) on a real folder. What a file becomes is
//! story_preview_test.zig's.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const Folder = @import("folder_testing.zig").Folder;

test "kreate preview: a folder that is written anew" {
    var folder: Folder = .init();
    defer folder.deinit();
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.krt", "area pier\n    cue look\n        | A gull.\n" ++
        "    end cue\nend area\n");
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
    const arguments = [_][]const u8{ "preview", "de", "story" };
    try folder.expect_run(&arguments, .failed, "",
        \\kreate: the story's texts have no line IDs: run 'kreate lines'
        \\
    );
    _ = try folder.run(&.{ "lines", "story" });
    try folder.write("story/l10n/preview/de/gone.krt", "");
    try folder.write("story/l10n/preview/fr/story.krt", "");
    try folder.write("story/l10n/de.po",
        \\msgid ""
        \\msgstr "Language: de\n"
        \\
        \\msgctxt "33NYY"
        \\msgid "A gull."
        \\msgstr "Eine Möwe."
        \\
    );
    try folder.expect_run(&arguments, .ok,
        \\wrote l10n/preview/de: 1 file, 1 of 1 texts translated
        \\
    , "");
    try testing.expectEqualStrings(
        \\// Written by `kreate preview de`, which writes it anew: change nothing here.
        \\area pier
        \\    cue look
        \\        // 33NYY: A gull.
        \\        | Eine Möwe.
        \\    end cue
        \\end area
        \\
    , try folder.read("story/l10n/preview/de/story.krt"));
    const gone = folder.read("story/l10n/preview/de/gone.krt");
    try testing.expectError(error.FileNotFound, gone);
    // Another language's stays, and nothing of the story reads one.
    _ = try folder.read("story/l10n/preview/fr/story.krt");
    _ = try folder.run(&.{ "lines", "story", "--check" });
}

test "kreate preview: what it refuses" {
    var folder: Folder = .init();
    defer folder.deinit();
    const usage = "usage: kreate preview CODE [DIR]\n";
    for ([_][]const []const u8{
        &.{"preview"},
        &.{ "preview", "de", "story", "more" },
        &.{ "preview", "de", "--all" },
    }) |arguments| try folder.expect_run(arguments, .usage, "", usage);
    const arguments = [_][]const u8{ "preview", "de", "story" };
    try folder.expect_run(&arguments, .failed, "", "kreate: no story at 'story'\n");
}
