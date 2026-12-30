//! A text template on a real folder, from the story to a render in another language (spec
//! §10.1.10, §11.2): `kreate lines`, `export`, `import` and `test`, in each format.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const Folder = @import("folder_testing.zig").Folder;

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: template CardText 60
    \\    /// In the card's box.
    \\    rules: bytes,
    \\    struct CardText {
    \\        /// The damage now.
    \\        damage: int,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

test "a text template from the story to a test in another language" {
    var folder: Folder = .init();
    defer folder.deinit();
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.krt", "");
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
    try folder.write("story/cards.ziggy-schema", cards_schema);
    try folder.write("story/cards.ziggy", "{ \"owl\": .{ .name = \"Owl\", .rules = " ++
        "\"Deal {damage} {@plural(damage): hit / hits}.\\n{summons.name} comes.\" } }\n");
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\2 lines, 0 declarations
        \\
    , "");
    const lock = try folder.read("story/l10n/lines.ziggy");
    const arena = folder.arena_state.allocator();
    var diagnostic: @import("kreate_data").Diagnostic = .{};
    const lines = (try compiler.line_lock.read(arena, lock, &diagnostic)).lines;
    const catalog = try std.fmt.allocPrint(arena,
        \\msgctxt "{s}"
        \\msgid "Owl"
        \\msgstr "Eule"
        \\
        \\msgctxt "{s}"
        \\msgid "Deal {{damage}} hit.\n{{summons.name}} comes."
        \\msgid_plural "Deal {{damage}} hits.\n{{summons.name}} comes."
        \\msgstr[0] "Einer mit {{damage}}.\n{{summons.name}} kommt."
        \\msgstr[1] "{{damage}} Treffer.\n{{summons.name}} kommt."
        \\
    , .{ lines[0].id.text(), lines[1].id.text() });
    try folder.write("back.po", catalog);
    const all = "de: 2 texts, 2 translated, 0 fuzzy, 0 not translated\n";
    try folder.expect_run(&.{ "import", "de", "back.po", "story" }, .ok,
        \\wrote l10n/de.po
        \\2 translations taken
        \\
    ++ all, "");
    try folder.expect_run(&.{ "import", "--check", "story" }, .ok, all, "");
    try folder.write("story/tests/cards.krtest",
        \\expect render cards.owl.rules(damage = 2, summons = .owl) | Deal 2 hits.\nOwl comes.
        \\language de
        \\expect render cards.owl.rules(damage = 2, summons = .owl) | 2 Treffer.\nEule kommt.
        \\expect render cards.owl.rules(damage = 1, summons = .owl) | Einer mit 1.\nEule kommt.
        \\language en
        \\expect render cards.owl.rules(damage = 1, summons = .owl) | Deal 1 hit.\nOwl comes.
        \\
    );
    try folder.expect_run(&.{ "test", "story" }, .ok, "kreate: 1 test passed\n", "");

    // An export with nothing changed imports to the same bytes, whatever its format.
    const merged = try folder.read("story/l10n/de.po");
    const reads_xliff = @import("cli_options").reads_xliff;
    const files = [_][2][]const u8{
        .{ "de.po", "po" },
        .{ "de.csv", "csv" },
        .{ "de.xlf", "xliff" },
    };
    for (files[0..if (reads_xliff) 3 else 2]) |file| {
        const name, const format = file;
        _ = try folder.run(&.{ "export", "de", "story", "--format", format, "-o", name });
        try folder.expect_run(&.{ "import", "de", name, "story" }, .ok,
            \\0 translations taken, 2 as the catalog has it
            \\
        ++ all, "");
        try testing.expectEqualStrings(merged, try folder.read("story/l10n/de.po"));
    }
}
