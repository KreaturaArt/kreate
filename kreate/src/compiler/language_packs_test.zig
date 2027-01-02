//! The packs of a story's languages (language_packs.zig): which translation each line shows,
//! and what a build says of the catalogs.

const std = @import("std");
const testing = std.testing;
const linked_image = @import("linked_image.zig");
const memory_carver = @import("memory_carver.zig");
const pack_image = @import("pack_image.zig");
const pack_testing = @import("pack_testing.zig");

const Fixture = pack_testing.Fixture;
const Pack = pack_image.Pack;

fn expect_lines(fixture: *Fixture, bytes: []const u8, expected: []const u8) !void {
    const pack = try fixture.load(bytes);
    var written: std.Io.Writer.Allocating = .init(fixture.arena);
    try pack_testing.write_lines(&pack, &written.writer);
    try testing.expectEqualStrings(expected, written.written());
}

fn expect_remarks(fixture: *const Fixture, expected: []const u8) !void {
    var written: std.Io.Writer.Allocating = .init(fixture.arena);
    for (fixture.remarks.items) |*remark| {
        try written.writer.print("{t}: ", .{remark.kind});
        try remark.write(&written.writer);
    }
    try testing.expectEqualStrings(expected, written.written());
}

test "a pack has the translated lines in the place of the story's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    try fixture.translate("de", &pack_testing.german);
    const bytes = try fixture.pack_bytes("de");
    try expect_remarks(&fixture, "");
    try expect_lines(&fixture, bytes,
        \\de: Die Möwe
        \\de: {load coins:{load coins} Münze./{load coins} Münzen.}
        \\de: Es {site 1:fliegt/taucht} und {site 0:schreit/lacht} die Möwe.
        \\de: tip: Kauf es
        \\de: {load data_file.the_hare} zu {load coins}{load coins, integer 2, greater:gut/} Münzen.
        \\de: Es ist {load tide}.
        \\de: Gehen{load data_file.hare_name, text "Hase", equal:!}
        \\
    );
    const pack = try fixture.load(bytes);
    try testing.expectEqual(1, pack.parts.languages.len);
    // The story has the path of `hare_name`, and not that of `the_hare`.
    try testing.expectEqual(1, pack.parts.paths.len);
    try testing.expectEqual(1, pack.parts.path_steps.len);
    try testing.expectEqualStrings("the_hare", string_at(&pack, pack.parts.path_steps[0]));
    try testing.expect(pack.language_of(0) != null);
}

fn string_at(pack: *const Pack, id: anytype) []const u8 {
    return pack.linked.strings.get(id);
}

/// The node of the field `name` of the story's data file.
fn node_of(fixture: *const Fixture, name: []const u8) u32 {
    const document = &fixture.linked.documents.reads[0].?.document;
    return document.find_field(0, name);
}

test "a pack has the texts of data and the names of items" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    try fixture.translate("de", &pack_testing.german);
    try fixture.translate("de_AT", &pack_testing.austrian);
    const pack = try fixture.load(try fixture.pack_bytes("de_AT"));
    const sign = pack.data_text(0, node_of(&fixture, "sign")).?;
    try testing.expectEqual(0, sign.language);
    try testing.expectEqualStrings("Gwürz", pack.form_of(sign, 0));
    const hare = pack.data_text(0, node_of(&fixture, "hare")).?;
    try testing.expectEqual(1, hare.language);
    try testing.expectEqualStrings("Hase", pack.form_of(hare, 0));
    try testing.expectEqualStrings("Hasen", pack.form_of(hare, 1));
    // One that isn't translated: its schema marks it as none of the reader's.
    try testing.expectEqual(null, pack.data_text(0, node_of(&fixture, "hare_name")));
    const tree = &fixture.linked.tree;
    const names = [_]struct { []const u8, []const u8 }{ .{ "low", "Ebbe" }, .{ "high", "Flut" } };
    for (names) |name| {
        const item, const expected = name;
        const declaration = tree.find(.items, tree.find_string(item).?).?.index;
        try testing.expectEqualStrings(expected, pack.item_name(declaration).?);
    }
    const tide = tree.find(.items, tree.find_string("Tide").?).?.index;
    try testing.expectEqual(null, pack.item_name(tide));
}

