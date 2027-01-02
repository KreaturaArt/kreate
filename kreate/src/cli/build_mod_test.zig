//! A mod's translations from end to end (spec §3.6.9, §10.2.8): `kreate lines`, `export`,
//! `import` and `build` with `--mod`, what a mod's folder may not hold, and the sample mod,
//! samples/mods/deep_winter, played in German with the bundles that the builds write.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

const story =
    \\area pier
    \\    cue look
    \\        | {shop.wares.sign}, {shop.wares.note}.
    \\    end cue
    \\end area
    \\
;
const schema =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: text 12
    \\    sign: bytes,
    \\    /// kreate: plural
    \\    lamp: []bytes,
    \\    /// kreate: text
    \\    note: bytes,
    \\    /// kreate: template Numbers 40
    \\    /// On its label.
    \\    rules: ?bytes,
    \\
    \\    struct Numbers {
    \\        /// How long it burns.
    \\        n: int,
    \\    }
    \\}
    \\
;
const shipped = ".sign = \"Spice\",\n.lamp = [\"lamp\", \"lamps\"],\n.note = \"cheap\",\n";
const winter = ".note = \"cheap\",\n.sign = \"Snow\",\n.lamp = [\"candle\", \"candles\"],\n";

fn write_story(folder: *Folder) !void {
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.krt", story);
    try folder.write("story/shop/wares.ziggy", shipped);
    try folder.write("story/shop/wares.ziggy-schema", schema);
    try folder.write("story/" ++ manifest.path, ".languages = [\"en\", \"de\", \"fr\"],\n");
    try folder.write("story/" ++ manifest.path ++ "-schema", manifest.schema);
    try folder.write("mods/winter/shop/wares.ziggy", winter);
}

const mod = "mods/winter";
const lines = [_][]const u8{ "lines", "story", "--mod", mod };

/// `catalog` with `forms` as the translation of the text whose source has `text`.
fn translate(
    arena: std.mem.Allocator,
    catalog: []const u8,
    text: []const u8,
    before: []const u8,
    after: []const u8,
) ![]const u8 {
    const start = std.mem.indexOf(u8, catalog, text) orelse return error.TestUnexpectedResult;
    const at = std.mem.indexOfPos(u8, catalog, start, before) orelse
        return error.TestUnexpectedResult;
    const rest = catalog[at + before.len ..];
    return std.mem.concat(arena, u8, &.{ catalog[0..at], after, rest });
}

test "kreate build --mod: a mod's texts from its files to its packs" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder);
    const exporting = [_][]const u8{ "export", "de", "story", "--mod", mod, "-o", "de.po" };
    try folder.expect_run(&exporting, .failed, "", "kreate: the mod's texts have no line IDs: " ++
        "run 'kreate lines --mod mods/winter'\n");
    // The note is the story's, in another place of the file.
    try folder.expect_run(&lines, .ok, "wrote l10n/lines.ziggy\n" ++
        "wrote l10n/lines.ziggy-schema\nwrote l10n/story.pot\n2 lines, 0 declarations\n", "");
    try folder.expect_run(&(lines ++ .{"--check"}), .ok, "", "");
    const template = try folder.read(mod ++ "/l10n/story.pot");
    try testing.expect(std.mem.indexOf(u8, template, "cheap") == null);
    try testing.expect(std.mem.indexOf(u8, template, "data 1 of 2 · sign") != null);
    const building = [_][]const u8{ "build", "story", "--mod", mod };
    try folder.expect_run(&building, .ok, "the mod has no catalog yet: 'kreate export CODE " ++
        "--mod mods/winter' gives a language's\n", "");

    try folder.expect_run(&exporting, .ok,
        \\wrote de.po: 2 texts, 2 not translated, 0 fuzzy
        \\
    , "");
    var catalog = try folder.read("de.po");
    catalog = try translate(arena, catalog, "msgid \"candle\"", "msgstr[0] \"\"\nmsgstr[1] \"\"", //
        "msgstr[0] \"Kerze\"\nmsgstr[1] \"Kerzen\"");
    catalog = try translate(arena, catalog, "msgid \"Snow\"", "msgstr \"\"", "msgstr \"Schnee\"");
    try folder.write("de.po", catalog);
    const importing = [_][]const u8{ "import", "de", "de.po", "story", "--mod", mod };
    try folder.expect_run(&importing, .ok,
        \\wrote l10n/de.po
        \\2 translations taken
        \\de: 2 texts, 2 translated, 0 fuzzy, 0 not translated
        \\
    , "");
    try folder.expect_run(&.{ "import", "--check", "story", "--mod", mod }, .ok,
        \\de: 2 texts, 2 translated, 0 fuzzy, 0 not translated
        \\fr: 2 texts, 0 translated, 0 fuzzy, 2 not translated
        \\
    , "");
    try folder.expect_run(&(building ++ .{"--strict"}), .ok, "", "");
    // French has no catalog yet, and so no pack.
    const made = try load_mod(&folder, "mods/winter.kreate.bin");
    try testing.expectEqual(1, made.packs.len);
    try testing.expectEqualStrings("de", made.packs[0].code());
    try testing.expectEqual(2, made.packs[0].parts.texts.len);
    const deflating = building ++ .{ "--compress", "-o", "small.bin" };
    try folder.expect_run(&deflating, .ok, "", "");
    const small = try load_mod(&folder, "small.bin");
    try testing.expectEqualDeep(made.packs[0].parts, small.packs[0].parts);
    const is_smaller = (try folder.read("small.bin")).len <
        (try folder.read("mods/winter.kreate.bin")).len;
    try testing.expect(is_smaller);
    try testing.expectError(error.FileNotFound, folder.read("mods/winter.de.kreate"));
}

