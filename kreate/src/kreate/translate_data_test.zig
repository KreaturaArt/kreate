//! A mod's data in another language (spec §3.6.9): `translate_data` gives a replaced data file
//! the data packs that were made of it, and a line prints a changed text from there.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const core = @import("core");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");
const texts_module = @import("texts.zig");

const limits = core.limits;
const Allocator = std.mem.Allocator;
const DataPack = compiler.data_pack.DataPack;
const Entry = compiler.story_files.Entry;
const Fixture = compiler.pack_testing.Fixture;
const Pair = compiler.pack_testing.Pair;
const Rendered = texts_module.Rendered;
const Slot = texts_module.Slot;
const Story = story_module.Story;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const script =
    \\var coins = 2
    \\area a
    \\cue c again
    \\    | {wares.sign}: {coins} {@plural_of(coins, wares.lamp)}, {wares.note}.
    \\    do again ? Buy {wares.sign}
    \\        | Sold.
    \\end cue
    \\end area
    \\
;
const schema =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: text
    \\    sign: bytes,
    \\    /// kreate: plural
    \\    lamp: []bytes,
    \\    /// kreate: text
    \\    note: bytes,
    \\    weight: int,
    \\    /// kreate: template Numbers 24
    \\    rules: ?bytes,
    \\
    \\    struct Numbers {
    \\        n: int,
    \\    }
    \\}
    \\
;
const shipped = ".sign = \"Spice\",\n.lamp = [\"lamp\", \"lamps\"],\n.note = \"cheap\",\n" ++
    ".weight = 1,\n.rules = \"Burns {n} {@plural(n): hour / hours}.\",\n";
/// A mod's: another sign, other lamps and a note of its own words, in another order.
const winter = ".weight = 9,\n.note = \"cheap\",\n.sign = \"Snow\",\n" ++
    ".lamp = [\"candle\", \"candles\"],\n";

const german = [_]Pair{
    .{
        "{wares.sign}: {coins} {@plural_of(coins, wares.lamp)}, {wares.note}.",
        &.{"{wares.sign}: {coins} {@plural_of(coins, wares.lamp)}, {wares.note}!"},
    },
    .{ "Buy {wares.sign}", &.{"{wares.sign} kaufen"} },
    .{ "Sold.", &.{"Verkauft."} },
    .{ "Spice", &.{"Gewürz"} },
    .{ "lamp", &.{ "Lampe", "Lampen" } },
    .{ "cheap", &.{"billig"} },
};

fn fixture_of(arena: Allocator) !Fixture {
    const own = [_]Entry{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "wares.ziggy-schema", .bytes = schema },
        .{ .path = "wares.ziggy", .bytes = shipped },
        .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"de_AT\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
    };
    var fixture: Fixture = try .init_files(arena, &own);
    try fixture.translate("de", &german);
    try fixture.translate("de_AT", &.{.{ "Sold.", &.{"Verkauft, gell."} }});
    return fixture;
}

/// The data pack of `code` for `bytes` as `wares.ziggy`, with the forms of the texts of
/// `pairs`, a plural's named by its first form, in the file's order.
fn data_pack_of(
    arena: Allocator,
    story: *const Story,
    code: []const u8,
    bytes: []const u8,
    pairs: []const Pair,
) !*const DataPack {
    const read = try read_of(arena, story, bytes);
    var strings: std.ArrayList(u8) = .empty;
    var ends: std.ArrayList(u32) = .empty;
    var texts: std.ArrayList(compiler.data_pack.Text) = .empty;
    try strings.appendSlice(arena, "wares.ziggy");
    try ends.append(arena, @intCast(strings.items.len));
    for (pairs) |pair| {
        const text, const forms = pair;
        try texts.append(arena, .{
            .file = 0,
            .node = try node_of(read, text),
            .forms = .{ .start = @intCast(ends.items.len), .count = @intCast(forms.len) },
        });
        for (forms) |form| {
            try strings.appendSlice(arena, form);
            try ends.append(arena, @intCast(strings.items.len));
        }
    }
    var own: core.languages.Code = .{ .bytes = @splat(0) };
    @memcpy(own.bytes[0..code.len], code);
    var written: std.Io.Writer.Allocating = .init(arena);
    try compiler.data_pack.write(&.{
        .languages = &.{own},
        .files = &.{compiler.data_pack.hash_of(bytes)},
        .texts = texts.items,
        .string_bytes = strings.items,
        .string_ends = ends.items,
    }, &written.writer);
    const size = try compiler.data_pack.load_memory_bytes(written.written());
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    const pack = try arena.create(DataPack);
    pack.* = try compiler.data_pack.load(written.written(), memory);
    return pack;
}

