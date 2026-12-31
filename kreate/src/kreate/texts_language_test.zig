//! Text templates in the language of a pack (texts.zig, spec §10.5, §11.1.11): with no story
//! running, by a story's own texts, and what falls back on the source's text.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const runtime = @import("runtime");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");
const texts_module = @import("texts.zig");

const Entry = compiler.story_files.Entry;
const Fixture = compiler.pack_testing.Fixture;
const Pack = compiler.pack_image.Pack;
const Rendered = texts_module.Rendered;
const Slot = texts_module.Slot;
const Story = story_module.Story;
const Texts = texts_module.Texts;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: plural
    \\    plural: []bytes,
    \\    /// kreate: template CardText
    \\    rules: bytes,
    \\    struct CardText {
    \\        damage: int,
    \\        weight: float,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

const owl_rules = ".rules = \"Deal {damage} at {weight}.\"";
const fox_rules = ".rules = \"Bring {damage} {@plural_of(damage, summons.plural)}.\"";
const hen_rules = ".rules = \"Peck {summons.name}.\"";

const script = "area a\ncue c\n    | Rain.\n    | Leave\nend cue\nend area\n";

const files = [_]Entry{
    .{ .path = "cards.ziggy", .bytes = "{\n" ++
        "\"owl\": .{ .name = \"Owl\", .plural = [\"owl\", \"owls\"], " ++ owl_rules ++ " },\n" ++
        "\"fox\": .{ .name = \"Fox\", .plural = [\"fox\", \"foxes\"], " ++ fox_rules ++ " },\n" ++
        "\"hen\": .{ .name = \"Hen\", .plural = [\"hen\", \"hens\"], " ++ hen_rules ++ " },\n" ++
        "}\n" },
    .{ .path = "cards.ziggy-schema", .bytes = schema },
    .{ .path = "story.krt", .bytes = script },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"de_AT\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
};

/// The story with a German catalog: the hen's rules and the fox's name have no translation.
fn fixture_of(arena: std.mem.Allocator) !Fixture {
    var fixture: Fixture = try .init_files(arena, &files);
    try fixture.translate("de", &.{
        .{ "Rain.", &.{"Regen."} },
        .{ "Owl", &.{"Eule"} },
        .{ "owl", &.{ "Eule", "Eulen" } },
        .{ "Deal {damage} at {weight}.", &.{"{@plural(damage): Ein / {damage}} zu {weight}."} },
        .{
            "Bring {damage} {@plural_of(damage, summons.plural)}.",
            &.{"Bringt {summons.name}: {damage} {@plural_of(damage, summons.plural)}."},
        },
    });
    try fixture.translate("de_AT", &.{.{ "Owl", &.{"Eul"} }});
    return fixture;
}

fn pack_of(fixture: *Fixture, code: []const u8) !*const Pack {
    return kreate_testing.load_pack(
        fixture.arena,
        fixture.linked,
        try fixture.pack_bytes(code),
    );
}

/// What each card's rules render as, a line each, bringing `summons`.
fn rules_of(arena: std.mem.Allocator, texts: *const Texts, summons: Slot.Value) ![]const u8 {
    var said: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const u8{ "cards.owl.rules", "cards.fox.rules", "cards.hen.rules" }) |path| {
        var rendered: Rendered = .{};
        texts.render(path, &.{
            .{ .name = "damage", .value = .{ .whole = 2 } },
            .{ .name = "weight", .value = .{ .decimal = 1.5 } },
            .{ .name = "summons", .value = summons },
        }, &rendered) catch |failure| {
            try said.writer.print("{t} {s}\n", .{ failure, rendered.slot });
            continue;
        };
        try testing.expectEqualStrings("", rendered.slot);
        try said.writer.print("{s}\n", .{rendered.text()});
    }
    return said.written();
}