test "kreate build --mod: a strict build refuses what a catalog has wrong" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder);
    _ = try folder.run(&lines);
    _ = try folder.run(&.{ "export", "de", "story", "--mod", mod, "-o", mod ++ "/l10n/de.po" });
    const catalog = try folder.read(mod ++ "/l10n/de.po");
    const long = "msgstr \"Schneegestöber\"";
    const changed = try translate(arena, catalog, "msgid \"Snow\"", "msgstr \"\"", long);
    try folder.write(mod ++ "/l10n/de.po", changed);
    const own = std.mem.indexOf(u8, catalog, "\"\nmsgid \"Snow\"").?;
    const line = 2 + std.mem.count(u8, catalog[0..own], "\n");
    const id = catalog[own - 5 .. own];
    const remark = try std.fmt.allocPrint(arena, "l10n/de.po:{d}: {s}: 14 characters: " ++
        "the text may have 12\n", .{ line, id });
    const building = [_][]const u8{ "build", "story", "--mod", mod, "-o", "packs/snow.bin" };
    try folder.expect_run(&(building ++ .{"--strict"}), .failed, "", remark);
    try folder.write("packs/keep", "");
    try folder.expect_run(&building, .ok, "", remark);
    _ = try load_mod(&folder, "packs/snow.bin");
}

test "kreate lines --mod: what is no mod" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_story(&folder);
    try folder.expect_run(&.{ "lines", "story", "--mod", "mods/x" }, .failed, "",
        \\kreate: no mod at 'mods/x'
        \\
    );
    const no_mod = " is no mod: a folder with '.ziggy' files that replace the story's, at their " ++
        "paths\n";
    try folder.write("mods/empty/readme.txt", "x");
    for ([_][]const u8{ "mods/empty", "mods/winter/shop/wares.ziggy", "story/story.krt" }) |path| {
        const said = try std.mem.concat(folder.arena_state.allocator(), u8, &.{
            "kreate: '", path, "'", no_mod,
        });
        try folder.expect_run(&.{ "lines", "story", "--mod", path }, .failed, "", said);
    }
    for ([_][]const u8{ "story", "story/shop" }) |path| {
        const arena = folder.arena_state.allocator();
        const said = try std.fmt.allocPrint(arena, "kreate: the mod '{s}' is in the story's " ++
            "folder, where its files are the story's: put it beside the story\n", .{path});
        try folder.expect_run(&.{ "lines", "story", "--mod", path }, .failed, "", said);
    }
    const wrong = [_][3][]const u8{
        .{ "a.krt", "var a = 1\n", ":1:1: a mod holds data files, and no scripts\n" },
        .{
            "shop/wares.ziggy-schema",
            "$ = Wares\nstruct Wares { sign: bytes }\n",
            ":1:1: a mod's schema must be the story's: a mod can't change one\n",
        },
        .{
            "story.ziggy",
            ".languages = [\"en\"],\n",
            ":1:1: the story has no data file at this path that a mod could replace\n",
        },
        .{ "shop/wares.ziggy", ".sign = \"a\",\n", ":1:1: missing field 'lamp'\n" },
    };
    for (wrong) |file| {
        const path, const bytes, const message = file;
        const arena = folder.arena_state.allocator();
        try folder.write(try std.mem.concat(arena, u8, &.{ "mods/bad/", path }), bytes);
        defer folder.temporary.dir.deleteTree(testing.io, "mods/bad") catch {};
        const said = try std.mem.concat(arena, u8, &.{ "mods/bad/", path, message });
        try folder.expect_run(&.{ "lines", "story", "--mod", "mods/bad" }, .failed, "", said);
    }
    // One with the story's schema beside its file, for an editor, that changes no text.
    try folder.write("mods/same/shop/wares.ziggy", shipped);
    try folder.write("mods/same/shop/wares.ziggy-schema", schema);
    try folder.expect_run(&.{ "lines", "story", "--mod", "mods/same" }, .ok,
        \\the mod changes no text: there is nothing to translate
        \\
    , "");
    try folder.expect_run(&.{ "build", "story", "--mod", "mods/same" }, .ok,
        \\the mod changes no text, so it needs no pack
        \\
    , "");
}