fn read_of(
    arena: Allocator,
    story: *const Story,
    bytes: []const u8,
) !*const compiler.story_data.Read {
    const memory = try memory_for(arena, bytes);
    var diagnostic: kreate_data.Diagnostic = .{};
    const read = try arena.create(compiler.story_data.Read);
    read.* = try compiler.story_replacement.read(story.linked, 0, bytes, memory, &diagnostic);
    return read;
}

fn node_of(read: *const compiler.story_data.Read, text: []const u8) !u32 {
    const document = &read.document;
    var buffer: [limits.text_value_bytes_max]u8 = undefined;
    for (0..document.nodes.len) |place| {
        const node: u32 = @intCast(place);
        const found = document.node(node);
        const own = if (found.tag == .array) found.first_child else node;
        if (document.node(own).tag != .string) continue;
        const text_at = compiler.text_template.text_at;
        if (std.mem.eql(u8, text_at(document, own, &buffer) orelse continue, text)) return node;
    }
    return error.TestUnexpectedResult;
}

fn memory_for(arena: Allocator, bytes: []const u8) ![]align(story_module.alignment_max) u8 {
    return arena.alignedAlloc(u8, alignment, @intCast(Story.data_memory_bytes(bytes.len)));
}

fn replace(arena: Allocator, story: *Story, bytes: []const u8) !void {
    var diagnostic: kreate_data.Diagnostic = .{};
    const memory = try memory_for(arena, bytes);
    _ = try story.set_data("wares", bytes, memory, &diagnostic, &.{});
}

const winter_german = [_]Pair{
    .{ "Snow", &.{"Schnee"} },
    .{ "candle", &.{ "Kerze", "Kerzen" } },
};

/// What a fresh visit of `a` prints, its menu after it.
fn expect_visit(arena: Allocator, story: *Story, expected: []const u8) !void {
    try story.stop();
    try testing.expectEqualStrings(
        expected,
        try kreate_testing.transcript(arena, story, "a", &.{}),
    );
}

test "§3.6.9: a mod's texts show their own translations" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena);
    const pack = try kreate_testing.german_of(&fixture);
    const story = try kreate_testing.story_in(arena, &fixture, pack);
    try replace(arena, story, winter);
    // Its note is the shipped one, wherever it stands in the file.
    try expect_visit(arena, story,
        \\Snow: 2 candles, billig!
        \\= menu
        \\  1. Snow kaufen
        \\
    );
    const hash = try story.state_hash();
    const own = try data_pack_of(arena, story, "de", winter, &winter_german);
    try story.translate_data("wares", &.{own});
    // The menu that waits is made again, and the state is the same.
    try testing.expectEqual(hash, try story.state_hash());
    try testing.expectEqualStrings("Schnee kaufen", title_of(story));
    try expect_visit(arena, story,
        \\Schnee: 2 Kerzen, billig!
        \\= menu
        \\  1. Schnee kaufen
        \\
    );
    // The source language takes none.
    try story.set_language(null);
    try testing.expectEqualStrings("Buy Snow", title_of(story));
    try story.set_language(pack);
    try testing.expectEqualStrings("Schnee kaufen", title_of(story));
    try story.translate_data("wares", &.{});
    try testing.expectEqualStrings("Snow kaufen", title_of(story));
    try story.translate_data("wares", &.{own});
    _ = try story.clear_data("wares", &.{});
    try testing.expectEqualStrings("Gewürz kaufen", title_of(story));
    // They went with the document they were of.
    try replace(arena, story, winter);
    try testing.expectEqualStrings("Snow kaufen", title_of(story));
}

fn title_of(story: *const Story) []const u8 {
    const menu = &story.run.menu;
    return menu.text_of(menu.lines[story.offered()[0].title].text);
}

test "§3.6.9: a mod's texts fall back as the story's do" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena);
    const pack = try arena.create(compiler.pack_image.Pack);
    pack.* = try fixture.load(try fixture.pack_bytes("de_AT"));
    const story = try kreate_testing.story_in(arena, &fixture, pack);
    try replace(arena, story, winter);
    const own = try data_pack_of(arena, story, "de", winter, &winter_german);
    const candles = [_]Pair{.{ "candle", &.{ "Kerzerl", "Kerzerln" } }};
    const austrian = try data_pack_of(arena, story, "de_AT", winter, &candles);
    const other = try data_pack_of(arena, story, "fr", winter, &.{.{ "Snow", &.{"Neige"} }});
    // Whatever order they are given in.
    const orders = [_][3]*const DataPack{ .{ own, austrian, other }, .{ other, austrian, own } };
    for (&orders) |*packs| {
        try story.translate_data("wares", packs);
        try expect_visit(arena, story,
            \\Schnee: 2 Kerzerln, billig!
            \\= menu
            \\  1. Schnee kaufen
            \\
        );
    }
}

