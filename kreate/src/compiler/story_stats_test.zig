//! A story's numbers (story_stats.zig). What a text counts is word_count.zig's.

const std = @import("std");
const testing = std.testing;
const line_testing = @import("line_testing.zig");
const po = @import("po.zig");
const Entry = @import("story_files.zig").Entry;
const story_stats = @import("story_stats.zig");

const story = [_]Entry{
    .{ .path = "story.krt", .bytes =
    \\var coins = 2
    \\function rich = coins > 1
    \\character wren
    \\    | Old Wren
    \\end character
    \\area pier
    \\    var tide = 1
    \\    cue look
    \\        wren: | You again.
    \\        | The sea is calm.
    \\        do ? Leave
    \\            | Gone.
    \\    end cue
    \\end area
    \\
    },
    .{ .path = "town/inn/inn.krt", .bytes =
    \\area room
    \\    cue rest
    \\        wren: | Sleep well.
    \\    end cue
    \\end area
    \\
    },
    .{ .path = "town/cards.ziggy", .bytes = "{ \"moth\": .{ .name = \"Grey moth\" } }\n" },
    .{ .path = "town/cards.ziggy-schema", .bytes =
    \\/// kreate: enum Card
    \\$ = {:}Entry
    \\struct Entry {
    \\    /// kreate: text
    \\    name: bytes,
    \\}
    \\
    },
};

fn expect_tally(texts: u32, words: u32, tally: story_stats.Tally) !void {
    try testing.expectEqual(texts, tally.texts);
    try testing.expectEqual(words, tally.count.words);
}

test "the numbers of a story and of a folder" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const units = try line_testing.units_of(arena, &story);
    const rows = try story_stats.measure(arena, &units, null);
    const all = try story_stats.of_folder(arena, &units, rows, "");
    try expect_tally(7, 14, all.all.source);
    try expect_tally(4, 9, all.groups.get(.lines).source);
    try expect_tally(1, 1, all.groups.get(.titles).source);
    try expect_tally(1, 2, all.groups.get(.names).source);
    try expect_tally(1, 2, all.groups.get(.data).source);
    try expect_tally(2, 5, all.narration.source);
    try testing.expectEqual(1, all.characters.len);
    try expect_tally(2, 4, all.characters[0].source);
    try testing.expectEqual(story_stats.Declared{
        .areas = 2,
        .cues = 2,
        .options = 1,
        .functions = 1,
        .routines = 0,
        .variables = 2,
    }, all.declared);

    const town = try story_stats.of_folder(arena, &units, rows, "town");
    try expect_tally(2, 4, town.all.source);
    try expect_tally(1, 2, town.characters[0].source);
    try testing.expectEqual(1, town.declared.areas);
    try testing.expectEqual(0, town.declared.options);
    const other = try story_stats.of_folder(arena, &units, rows, "tow");
    try expect_tally(0, 0, other.all.source);

    const folders = try story_stats.folders(arena, &units, rows);
    try testing.expectEqual(2, folders.len);
    try testing.expectEqualStrings("town", folders[0].path);
    try expect_tally(2, 4, folders[0].row.source);
    try testing.expectEqualStrings("town/inn", folders[1].path);
    try expect_tally(1, 2, folders[1].row.source);
}

test "how much is translated" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const units = try line_testing.units_of(arena, &story);
    const entries = try arena.alloc(po.Entry, units.list.len);
    for (entries, units.list) |*entry, *unit| {
        entry.* = .{ .source = .{ .text = unit.forms[0] }, .forms = &.{""} };
        const text = unit.forms[0];
        if (std.mem.eql(u8, text, "You again.")) entry.forms = &.{"Du schon wieder."};
        if (std.mem.eql(u8, text, "Leave")) entry.* = .{
            .source = entry.source,
            .forms = &.{"Gehen"},
            .flags = &.{po.fuzzy},
        };
        if (std.mem.eql(u8, text, "Sleep well.")) entry.forms = &.{"{"};
    }
    const rows = try story_stats.measure(arena, &units, entries);
    const all = try story_stats.of_folder(arena, &units, rows, "");
    try expect_tally(7, 14, all.all.source);
    try expect_tally(1, 2, all.all.done);
    try testing.expectEqual(3, all.all.translation.words);
    try testing.expectEqual(14, all.all.percent_done());
    try testing.expectEqual(50, all.characters[0].percent_done());
    try testing.expectEqual(0, all.narration.percent_done());
    const nothing: story_stats.Row = .{};
    try testing.expectEqual(100, nothing.percent_done());
}