test "§11.1.11: texts in a pack's language, of the source's again, and of another story's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena);
    const english = "Deal 2 at 1.5.\nBring 2 owls.\nPeck Owl.\n";
    var texts: Texts = .init(fixture.linked);
    try testing.expectEqualStrings(english, try rules_of(arena, &texts, .{ .item = "owl" }));
    try texts.set_language(try pack_of(&fixture, "de"));
    // The hen's rules have no translation: all of their text is the source's.
    try testing.expectEqualStrings(
        \\2 zu 1,5.
        \\Bringt Eule: 2 Eulen.
        \\Peck Owl.
        \\
    , try rules_of(arena, &texts, .{ .item = "owl" }));
    // An item's text without one is the source's, by itself.
    try testing.expectEqualStrings(
        \\2 zu 1,5.
        \\Bringt Fox: 2 foxes.
        \\Peck Fox.
        \\
    , try rules_of(arena, &texts, .{ .item = "fox" }));
    // An Austrian text falls back on the German one.
    try texts.set_language(try pack_of(&fixture, "de_AT"));
    try testing.expectEqualStrings(
        \\2 zu 1,5.
        \\Bringt Eul: 2 Eulen.
        \\Peck Owl.
        \\
    , try rules_of(arena, &texts, .{ .item = "owl" }));
    try texts.set_language(null);
    try testing.expectEqualStrings(english, try rules_of(arena, &texts, .{ .item = "owl" }));

    const other = try kreate_testing.link(arena, &.{.{ .path = "story.krt", .bytes = "" }});
    var others: Texts = .init(other);
    const german = try pack_of(&fixture, "de");
    try testing.expectError(error.PackOfAnotherStory, others.set_language(german));
}

test "an error of the source's text is one in every language, and a translation's falls back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = try .init_files(arena, &files);
    try fixture.translate("de", &.{
        .{ "Deal {damage} at {weight}.", &.{"{damage} mit {summons.name} zu {weight}."} },
        .{ "Peck {summons.name}.", &.{"Pickt."} },
    });
    var texts: Texts = .init(fixture.linked);
    try texts.set_language(try pack_of(&fixture, "de"));
    // The owl's German prints a slot that its English doesn't, and the hen's leaves one out.
    try testing.expectEqualStrings(
        \\Deal 2 at 1.5.
        \\SlotNull summons
        \\SlotNull summons
        \\
    , try rules_of(arena, &texts, .null));
    try testing.expectEqualStrings(
        \\2 mit Fox zu 1,5.
        \\Bring 2 foxes.
        \\Pickt.
        \\
    , try rules_of(arena, &texts, .{ .item = "fox" }));
}

test "a story's texts follow its language, and get another without it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena);
    const german = try pack_of(&fixture, "de");
    const story = try kreate_testing.story_in(arena, &fixture, null);
    var texts = story.texts();
    const owl: Slot.Value = .{ .item = "owl" };
    const source = try rules_of(arena, &texts, owl);
    try testing.expectEqualStrings("Deal 2 at 1.5.\nBring 2 owls.\nPeck Owl.\n", source);
    try story.set_language(german);
    const translated = "2 zu 1,5.\nBringt Eule: 2 Eulen.\nPeck Owl.\n";
    try testing.expectEqualStrings(translated, try rules_of(arena, &texts, owl));

    // The texts' own language is theirs alone, in the middle of a run too.
    try story.set_language(null);
    const heap: runtime.values.Heap = .{ .words = &.{} };
    try story.start(story.find_area("a").?, &.{}, &heap);
    const before = try story.state_hash();
    try texts.set_language(german);
    try testing.expectEqualStrings(translated, try rules_of(arena, &texts, owl));
    try testing.expectEqual(null, story.language());
    try testing.expectEqual(before, try story.state_hash());

    // A replaced file keeps each template and its translation, and that of each other text
    // that stays the same.
    const document = "{ \"owl\": .{ " ++ owl_rules ++
        ", .name = \"Uhu\", .plural = [\"owl\", \"\\u{6f}wls\"] }, " ++
        "\"fox\": .{ .name = \"Fox\", .plural = [\"fox\", \"foxes\"], " ++ fox_rules ++ " }, " ++
        "\"hen\": .{ .name = \"Hen\", .plural = [\"hen\", \"hens\"], " ++ hen_rules ++ " } }";
    const size = Story.data_memory_bytes(document.len);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    var diagnostic: kreate_data.Diagnostic = .{};
    _ = try story.set_data("cards", document, memory, &diagnostic, &.{});
    try testing.expectEqualStrings(
        "2 zu 1,5.\nBringt Uhu: 2 Eulen.\nPeck Uhu.\n",
        try rules_of(arena, &texts, owl),
    );
}

