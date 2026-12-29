//! `language` in story tests and `kreate play --language` (pack_shelf.zig, spec §10.5,
//! §11.2.3): the packs come from the story's catalogs, and only when they are asked for.

const std = @import("std");
const testing = std.testing;
const Folder = @import("folder_testing.zig").Folder;

const script = "area a\n    cue c again\n        | Hello.\n    end cue\nend area\n";
const english = "start a\nexpect | Hello.\n";
/// A story in two languages, whose lock file gives its text an ID.
fn folder_of() !Folder {
    var folder: Folder = .init();
    errdefer folder.deinit();
    try folder.write("story.krt", script);
    try folder.write("story.ziggy", ".{ .languages = [\"en\", \"de\"] }\n");
    const schema = @import("compiler").story_templates.manifest.schema;
    try folder.write("story.ziggy-schema", schema);
    return folder;
}

test "kreate test: a language without a catalog prints the source, a wrong code is a failure" {
    var folder = try folder_of();
    defer folder.deinit();
    try folder.write("tests/a.krtest", "language de\n" ++ english ++ "language en\n" ++ english);
    try folder.expect_run(&.{ "test", "." }, .ok, "kreate: 1 test passed\n", "");
    try folder.write("tests/a.krtest", english ++ "language fr\n");
    const wrong =
        \\./tests/a.krtest:3: 'fr' is no language of the story's
        \\kreate: 1 of 1 tests failed
        \\
    ;
    try folder.expect_run(&.{ "test", "." }, .failed, wrong, "");
    const no_french = "kreate: 'fr' is no language of '.'\n";
    try folder.expect_run(&.{ "play", ".", "--language", "fr" }, .failed, "", no_french);
}

test "kreate test: a broken catalog fails the tests that switch to it, and says so once" {
    var folder = try folder_of();
    defer folder.deinit();
    try folder.write("l10n/de.po", "msgid \"\nmsgstr \"\"\n");
    try folder.write("tests/a.krtest", english);
    try folder.expect_run(&.{ "test", "." }, .ok, "kreate: 1 test passed\n", "");
    try folder.write("tests/b.krtest", "language de\n" ++ english ++ "language de\n");
    const broken = "l10n/de.po:1:1: a string that doesn't end: no '\"' closes it\n";
    const failed =
        \\./tests/b.krtest:1: there is no pack of the language 'de'
        \\./tests/b.krtest:4: there is no pack of the language 'de'
        \\kreate: 1 of 2 tests failed
        \\
    ;
    try folder.expect_run(&.{ "test", "." }, .failed, failed, broken);
    const played = "> language de\nthere is no pack of the language 'de'\n";
    try folder.expect_run(&.{ "play", ".", "--language", "de" }, .failed, played, broken);
}