test "a pack has its language's data files, and those of the one it falls back on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = try .init(arena);
    try fixture.add_catalog(pack_testing.words_path, pack_testing.german_words);
    const german = try fixture.load(try fixture.pack_bytes("de"));
    const austrian = try fixture.load(try fixture.pack_bytes("de_AT"));
    try testing.expectEqualStrings(german.parts.overlay_bytes, austrian.parts.overlay_bytes);
    try testing.expectEqual(null, german.data[0]);
    const words = &german.data[1].?.document;
    try testing.expectEqual(2, words.node(words.find_field(0, "of")).child_count);
    const japanese = try fixture.load(try fixture.pack_bytes("ja"));
    try testing.expectEqual(0, japanese.parts.overlays.len);
    try testing.expectEqual(null, japanese.data[1]);
    try expect_remarks(&fixture, "");

    // One that breaks a rule leaves the language without a pack, as a catalog that can't be
    // read does, and so the one that falls back on it.
    try fixture.add_catalog("l10n/de/wares.ziggy", ".hare_name = \"Hase\"\n");
    try testing.expectError(error.CatalogInvalid, fixture.pack_bytes("de_AT"));
    try expect_remarks(&fixture, "broken: l10n/de/wares.ziggy:1:1: 'wares.ziggy' is the " ++
        "catalog's to translate: keep grammar apart\n");
}

test "§10.3.2: a value whose source changed since the catalog had it is outdated" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    try fixture.add_catalog(pack_testing.words_path, pack_testing.german_words);
    // The file has no value for the second, and the story none for the third.
    try fixture.add_catalog("l10n/de.po",
        \\msgid ""
        \\msgstr "Language: de\n"
        \\
        \\#. fingerprint: 0123abcd
        \\msgctxt "data.words.of[0]"
        \\msgid "off"
        \\msgstr "von"
        \\
        \\#. fingerprint: 0123abcd
        \\msgctxt "data.words.tide"
        \\msgid "high"
        \\msgstr "high"
        \\
        \\msgctxt "data.words.on"
        \\msgid "on"
        \\msgstr "auf"
        \\
    );
    _ = try fixture.pack_bytes("de");
    try expect_remarks(&fixture,
        \\outdated: l10n/de.po:6: data.words.of[0]: the text has changed since
        \\
    );
}

test "a line falls back from a region's language to the language, then to the source" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    // No `Leave` in German, and no more than that and the sign in Austrian.
    try fixture.translate("de", pack_testing.german[0..5]);
    try fixture.translate("de_AT", &pack_testing.austrian);
    try expect_lines(&fixture, try fixture.pack_bytes("de_AT"),
        \\de: Die Möwe
        \\de: {load coins:{load coins} Münze./{load coins} Münzen.}
        \\de: Es {site 1:fliegt/taucht} und {site 0:schreit/lacht} die Möwe.
        \\de: tip: Kauf es
        \\de: {load data_file.the_hare} zu {load coins}{load coins, integer 2, greater:gut/} Münzen.
        \\-: It is {load tide}.
        \\de_AT: Pfiat di
        \\
    );
    const german = try fixture.load(try fixture.pack_bytes("de"));
    try testing.expectEqual(1, german.parts.languages.len);
    // A language without a catalog has a pack too, of the source's lines.
    const japanese = try fixture.load(try fixture.pack_bytes("ja"));
    for (japanese.parts.lines) |line| try testing.expectEqual(pack_image.none, line.language);
    try testing.expectEqual(0, japanese.parts.data_texts.len);
    try expect_remarks(&fixture, "");
}

test "a translation that breaks a rule falls back too, and an older one goes in" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    try fixture.translate("de", &.{
        .{ "The gull", &.{"Die Möwe"} },
        .{ "It is {tide}.", &.{"Es ist {tide}."} },
        .{ "Go away", &.{"Geh weg"} },
        .{ "Spice", &.{"Gewürzkrämerei"} },
    });
    try fixture.translate("de_AT", &.{
        .{ "The gull", &.{"Die {tide}"} },
        .{ "It is {tide}.", &.{"Es ist {nowhere}."} },
    });
    try expect_lines(&fixture, try fixture.pack_bytes("de_AT"),
        \\de: Die Möwe
        \\-: {load coins} {load coins:coin/coins}.
        \\-: The gull {site 0:cries/laughs} and {site 1:flies/dives}.
        \\-: tip: Buy it
        \\-: A {load data_file.hare_name} of {load coins} coins.
        \\de: Es ist {load tide}.
        \\de: Geh weg
        \\
    );
    try expect_remarks(&fixture,
        \\refused: l10n/de_AT.po:15: GGN4V: '{tide}' reads the variable 'tide', and the text doesn't
        \\refused: l10n/de_AT.po:54: DXE6Q: 'nowhere' is not declared
        \\refused: l10n/de.po:68: TPEAJ: 14 characters: the text may have 9
        \\outdated: l10n/de.po:61: NFEBA: the text has changed since
        \\
    );
}