const forms_schema =
    \\$ = {:}Forms
    \\struct Forms { dative: ?bytes }
    \\
;

/// The story with a table that each language has its own of.
const files_with_forms = files ++ [_]Entry{
    .{ .path = "forms.ziggy", .bytes = "{\n" ++
        "\"owl\": .{ .dative = \"the Owl\" },\n" ++
        "\"fox\": .{ .dative = \"the Fox\" },\n" ++
        "\"hen\": .{},\n}\n" },
    .{ .path = "forms.ziggy-schema", .bytes = forms_schema },
};

fn add_forms(fixture: *Fixture) !void {
    try fixture.add_catalog("l10n/de/forms.ziggy", "{\n" ++
        "\"owl\": .{ .dative = \"der Eule\" },\n" ++
        "\"fox\": .{ .dative = \"dem Fuchs\" },\n}\n");
    try fixture.add_catalog("l10n/de_AT/forms.ziggy", "{\n" ++
        "\"owl\": .{ .dative = \"dem Eul\" },\n}\n");
}

const with_dative = "{@field(forms, summons, \"dative\")}";

test "§3.6.11: a translated template reads its language's grammar table" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = try .init_files(arena, &files_with_forms);
    try add_forms(&fixture);
    try fixture.translate("de", &.{
        .{ "Peck {summons.name}.", &.{"Mit " ++ with_dative ++ " gepickt."} },
    });
    const german = try pack_of(&fixture, "de");
    var texts: Texts = .init(fixture.linked);
    try texts.set_language(german);
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "owl", "Deal 2 at 1.5.\nBring 2 owls.\nMit der Eule gepickt.\n" },
        .{ "fox", "Deal 2 at 1.5.\nBring 2 foxes.\nMit dem Fuchs gepickt.\n" },
        // The table has no dative of it, so the text is the source's.
        .{ "hen", "Deal 2 at 1.5.\nBring 2 hens.\nPeck Hen.\n" },
    };
    for (cases) |case| {
        const item, const expected = case;
        try testing.expectEqualStrings(expected, try rules_of(arena, &texts, .{ .item = item }));
    }
    try texts.set_language(try pack_of(&fixture, "de_AT"));
    const austrian = "Deal 2 at 1.5.\nBring 2 owls.\nMit dem Eul gepickt.\n";
    try testing.expectEqualStrings(austrian, try rules_of(arena, &texts, .{ .item = "owl" }));

    // What the host replaces is read in every language.
    const story = try kreate_testing.story_in(arena, &fixture, german);
    const document = "{ \"owl\": .{ .dative = \"dem Uhu\" }, \"fox\": .{}, \"hen\": .{} }";
    const size = Story.data_memory_bytes(document.len);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    var diagnostic: kreate_data.Diagnostic = .{};
    _ = try story.set_data("forms", document, memory, &diagnostic, &.{});
    texts = story.texts();
    const replaced = "Deal 2 at 1.5.\nBring 2 owls.\nMit dem Uhu gepickt.\n";
    try testing.expectEqualStrings(replaced, try rules_of(arena, &texts, .{ .item = "owl" }));
}

test "§3.6.11: a source's template reads the story's grammar table, in every language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var own = files_with_forms;
    const hen = "Peck {@field(forms, summons, \\\"dative\\\")}.";
    own[0].bytes = try std.mem.replaceOwned(u8, arena, own[0].bytes, "Peck {summons.name}.", hen);
    var fixture: Fixture = try .init_files(arena, &own);
    try add_forms(&fixture);
    try fixture.translate("de", &.{.{ "Owl", &.{"Eule"} }});
    var texts: Texts = .init(fixture.linked);
    const english = "Deal 2 at 1.5.\nBring 2 owls.\nPeck the Owl.\n";
    try testing.expectEqualStrings(english, try rules_of(arena, &texts, .{ .item = "owl" }));
    try texts.set_language(try pack_of(&fixture, "de"));
    try testing.expectEqualStrings(english, try rules_of(arena, &texts, .{ .item = "owl" }));
    // An entry without the field is told, by the slot.
    const missing = "Deal 2 at 1.5.\nBring 2 hens.\nSlotNull summons\n";
    try testing.expectEqualStrings(missing, try rules_of(arena, &texts, .{ .item = "hen" }));
}