test "§3.6.9: translations of another file are refused, and those before stay" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena);
    const pack = try kreate_testing.german_of(&fixture);
    const story = try kreate_testing.story_in(arena, &fixture, pack);
    const own = try data_pack_of(arena, story, "de", winter, &winter_german);
    try testing.expectError(error.DataNotReplaced, story.translate_data("wares", &.{own}));
    try testing.expectError(error.UnknownPath, story.translate_data("coins", &.{own}));
    try testing.expectError(error.UnknownPath, story.translate_data("w", &.{own}));
    try replace(arena, story, winter);
    try expect_visit(arena, story,
        \\Snow: 2 candles, billig!
        \\= menu
        \\  1. Snow kaufen
        \\
    );
    try story.translate_data("wares", &.{own});
    const other = try data_pack_of(arena, story, "de", shipped, &.{});
    const packs = [_]*const DataPack{ own, other };
    try testing.expectError(error.PackOfAnotherFile, story.translate_data("wares", &packs));
    try testing.expectEqualStrings("Schnee kaufen", title_of(story));
    try story.pick(0);
    try testing.expectError(error.StepPending, story.translate_data("wares", &.{own}));
    _ = try story.step();
    try story.translate_data("wares", &.{own});
}

test "§11.3.7: a replaced file goes through a reload with its translations" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena);
    const pack = try kreate_testing.german_of(&fixture);
    const story = try kreate_testing.story_in(arena, &fixture, pack);
    try replace(arena, story, winter);
    const own = try data_pack_of(arena, story, "de", winter, &winter_german);
    try story.translate_data("wares", &.{own});
    const size = try story.reload_memory_bytes(fixture.linked);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    _ = try story.reload(fixture.linked, memory, &.{});
    // A reload drops the language, whose pack is made again.
    try story.set_language(pack);
    try expect_visit(arena, story,
        \\Schnee: 2 Kerzen, billig!
        \\= menu
        \\  1. Schnee kaufen
        \\
    );
}

/// The rules text of `wares`, with 2 for its number.
fn rules_of(story: *const Story, rendered: *Rendered) ![]const u8 {
    const slots = [_]Slot{.{ .name = "n", .value = .{ .whole = 2 } }};
    try story.texts().render("wares.rules", &slots, rendered);
    return rendered.text();
}

test "§3.6.11: a mod's text template shows its own translation, or its own words" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const hours = "Burns {n} {@plural(n): hour / hours}.";
    const warm = "Warm for {n} {@plural(n): hour / hours}.";
    var fixture = try fixture_of(arena);
    const translations = [_]Pair{.{ "Burns {n} hour.", &.{
        "Brennt {n} Stunde.", "Brennt {n} Stunden.",
    } }};
    fixture.catalogs.clearRetainingCapacity();
    try fixture.translate("de", &translations);
    const pack = try kreate_testing.german_of(&fixture);
    const story = try kreate_testing.story_in(arena, &fixture, pack);
    var rendered: Rendered = .{};
    try testing.expectEqualStrings("Brennt 2 Stunden.", try rules_of(story, &rendered));
    try replace(arena, story, winter ++ ".rules = \"" ++ hours ++ "\",\n");
    try testing.expectEqualStrings("Brennt 2 Stunden.", try rules_of(story, &rendered));

    const own_rules = winter ++ ".rules = \"" ++ warm ++ "\",\n";
    try replace(arena, story, own_rules);
    try testing.expectEqualStrings("Warm for 2 hours.", try rules_of(story, &rendered));
    const german_rules = "Wärmt {n} {@plural(n): Stunde / Stunden}.";
    // One that breaks the rules, from a build that wasn't kreate's, shows the mod's words.
    for ([_][2][]const u8{
        .{ german_rules, "Wärmt 2 Stunden." },
        .{ "{m} Stunden.", "Warm for 2 hours." },
        .{ "{n", "Warm for 2 hours." },
    }) |case| {
        const text, const expected = case;
        const pairs = [_]Pair{.{ warm, &.{text} }};
        const own = try data_pack_of(arena, story, "de", own_rules, &pairs);
        try story.translate_data("wares", &.{own});
        try testing.expectEqualStrings(expected, try rules_of(story, &rendered));
    }
}
