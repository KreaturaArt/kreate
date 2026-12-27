//! The story's declaration tree (story_tree.zig): the rules across files, the merged strings,
//! and every sample story's tree against its golden dump under `test/stories/`.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const limits = @import("core").limits;
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_walk = @import("story_walk.zig");
const story_tree = @import("story_tree.zig");
const story_dump = @import("story_dump.zig");

const Entry = story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

pub const golden_path = "test/stories";

var text_buffer: [256 * 1024]u8 = undefined;

/// Imports `entries` and builds their tree: its dump, then the diagnostics.
pub fn tree_text(entries: []const Entry) ![]const u8 {
    const import_memory = try testing.allocator.alignedAlloc(
        u8,
        alignment,
        @intCast(story_import.memory_bytes(entries)),
    );
    defer testing.allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&text_buffer);
    if (imported.failed()) {
        try imported.sink.write(&writer);
        return writer.buffered();
    }
    const tree_memory = try testing.allocator.alignedAlloc(
        u8,
        alignment,
        @intCast(story_tree.memory_bytes(&imported)),
    );
    defer testing.allocator.free(tree_memory);
    const tree = story_tree.build(&imported, tree_memory, &imported.sink);
    try testing.expectEqual(imported.sink.total() > 0, tree.failed);
    try story_dump.write_tree(&imported, &tree, &writer);
    try imported.sink.write(&writer);
    return writer.buffered();
}

/// The diagnostics after the dump: the lines after `strings N`.
pub fn diagnostics_of(text: []const u8) []const u8 {
    const marker = "\nstrings ";
    const at = std.mem.indexOf(u8, text, marker) orelse return text;
    const end = std.mem.indexOfScalarPos(u8, text, at + 1, '\n') orelse return "";
    return text[end + 1 ..];
}

pub fn expect_diagnostics(entries: []const Entry, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, diagnostics_of(try tree_text(entries)));
}

test "a folder's files share its scope, so a name twice across them is an error" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "var coins = 1\narea pier\nend area\n" },
        .{ .path = "more.krt", .bytes = "var coins = 2\n" },
        .{ .path = "harbour/a.krt", .bytes = "area pier\nend area\n" },
        .{ .path = "harbour/b.krt", .bytes = "\nfunction pier = 1\n" },
    },
        \\harbour/b.krt:2:10: 'pier' is already declared in this folder, at harbour/a.krt:1:6
        \\story.krt:1:5: 'coins' is already declared in this folder, at more.krt:1:5
        \\
    );
}

test "a declaration's own names are its file's: the same name in two areas is no clash" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "area a\n    var v = 1\nend area\n" },
        .{ .path = "b.krt", .bytes = "area b\n    var v = 1\nend area\n" },
    }, "");
}

test "enums and items are one namespace for the whole story" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "enum Room: .kitchen, .stairs\n" },
        .{ .path = "fair/fair.krt", .bytes = "enum Goods: .lantern, .stairs\n" },
        .{ .path = "market/market.krt", .bytes = "enum Stall: .kitchen\nenum Room: .stall\n" },
    },
        \\story.krt:1:6: '.Room' is already an enum, at market/market.krt:2:6
        \\story.krt:1:12: '.kitchen' is already an item of enum 'Stall', at market/market.krt:1:13
        \\story.krt:1:22: '.stairs' is already an item of enum 'Goods', at fair/fair.krt:1:23
        \\
    );
}

test "a folder is a name of its parent, so a declaration can't take it" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "area market\nend area\n" },
        .{ .path = "market/market.krt", .bytes = "var market = 1\n" },
    },
        \\story.krt:1:6: 'market' is already a folder in this folder
        \\
    );
}

test "a file deep in folders makes each folder of its path" {
    const text = try tree_text(&.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "a/b/c/d/d.krt", .bytes = "var depth = 1\n" },
    });
    try testing.expect(std.mem.startsWith(u8, text,
        \\folders 5
        \\  0 .
        \\  1 a in 0
        \\  2 a/b in 1
        \\  3 a/b/c in 2
        \\  4 a/b/c/d in 3
        \\
    ));
    try testing.expectEqualStrings("", diagnostics_of(text));
}