test "a fuzzy entry isn't done: its line is the source's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = try .init(arena);
    try fixture.translate("de", pack_testing.german[0..1]);
    const before = fixture.catalogs.items[0].bytes;
    const entry = std.mem.find(u8, before, "msgid \"The gull\"").?;
    const context = std.mem.lastIndexOf(u8, before[0..entry], "msgctxt");
    fixture.catalogs.items[0].bytes = try std.mem.concat(arena, u8, &.{
        before[0..context.?], "#, fuzzy\n", before[context.?..],
    });
    const pack = try fixture.load(try fixture.pack_bytes("de"));
    for (pack.parts.lines) |line| try testing.expectEqual(pack_image.none, line.language);
    const said = "outdated: l10n/de.po:16: GGN4V: the translation is fuzzy\n";
    try expect_remarks(&fixture, said);
}

test "a catalog that can't be read, or is another language's, gives no pack" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    try fixture.add_catalog("l10n/de.po", "msgid \"a\n");
    try fixture.add_catalog("l10n/ja.po", "msgid \"\"\nmsgstr \"Language: fr\\n\"\n");
    try testing.expectError(error.CatalogInvalid, fixture.pack_bytes("de"));
    try testing.expectError(error.CatalogInvalid, fixture.pack_bytes("ja"));
    try expect_remarks(&fixture,
        \\broken: l10n/de.po:1:1: a string that doesn't end: no '"' closes it
        \\broken: l10n/ja.po:1: a catalog of 'fr', not of 'ja'
        \\
    );
}

test "the same files give the same pack, whose parts load as they were" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = try .init(arena);
    try fixture.translate("de", &pack_testing.german);
    const bytes = try fixture.pack_bytes("de");
    try testing.expectEqualSlices(u8, bytes, try fixture.pack_bytes("de"));
    const pack = try fixture.load(bytes);
    var written: std.Io.Writer.Allocating = .init(arena);
    try pack_image.write(&pack.parts, &written.writer);
    try testing.expectEqualSlices(u8, bytes, written.written());
    // The story it makes is one that the linked story's image holds.
    var image: std.Io.Writer.Allocating = .init(arena);
    try linked_image.write(fixture.linked, &image.writer);
    try testing.expect(linked_image.hash_of(fixture.linked) != linked_image.hash_of(&pack.linked));
    try testing.expectEqual(std.hash.Wyhash.hash(0, image.written()), pack.parts.story[0]);
}

test "a trusted pack loads as a checked one, its memory counted from the story's image" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = try .init(arena);
    try fixture.translate("de", &pack_testing.german);
    try fixture.add_catalog(pack_testing.words_path, pack_testing.german_words);
    const bytes = try fixture.pack_bytes("de");
    var image: std.Io.Writer.Allocating = .init(arena);
    try linked_image.write(fixture.linked, &image.writer);
    const counts: linked_image.PackedCounts = try .of_image(image.written());
    try testing.expectEqual(linked_image.PackedCounts.of(fixture.linked), counts);
    const size = try pack_image.load_memory_bytes_by(&counts, bytes);
    // A reader gives the same as the bytes do.
    var image_reader: std.Io.Reader = .fixed(image.written());
    const needs = try linked_image.load_needs(&image_reader, image.written().len);
    try testing.expectEqual(counts, needs.packed_counts);
    try testing.expectEqual(
        try linked_image.load_memory_bytes(image.written()),
        needs.memory_bytes,
    );
    var pack_reader: std.Io.Reader = .fixed(bytes);
    try testing.expectEqual(size, try pack_image.load_needs(&counts, &pack_reader, bytes.len));
    const alignment = comptime std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    const pack = try pack_image.load_trusted(fixture.linked, bytes, memory);
    var written: std.Io.Writer.Allocating = .init(arena);
    try pack_image.write(&pack.parts, &written.writer);
    try testing.expectEqualSlices(u8, bytes, written.written());
    var overlays: u32 = 0;
    for (pack.data) |data| overlays += @intFromBool(data != null);
    try testing.expectEqual(1, overlays);
}
