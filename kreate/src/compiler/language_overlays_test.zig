//! What a language's data files give (language_overlays.zig), and each rule they may break.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const language_overlays = @import("language_overlays.zig");
const line_testing = @import("line_testing.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_templates = @import("story_templates.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Linked = story_linked.Linked;
const Overlay = language_overlays.Overlay;

const story = [_]Entry{
    .{ .path = "story.krt", .bytes = "area a\ncue c\n    | It's {table.nouns.lamp.the}.\n" ++
        "end cue\nend area\n" },
    .{ .path = "table/nouns.ziggy-schema", .bytes =
    \\$ = {:}Noun
    \\struct Noun {
    \\    the: bytes,
    \\    gender: ?Gender,
    \\    cases: []bytes,
    \\}
    \\/// kreate: enum
    \\union Gender { m, f, n }
    \\
    },
    .{ .path = "table/nouns.ziggy", .bytes =
    \\{
    \\    "lamp": .{ .the = "the lamp", .cases = ["lamp", "lamp's"] },
    \\    "ox": .{ .the = "the ox", .cases = ["ox", "ox's"] },
    \\}
    \\
    },
    .{ .path = "signs.ziggy-schema", .bytes = "$ = Signs\nstruct Signs {\n" ++
        "    /// kreate: text\n    gate: bytes,\n}\n" },
    .{ .path = "signs.ziggy", .bytes = ".gate = \"Gate\"\n" },
    .{ .path = "rules.ziggy-schema", .bytes = "$ = Rules\nstruct Rules {\n" ++
        "    /// kreate: template Slots\n    gate: bytes,\n    struct Slots { left: int }\n}\n" },
    .{ .path = "rules.ziggy", .bytes = ".gate = \"Gate\"\n" },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"de_AT\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
};

fn linked_of(arena: Allocator) !*const Linked {
    return (try line_testing.story_of(arena, &story)).units.linked;
}

/// The one overlay of `code` among `entries`.
fn overlay_of(
    arena: Allocator,
    linked: *const Linked,
    code: []const u8,
    entries: []const Entry,
    under: []const Overlay,
) ![]const Overlay {
    var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
    const overlays = try language_overlays.read(testing.allocator, arena, &.{
        .linked = linked,
        .code = code,
        .entries = entries,
        .under = under,
    }, &faults);
    try testing.expectEqual(1, overlays.len);
    try testing.expectEqual(0, faults.items.len);
    return overlays;
}

test "an overlay stands over its data file, and one of a region over the language's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try linked_of(arena);
    const entries = [_]Entry{
        .{ .path = "l10n/de/table/nouns.ziggy", .bytes =
        \\{
        \\    "gone": .{ .the = "das Einhorn" },
        \\    "lamp": .{ .the = "die Lampe", .gender = .f, .cases = ["Lampe"] },
        \\}
        \\
        },
        .{ .path = "l10n/de_AT/table/nouns.ziggy", .bytes =
        \\{ "lamp": .{ .the = "die Lamp'n" }, "ox": .{ .gender = .m } }
        \\
        },
        .{ .path = "l10n/de.po", .bytes = "" },
        .{ .path = "l10n/de/table/nouns.ziggy-schema", .bytes = "" },
        .{ .path = "l10n/fr/table/nowhere.ziggy", .bytes = "" },
    };
    const german = try overlay_of(arena, linked, "de", &entries, &.{});
    try testing.expectEqualStrings(
        \\{
        \\"lamp": .{
        \\.the = "die Lampe",
        \\.cases = [
        \\"Lampe",
        \\],
        \\.gender = .f,
        \\},
        \\"ox": .{
        \\.the = "the ox",
        \\.cases = [
        \\"ox",
        \\"ox's",
        \\],
        \\},
        \\}
        \\
    , german[0].bytes);
    const austrian = try overlay_of(arena, linked, "de_AT", &entries, german);
    try testing.expectEqualStrings(
        \\{
        \\"lamp": .{
        \\.the = "die Lamp'n",
        \\.cases = [
        \\"Lampe",
        \\],
        \\.gender = .f,
        \\},
        \\"ox": .{
        \\.the = "the ox",
        \\.cases = [
        \\"ox",
        \\"ox's",
        \\],
        \\.gender = .m,
        \\},
        \\}
        \\
    , austrian[0].bytes);
    // Without a file of its own it has the language's, as with one that says nothing yet.
    const other = try overlay_of(arena, linked, "de_CH", &entries, german);
    try testing.expectEqualStrings(german[0].bytes, other[0].bytes);
    try testing.expectEqual(null, other[0].own);
    const empty = [_]Entry{
        .{ .path = "l10n/de_CH/table/nouns.ziggy", .bytes = "// Folgt.\n" },
    };
    const same = try overlay_of(arena, linked, "de_CH", &empty, german);
    try testing.expectEqualStrings(german[0].bytes, same[0].bytes);
    try testing.expectEqualStrings("// Folgt.\n", same[0].own.?.bytes);
}

