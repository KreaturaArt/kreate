//! The values of a story's data that languages have data over, as units for the catalogs
//! (grammar_units.zig).

const std = @import("std");
const testing = std.testing;
const grammar_units = @import("grammar_units.zig");
const line_testing = @import("line_testing.zig");
const story_files = @import("story_files.zig");
const story_templates = @import("story_templates.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;

const schema =
    \\$ = Words
    \\
    \\struct Words {
    \\    /// kreate: enum Noun
    \\    nouns: {:}Noun,
    \\    /// Joins the last two of a list.
    \\    joiner: bytes,
    \\    counts: []int,
    \\    forms: {:}bytes,
    \\    shape: ?Shape,
    \\    rest: any,
    \\
    \\    struct Noun {
    \\        /// Before the noun, as the subject.
    \\        /// Without a space.
    \\        article: bytes,
    \\        gender: Gender,
    \\        /// kreate: item Noun
    \\        twin: any,
    \\        cases: []Case,
    \\        weight: ?float,
    \\    }
    \\    struct Case { of: bytes, is_long: bool }
    \\    union Gender { masculine, feminine, neuter }
    \\    struct Shape { round: bool }
    \\}
    \\
;
const words =
    \\.nouns = {
    \\    "lamp": .{
    \\        .article = "the",
    \\        .gender = .neuter,
    \\        .twin = .bell,
    \\        .cases = [.{ .of = "lamp's", .is_long = true }, .{ .of = "", .is_long = false }],
    \\    },
    \\    "bell": .{
    \\        .weight = 1.5,
    \\        .twin = .lamp,
    \\        .article = "the",
    \\        .gender = .neuter,
    \\        .cases = [],
    \\    },
    \\},
    \\.joiner = " and ",
    \\.counts = [1, 2],
    \\.forms = { "one": "a", "a few": "some" },
    \\.rest = .odd,
    \\
;

fn units_of(arena: Allocator, document: []const u8, paths: []const []const u8) !Units {
    const story = try line_testing.story_of(arena, &[_]Entry{
        .{ .path = "story.krt", .bytes = "area a\ncue c\n    | A.\nend cue\nend area\n" },
        .{ .path = "table/words.ziggy-schema", .bytes = schema },
        .{ .path = "table/words.ziggy", .bytes = document },
        .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
    });
    return grammar_units.collect(arena, story.units.linked, paths);
}
const Units = grammar_units.Units;

test "§10.1.7: every value of an overlaid file is a unit, one that is left out too" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const units = try units_of(arena, words, &.{"l10n/de/table/words.ziggy"});
    var written: std.Io.Writer.Allocating = .init(arena);
    const writer = &written.writer;
    for (units.list, 0..) |*unit, index| {
        const entry = &units.entries[unit.entry];
        if (index == 0 or units.list[index - 1].entry != unit.entry) {
            try writer.print("{s} {d}:{d}\n", .{ entry.path, entry.at.line, entry.at.column });
        }
        try writer.print("  {s} = {s}: {s}\n", .{ unit.context, unit.text, unit.about });
        for (unit.notes) |note| try writer.print("    {s}\n", .{note});
    }
    try testing.expectEqualStrings(
        \\table.words.nouns.lamp 2:5
        \\  data.table.words.nouns.lamp.article = the: a text
        \\    Before the noun, as the subject.
        \\    Without a space.
        \\  data.table.words.nouns.lamp.gender = neuter: one of masculine, feminine, neuter
        \\  data.table.words.nouns.lamp.twin = bell: an item of Noun
        \\  data.table.words.nouns.lamp.cases[0].of = lamp's: a text
        \\  data.table.words.nouns.lamp.cases[0].is_long = true: true or false
        \\  data.table.words.nouns.lamp.cases[1].of = "": a text
        \\  data.table.words.nouns.lamp.cases[1].is_long = false: true or false
        \\  data.table.words.nouns.lamp.weight = null: a number; null for none
        \\table.words.nouns.bell 8:5
        \\  data.table.words.nouns.bell.article = the: a text
        \\    Before the noun, as the subject.
        \\    Without a space.
        \\  data.table.words.nouns.bell.gender = neuter: one of masculine, feminine, neuter
        \\  data.table.words.nouns.bell.twin = lamp: an item of Noun
        \\  data.table.words.nouns.bell.weight = 1.5: a number; null for none
        \\table.words 1:1
        \\  data.table.words.joiner =  and : a text
        \\    Joins the last two of a list.
        \\  data.table.words.counts[0] = 1: a whole number
        \\  data.table.words.counts[1] = 2: a whole number
        \\table.words.forms.one 18:12
        \\  data.table.words.forms.one = a: a text
        \\table.words.forms.@"a few" 18:24
        \\  data.table.words.forms.@"a few" = some: a text
        \\table.words 1:1
        \\  data.table.words.rest = odd: a name
        \\
    , written.written());
}

test "§10.2.5: an entry's fingerprint is that of its values, whatever stands around them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const paths = [_][]const u8{"l10n/de/table/words.ziggy"};
    const before = try units_of(arena, words, &paths);
    const edits = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "\"lamp's\"", "\"lamps'\"", "table.words.nouns.lamp" },
        .{ ".weight = 1.5", ".weight = 1", "table.words.nouns.bell" },
        .{ "[1, 2]", "[2, 1]", "table.words" },
        .{ "\"some\"", "\"any\"", "table.words.forms.@\"a few\"" },
        .{ ".cases = []", ".cases = [\n]", "" },
        .{ ".joiner = \" and \"", ".joiner = \"\\x20and \", .shape = null", "" },
    };
    for (edits) |edit| {
        const edited = try std.mem.replaceOwned(u8, arena, words, edit[0], edit[1]);
        const after = try units_of(arena, edited, &paths);
        try testing.expectEqual(before.entries.len, after.entries.len);
        for (before.entries, after.entries) |*old, *new| {
            const is_same = old.fingerprint == new.fingerprint;
            try testing.expectEqual(std.mem.eql(u8, old.path, edit[2]), !is_same);
        }
    }
    const others = [_][]const u8{ "l10n/fr/table/words.ziggy", "l10n/de.po", "table/words.ziggy" };
    try testing.expectEqual(0, (try units_of(arena, words, &others)).list.len);
}