test "kreate export --mod: a text template that a mod changed" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    try write_story(&folder);
    const wares = mod ++ "/shop/wares.ziggy";
    try folder.write(wares, shipped ++ ".rules = \"Burns {m}.\",\n");
    try folder.expect_run(&lines, .failed, "", wares ++
        ":4:18: 'm' is no slot of 'Numbers'\n");
    try folder.write(wares, shipped ++ ".rules = \"Burns {n} {@plural(n): hour / hours}.\",\n");
    _ = try folder.run(&lines);
    const own = mod ++ "/l10n/de.po";
    _ = try folder.run(&.{ "export", "de", "story", "--mod", mod, "-o", own });
    const catalog = try folder.read(own);
    try testing.expect(std.mem.indexOf(u8, catalog, "#. slot n (int): How long") != null);
    try folder.write(own, try translate(arena, catalog, "msgid \"Burns", //
        "msgstr[0] \"\"\nmsgstr[1] \"\"", //
        "msgstr[0] \"Brennt {n} Stunde.\"\nmsgstr[1] \"Brennt {n} Stunden.\""));
    try folder.expect_run(&.{ "import", "--check", "story", "--mod", mod }, .ok,
        \\de: 1 text, 1 translated, 0 fuzzy, 0 not translated
        \\fr: 1 text, 0 translated, 0 fuzzy, 1 not translated
        \\
    , "");
    _ = try folder.run(&.{ "build", "story", "--mod", mod, "--strict" });
    const pack = (try load_mod(&folder, "mods/winter.kreate.bin")).packs[0];
    try testing.expectEqual(1, pack.parts.texts.len);
    const text = pack.form_of(&pack.parts.texts[0], 0);
    const whole = "{@plural(n): Brennt {n} Stunde. / Brennt {n} Stunden.}";
    try testing.expectEqualStrings(whole, text);
}

/// The mod's bundle in `file`.
fn load_mod(folder: *Folder, file: []const u8) !kreate.ModBundle {
    const bytes = try folder.read(file);
    const size = try kreate.ModBundle.memory_bytes(bytes, null);
    const memory = try load_memory(folder.arena_state.allocator(), size);
    return kreate.ModBundle.load(bytes, memory, null);
}

fn load_memory(arena: std.mem.Allocator, bytes: u64) ![]align(kreate.alignment_max) u8 {
    return arena.alignedAlloc(u8, alignment, @intCast(bytes));
}

fn expect_titles(playing: *const kreate.Story, titles: []const []const u8) !void {
    const menu = &playing.run.menu;
    const offered = playing.offered();
    try testing.expectEqual(titles.len, offered.len);
    for (titles, offered) |title, option| {
        try testing.expectEqualStrings(title, menu.text_of(menu.lines[option.title].text));
    }
}

test "the sample mod plays in German" {
    var folder: Folder = .init();
    defer folder.deinit();
    const arena = folder.arena_state.allocator();
    const samples = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, "../samples", arena);
    const stair = try std.fs.path.join(arena, &.{ samples, "stair" });
    const deep_winter = try std.fs.path.join(arena, &.{ samples, "mods/deep_winter" });
    // Its files are as the commands leave them.
    try folder.expect_run(&.{ "lines", stair, "--mod", deep_winter, "--check" }, .ok, "", "");
    _ = try folder.run(&.{ "build", stair, "--strict", "-o", "stair.kreate.bin" });
    _ = try folder.run(&.{ "build", stair, "--mod", deep_winter, "--strict", "-o", "mod.bin" });

    const bytes = try folder.read("stair.kreate.bin");
    const size = try kreate.Bundle.memory_bytes(bytes, null);
    const bundle: kreate.Bundle = try .load(bytes, try load_memory(arena, size), null);
    const linked = bundle.linked;
    const german = bundle.pack("de").?;
    const own = try load_mod(&folder, "mod.bin");

    const playing = try arena.create(kreate.Story);
    const story_memory = try load_memory(arena, kreate.Story.memory_bytes(linked));
    playing.* = try .init(linked, story_memory, .unbound);
    try playing.set_language(german);
    const relics = try std.Io.Dir.cwd().readFileAlloc(
        testing.io,
        "../samples/mods/deep_winter/relics.ziggy",
        arena,
        .unlimited,
    );
    var diagnostic: @import("kreate_data").Diagnostic = .{};
    const data_memory = try load_memory(arena, kreate.Story.data_memory_bytes(relics.len));
    _ = try playing.set_data("relics", relics, data_memory, &diagnostic, &.{});
    try playing.start(playing.find_area("morrow_greets").?, &.{}, &.{ .words = &.{} });
    _ = try playing.step();
    // The mod's own name has no German yet; the other relic's is the story's.
    try expect_titles(playing, &.{ "Nimm: Ice Lantern", "Nimm: Salzamulett" });
    try playing.translate_data("relics", own.packs);
    try expect_titles(playing, &.{ "Nimm: Eislaterne", "Nimm: Salzamulett" });
    _ = try playing.clear_data("relics", &.{});
    try expect_titles(playing, &.{ "Nimm: Laternenglas", "Nimm: Salzamulett" });
}