test "the units' strings merge, one id for each text" {
    const entries = [_]Entry{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "b.krt", .bytes = "var gold = coins\n" },
    };
    const import_memory = try testing.allocator.alignedAlloc(
        u8,
        alignment,
        @intCast(story_import.memory_bytes(&entries)),
    );
    defer testing.allocator.free(import_memory);
    var imported = story_import.import(&entries, import_memory);
    const tree_memory = try testing.allocator.alignedAlloc(
        u8,
        alignment,
        @intCast(story_tree.memory_bytes(&imported)),
    );
    defer testing.allocator.free(tree_memory);
    const tree = story_tree.build(&imported, tree_memory, &imported.sink);
    try testing.expect(!tree.failed);
    // `b.krt` sorts first: its unit is 0.
    const gold = tree.declarations[tree.story_declaration(0, 0)];
    const coins = tree.declarations[tree.story_declaration(1, 0)];
    try testing.expectEqualStrings("gold", tree.strings.get(gold.name));
    try testing.expectEqualStrings("coins", tree.strings.get(coins.name));
    const b = imported.unit(0);
    const coins_in_b = b.reference_names[b.references[0].names_start];
    try testing.expectEqual(coins.name, tree.story_string(0, coins_in_b));
    const found = tree.find(tree.folder_namespace(0), coins.name).?;
    try testing.expectEqual(tree.story_declaration(1, 0), found.index);
}

var enum_paths: [limits.enums_max + 1][32]u8 = undefined;
var enum_sources: [limits.enums_max + 1][32]u8 = undefined;
var enum_entries: [limits.enums_max + 1]Entry = undefined;

test "the story-wide limits on declarations: enums" {
    for (&enum_entries, &enum_paths, &enum_sources, 0..) |*entry, *path, *source, index| {
        const name = if (index == 0)
            "story.krt"
        else
            try std.fmt.bufPrint(path, "e{d}.krt", .{index});
        entry.* = .{
            .path = name,
            .bytes = try std.fmt.bufPrint(source, "enum E{d}: .i{d}\n", .{ index, index }),
        };
    }
    try expect_diagnostics(&enum_entries,
        \\.: a story declares at most 64 enums
        \\
    );
    try expect_diagnostics(enum_entries[0..limits.enums_max], "");
}

/// Each sample story, by the path the walk takes, and its golden files' stem.
pub const sample_stories = [_]struct { []const u8, []const u8 }{
    .{ "00_showcase.krt", "00_showcase" },
    .{ "01_last_ferry.krt", "01_last_ferry" },
    .{ "02_market_days/02_market_days.krt", "02_market_days" },
    .{ "03_lighthouse_night/03_lighthouse_night.krt", "03_lighthouse_night" },
    .{ "story", "story" },
    .{ "cabin", "cabin" },
    .{ "stair", "stair" },
    .{ "road", "road" },
    .{ "cardgame-workflow", "cardgame-workflow" },
};

var golden_buffer: [256 * 1024]u8 = undefined;

/// Checks each sample story's `text_of` against its golden file `test/stories/STEM.extension`.
pub fn expect_golden_dumps(
    comptime extension: []const u8,
    comptime text_of: fn ([]const Entry) anyerror![]const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var goldens = try std.Io.Dir.cwd().openDir(io, golden_path, .{});
    defer goldens.close(io);
    for (sample_stories) |sample| {
        const path, const stem = sample;
        var golden_name_buffer: [64]u8 = undefined;
        const golden = try std.fmt.bufPrint(&golden_name_buffer, "{s}.{s}", .{ stem, extension });
        const entries = try story_walk.walk(io, arena_state.allocator(), samples, path);
        const actual = try text_of(entries);
        const expected = goldens.readFile(io, golden, &golden_buffer) catch |failure| {
            std.debug.print("{s}/{s}: {t}; the dump is:\n{s}", .{
                golden_path,
                golden,
                failure,
                actual,
            });
            return failure;
        };
        if (!std.mem.eql(u8, expected, actual)) {
            const format = "{s}/{s} differs; the dump is:\n{s}";
            std.debug.print(format, .{ golden_path, golden, actual });
            return error.TestExpectedEqual;
        }
    }
}

test "every sample story's tree is its golden dump, without diagnostics" {
    try expect_golden_dumps("tree", tree_text);
}
