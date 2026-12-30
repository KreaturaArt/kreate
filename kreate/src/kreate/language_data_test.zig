//! A language's own data files in a story in play (spec §10.1.7): what reads them, and what
//! reads the story's, so that it goes the same way in every language.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate_data = @import("kreate_data");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const german_of = kreate_testing.german_of;
const story_in = kreate_testing.story_in;
const Allocator = std.mem.Allocator;
const Entry = compiler.story_files.Entry;
const Fixture = compiler.pack_testing.Fixture;
const Heap = runtime.values.Heap;
const Pair = compiler.pack_testing.Pair;
const Story = story_module.Story;
const Value = runtime.values.Value;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const nouns_schema =
    \\$ = Nouns
    \\struct Nouns {
    \\    /// kreate: enum Noun
    \\    list: {:}Forms,
    \\    joined: bytes,
    \\    twin: ?bytes,
    \\}
    \\struct Forms {
    \\    the: bytes,
    \\    cases: []bytes,
    \\    /// kreate: item Noun
    \\    other: any,
    \\    weight: int,
    \\}
    \\
;
const nouns =
    \\.list = {
    \\    "lamp": .{ .the = "the lamp", .cases = ["lamp"], .other = .bell, .weight = 1 },
    \\    "bell": .{ .the = "the bell", .cases = ["bell"], .other = .lamp, .weight = 2 },
    \\},
    \\.joined = "and",
    \\
;
/// Its `bell` has no more than its article, and it has no other for the lamp.
const german_nouns =
    \\.joined = "und",
    \\.twin = "Zwilling",
    \\.list = {
    \\    "bell": .{ .the = "die Glocke" },
    \\    "lamp": .{ .the = "die Lampe", .cases = ["Lampe", "Lampen"], .other = .lamp },
    \\},
    \\
;

fn translated(arena: Allocator) !Fixture {
    const own = [_]Entry{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "words/nouns.ziggy-schema", .bytes = nouns_schema },
        .{ .path = "words/nouns.ziggy", .bytes = nouns },
        .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
    };
    var fixture: Fixture = try .init_files(arena, &own);
    try fixture.translate("de", &german);
    try fixture.add_catalog("l10n/de/words/nouns.ziggy", german_nouns);
    return fixture;
}

const script =
    \\var noun = .lamp
    \\var held = words.nouns.list.lamp
    \\var kept = words.nouns.joined
    \\var turns = 0
    \\
    \\function the(which) = @field(words.nouns.list, which, "the")
    \\function weight(which: .Noun) = which.weight
    \\extern function shout(text) = text
    \\extern function heavy(forms) = forms.weight
    \\
    \\routine show(which, forms)
    \\    | Shows {the(which)}: {forms.the}, {@count(forms.cases)}.
    \\    | Untranslated: {the(which)}, {forms.the}.
    \\end routine
    \\
    \\area a
    \\cue c again
    \\    turns = turns + @count(words.nouns.list.lamp.cases)
    \\    | {turns}. {the(.lamp)} {words.nouns.joined} {the(.bell)}, {held.the}, {noun.other.the}.
    \\    show(.bell, held)
    \\    | {if the(.lamp) == "the lamp": Yes / No}, {kept}, {weight(.bell)}, {heavy(held)}.
    \\    | {shout(the(.lamp))}
    \\    if the(.lamp) == "the lamp":
    \\        | English decides.
    \\    kept = the(noun)
    \\    held = words.nouns.list.bell
    \\    do again ? Again with {the(noun)}
    \\        go a
    \\    do ? Leave
    \\        finish
    \\end cue
    \\end area
    \\
;
const german = [_]Pair{
    .{
        "{turns}. {the(.lamp)} {words.nouns.joined} {the(.bell)}, {held.the}, {noun.other.the}.",
        &.{"{turns}. {the(.lamp)} {words.nouns.joined} {the(.bell)}, {held.the}, " ++
            "{noun.other.the}, {words.nouns.twin}."},
    },
    .{
        "Shows {the(which)}: {forms.the}, {@count(forms.cases)}.",
        &.{"Zeigt {the(which)}: {forms.the}, {@count(forms.cases)}."},
    },
    .{
        "{if the(.lamp) == \"the lamp\": Yes / No}, {kept}, {weight(.bell)}, {heavy(held)}.",
        &.{"{if the(.lamp) == \"the lamp\": Ja / Nein}, {kept}, {weight(.bell)}, {heavy(held)}."},
    },
    .{ "{shout(the(.lamp))}", &.{"{shout(the(.lamp))}!"} },
    .{ "English decides.", &.{"Englisch entscheidet."} },
    .{ "Again with {the(noun)}", &.{"Noch einmal {the(noun)}"} },
    .{ "Leave", &.{"Gehen"} },
};