test "each rule that a language's data file may break is told at its place" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try linked_of(arena);
    const nouns = "l10n/de/table/nouns.ziggy";
    const entries = [_]Entry{
        .{ .path = "l10n/de/nouns.ziggy", .bytes = "{}\n" },
        // A tool file is no data file.
        .{ .path = "l10n/de/story.ziggy", .bytes = ".{}\n" },
        .{ .path = "l10n/de/signs.ziggy", .bytes = ".gate = \"Tor\"\n" },
        .{ .path = "l10n/de/rules.ziggy", .bytes = ".gate = \"Tor\"\n" },
        .{ .path = nouns, .bytes = "[]" },
        .{ .path = nouns, .bytes = "{\n    \"lamp\": .{ .the = 3 },\n}\n" },
        .{ .path = nouns, .bytes = "{\n    \"lamp\": .{\n        .die = \"\" },\n}\n" },
        .{ .path = nouns, .bytes = "{\n    \"lamp\": .{ .gender = .x },\n}\n" },
        .{ .path = nouns, .bytes = "{ \"ox\": .{ .the = \"a\",\n .the = \"b\" } }\n" },
        .{ .path = nouns, .bytes = "{ \"ox\": .{ .the = \"a\" },\n \"ox\": .{ .the = \"b\" } }\n" },
        .{ .path = nouns, .bytes = ".{}\n" },
    };
    var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
    const overlays = language_overlays.read(testing.allocator, arena, &.{
        .linked = linked,
        .code = "de",
        .entries = &entries,
        .under = &.{},
    }, &faults);
    try testing.expectError(error.OverlayInvalid, overlays);
    var written: std.Io.Writer.Allocating = .init(arena);
    for (faults.items) |*fault| {
        try written.writer.print("{s}:{d}:{d}: {s}\n", .{
            fault.path, fault.line, fault.column, fault.message(),
        });
    }
    try testing.expectEqualStrings(
        \\l10n/de/nouns.ziggy:1:1: the story has no data file 'nouns.ziggy' for it to stand over
        \\l10n/de/story.ziggy:1:1: the story has no data file 'story.ziggy' for it to stand over
        \\l10n/de/signs.ziggy:1:1: 'signs.ziggy' is the catalog's to translate: keep grammar apart
        \\l10n/de/rules.ziggy:1:1: 'rules.ziggy' is the catalog's to translate: keep grammar apart
        \\l10n/de/table/nouns.ziggy:1:1: expected a map, found an array
        \\l10n/de/table/nouns.ziggy:2:23: expected a string, found an int
        \\l10n/de/table/nouns.ziggy:3:16: Noun has no field 'die'
        \\l10n/de/table/nouns.ziggy:2:26: Gender has no case 'x'
        \\l10n/de/table/nouns.ziggy:2:9: field 'the' written twice
        \\l10n/de/table/nouns.ziggy:2:8: key "ox" written twice
        \\l10n/de/table/nouns.ziggy:1:1: expected a map, found a struct
        \\
    , written.written());
}

test "§13.1: a language has at most 256 data files" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try linked_of(arena);
    const entries: [257]Entry = @splat(.{ .path = "l10n/de/table/nouns.ziggy", .bytes = "{}" });
    for ([_]usize{ 256, 257 }) |count| {
        var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
        const overlays = language_overlays.read(testing.allocator, arena, &.{
            .linked = linked,
            .code = "de",
            .entries = entries[0..count],
            .under = &.{},
        }, &faults);
        if (count == 256) {
            try testing.expectEqual(256, (try overlays).len);
            continue;
        }
        try testing.expectError(error.OverlayInvalid, overlays);
        try testing.expectEqualStrings("l10n/de", faults.items[0].path);
        try testing.expectEqualStrings(
            "a language has at most 256 data files",
            faults.items[0].message(),
        );
    }
}
