//! `kreate voice` (voice.zig) on a real folder. Which takes a line has is the runtime's
//! voice_test.zig's.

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
        \\        /// She is tired.
        \\        wren: (dry) | {if coins > 1: "Rich" / Poor}, {@em: you}.
        \\        wren: | {coins} coins.
        \\        | A gull \
        \\        | cries.
        \\    end cue
        \\end area
        \\
    );
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
}

/// The list at `path`, whose rows end as spreadsheets end them.
fn expect_sheet(folder: *Folder, comptime path: []const u8, expected: []const u8) !void {
    const written = try folder.read("story/l10n/voice/" ++ path);
    try testing.expectStringStartsWith(written, compiler.csv.byte_order_mark);
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    for (written[compiler.csv.byte_order_mark.len..]) |byte| {
        if (byte != '\r') try text.writer.writeByte(byte);
    }
    try testing.expectEqualStrings(expected, text.written());
}

const english_wren =
    \\take,text,tone,about,file
    \\DP6PE.1,"""Rich"", *you*.",dry,"pier › look · text 1 of 4
    \\the cue plays once a visit
    \\spoken by Old Wren (dry)
    \\note on the cue: She is tired.",story.krt:8
    \\DP6PE.2,"Poor, *you*.",dry,"pier › look · text 1 of 4
    \\the cue plays once a visit
    \\spoken by Old Wren (dry)
    \\note on the cue: She is tired.",story.krt:8
    \\,[…] coins.,,"without a take: it prints a value that no recording has, […]
    \\pier › look · text 2 of 4
    \\the cue plays once a visit
    \\spoken by Old Wren
    \\note on the cue: She is tired.",story.krt:9
    \\
;
const english_narration =
    \\take,text,tone,about,file
    \\2940T,"A gull ",,"pier › look · text 3 of 4
    \\the cue plays once a visit
    \\note on the cue: She is tired.
    \\the next line goes on from it, without a break",story.krt:10
    \\PGQMK,cries.,,"pier › look · text 4 of 4
    \\the cue plays once a visit
    \\note on the cue: She is tired.",story.krt:11
    \\
;
const german_narration =
    \\take,text,tone,source,about,file
    \\2940T,"Eine Möwe ",,A gull \,"pier › look · text 3 of 4
    \\the cue plays once a visit
    \\note on the cue: She is tired.
    \\the next line goes on from it, without a break",story.krt:10
    \\
;

test "kreate voice: a list for each speaker, written anew" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    const arguments = [_][]const u8{ "voice", "story" };
    try folder.expect_run(&arguments, .failed, "",
        \\kreate: the story's texts have no line IDs: run 'kreate lines'
        \\
    );
    _ = try folder.run(&.{ "lines", "story" });
    // The list of a character that is gone goes, and a recording stays.
    try folder.write("story/l10n/voice/en/characters/gone.csv", "take\r\n");
    try folder.write("story/l10n/voice/en/characters/wren.ogg", "sound");
    try folder.expect_run(&arguments, .ok,
        \\wrote l10n/voice/en: 2 files, 4 takes, 1 line to look at, without a take's name
        \\
    , "");
    try expect_sheet(&folder, "en/characters/wren.csv", english_wren);
    try expect_sheet(&folder, "en/narration.csv", english_narration);
    const gone = folder.read("story/l10n/voice/en/characters/gone.csv");
    try testing.expectError(error.FileNotFound, gone);
    _ = try folder.read("story/l10n/voice/en/characters/wren.ogg");
    _ = try folder.run(&.{ "lines", "story", "--check" });
}

test "kreate voice: a language's takes" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    _ = try folder.run(&.{ "lines", "story" });
    try folder.write("story/l10n/de.po",
        \\msgid ""
        \\msgstr "Language: de\n"
        \\
        \\msgctxt "2940T"
        \\msgid "A gull \\"
        \\msgstr "Eine Möwe \\"
        \\
    );
    try folder.expect_run(&.{ "voice", "--language", "de", "story" }, .ok,
        \\wrote l10n/voice/de: 1 file, 1 take
        \\3 lines of the story left out, as 'de' doesn't translate them
        \\
    , "");
    try expect_sheet(&folder, "de/narration.csv", german_narration);
    try folder.expect_run(&.{ "voice", "story", "--language", "fr" }, .failed, "",
        \\kreate: 'fr' is none of the languages in story.ziggy
        \\
    );
}

test "kreate voice: what it refuses" {
    var folder: Folder = .init();
    defer folder.deinit();
    const usage = "usage: kreate voice [DIR] [--language CODE]\n";
    for ([_][]const []const u8{
        &.{ "voice", "story", "more" },
        &.{ "voice", "--language" },
        &.{ "voice", "--all" },
    }) |arguments| try folder.expect_run(arguments, .usage, "", usage);
    try folder.expect_run(&.{ "voice", "story" }, .failed, "",
        \\kreate: no story at 'story'
        \\
    );
}