test "§10.1.7: a translated line reads the language's data, and nothing else does" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try translated(arena);
    const pack = try german_of(&fixture);
    try testing.expectEqual(0, fixture.remarks.items.len);
    const story = try story_in(arena, &fixture, pack);
    const picks = [_]u32{ 1, 2 };
    try testing.expectEqualStrings(
        \\1. die Lampe und die Glocke, die Lampe, die Lampe, Zwilling.
        \\Zeigt die Glocke: die Lampe, 2.
        \\Untranslated: the bell, the lamp.
        \\Nein, and, 2, 1.
        \\die Lampe!
        \\Englisch entscheidet.
        \\= menu
        \\  1. Noch einmal die Lampe
        \\  2. Gehen
        \\> 1
        \\2. die Lampe und die Glocke, die Glocke, die Lampe, Zwilling.
        \\Zeigt die Glocke: die Glocke, 1.
        \\Untranslated: the bell, the bell.
        \\Nein, the lamp, 2, 2.
        \\die Lampe!
        \\Englisch entscheidet.
        \\= menu
        \\  1. Noch einmal die Lampe
        \\  2. Gehen
        \\> 2
        \\= finished
        \\
    , try kreate_testing.transcript(arena, story, "a", &picks));
    const english = try story_in(arena, &fixture, null);
    const other = try story_in(arena, &fixture, pack);
    try kreate_testing.expect_same_states(english, other, "a", &picks);
}

/// What `path` reads as, with its texts written out.
fn read(story: *const Story, path: []const u8, heap: *Heap) !Value {
    return (try story.get_value(path, heap)) orelse error.TestUnexpectedResult;
}

test "§10.1.7: the host reads the language's data, but a replacement's as it is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try translated(arena);
    const story = try story_in(arena, &fixture, try german_of(&fixture));
    var words: [256]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const paths = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "words.nouns.list.lamp.the", "die Lampe", "the lamp" },
        .{ "held.the", "die Lampe", "the lamp" },
        .{ "noun.other.the", "die Lampe", "the bell" },
        .{ "words.nouns.list.bell.the", "die Glocke", "the bell" },
        // A variable holds the source's text.
        .{ "kept", "and", "and" },
    };
    for (paths) |path| {
        const found = try read(story, path[0], &heap);
        try testing.expectEqualStrings(path[1], heap.text_bytes(found.text));
    }
    // A struct or an array is the story's, whichever language it is in.
    const lamp = try read(story, "words.nouns.list.lamp", &heap);
    const cases = try read(story, "words.nouns.list.lamp.cases", &heap);
    try testing.expectEqual(1, (try read(story, "words.nouns.list.lamp.weight", &heap)).whole);

    const memory = try arena.alignedAlloc(u8, alignment, @intCast(Story.data_memory_bytes(4096)));
    var diagnostic: kreate_data.Diagnostic = .{};
    _ = try story.set_data("words.nouns", nouns, memory, &diagnostic, &.{});
    for (paths) |path| {
        const found = try read(story, path[0], &heap);
        try testing.expectEqualStrings(path[2], heap.text_bytes(found.text));
    }
    _ = try story.clear_data("words.nouns", &.{});
    try story.set_language(null);
    for (paths) |path| {
        const found = try read(story, path[0], &heap);
        try testing.expectEqualStrings(path[2], heap.text_bytes(found.text));
    }
    try testing.expectEqual(null, try story.get_value("words.nouns.twin", &heap));
    try testing.expectEqual(lamp, try read(story, "words.nouns.list.lamp", &heap));
    try testing.expectEqual(cases, try read(story, "words.nouns.list.lamp.cases", &heap));
}
