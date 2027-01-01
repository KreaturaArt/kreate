//! A story's files and units (story_files.zig, story_import.zig, story_walk.zig): each rule
//! of a story's layout, and every sample story, walked from disk.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const limits = @import("core").limits;
const unit_image = @import("unit_image.zig");
const unit_build_testing = @import("unit_build_testing.zig");
const unit_testing = @import("unit_testing.zig");
const memory_carver = @import("memory_carver.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_walk = @import("story_walk.zig");

const Entry = story_files.Entry;

var summary_buffer: [64 * 1024]u8 = undefined;

/// Imports `entries` and says what came of it: the shape, each file of the listing with its
/// kind, each unit's path, and the diagnostics.
fn summary(entries: []const Entry) ![]const u8 {
    const memory = try testing.allocator.alignedAlloc(
        u8,
        .fromByteUnits(memory_carver.alignment_max),
        @intCast(story_import.memory_bytes(entries)),
    );
    defer testing.allocator.free(memory);
    const imported = story_import.import(entries, memory);
    var writer: std.Io.Writer = .fixed(&summary_buffer);
    try writer.print("{t}\n", .{imported.listing.shape});
    for (imported.listing.files) |file| try writer.print("{t} {s}\n", .{ file.kind, file.path });
    if (imported.listing.lock) |bytes| try writer.print("lock {d} bytes\n", .{bytes.len});
    for (imported.units, 0..) |image, index| {
        const unit = imported.unit(@intCast(index));
        assert(std.mem.eql(u8, unit.path_text(), imported.listing.files[image.file].path));
        try writer.print("unit {s}\n", .{unit.path_text()});
    }
    try imported.sink.write(&writer);
    try testing.expectEqual(imported.sink.total() > 0, imported.failed());
    return writer.buffered();
}

fn expect_summary(entries: []const Entry, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, try summary(entries));
}

test "a folder story holds its scripts, Ziggy files and lock file, and none of the others" {
    try expect_summary(&.{
        .{ .path = "story.krt", .bytes = "var a = 1\n" },
        .{ .path = "market/market.krt", .bytes = "var b = 1\n" },
        .{ .path = "cards.ziggy", .bytes = "{}" },
        .{ .path = "cards.ziggy-schema", .bytes = "$ = any" },
        .{ .path = "l10n/de/cards.ziggy", .bytes = "{}" },
        .{ .path = "l10n/de/lines.ziggy", .bytes = "{}" },
        .{ .path = "l10n/lines.ziggy", .bytes = ".lines = []" },
        .{ .path = "l10n/lines.ziggy-schema", .bytes = "" },
        .{ .path = "market/l10n/lines.ziggy", .bytes = "" },
        .{ .path = "tests/a.krtest", .bytes = "" },
        .{ .path = "market/tests/b.krt", .bytes = "" },
        .{ .path = ".git/config", .bytes = "" },
        .{ .path = ".hidden.krt", .bytes = "" },
        .{ .path = "README.md", .bytes = "" },
        .{ .path = "harbour/pip.kreate", .bytes = "var c = 1\n" },
    },
        \\folder
        \\document cards.ziggy
        \\schema cards.ziggy-schema
        \\script harbour/pip.kreate
        \\script market/market.krt
        \\script story.krt
        \\lock 11 bytes
        \\unit harbour/pip.kreate
        \\unit market/market.krt
        \\unit story.krt
        \\
    );
}

test "a single-file story is one script, with the Ziggy files beside it" {
    try expect_summary(&.{
        .{ .path = "ferry.krt", .bytes = "# title: Ferry\nvar a = 1\n" },
        .{ .path = "rooms.ziggy", .bytes = "{}" },
        .{ .path = "rooms.ziggy-schema", .bytes = "$ = any" },
        .{ .path = "l10n/lines.ziggy", .bytes = "" },
    },
        \\single_file
        \\script ferry.krt
        \\document rooms.ziggy
        \\schema rooms.ziggy-schema
        \\lock 0 bytes
        \\unit ferry.krt
        \\
    );
}

test "a folder with data files holds one script (spec §3.1.1)" {
    try expect_summary(&.{
        .{ .path = "a.krt", .bytes = "" },
        .{ .path = "b.krt", .bytes = "" },
        .{ .path = "rooms.ziggy", .bytes = "{}" },
    },
        \\single_file
        \\script a.krt
        \\script b.krt
        \\document rooms.ziggy
        \\unit a.krt
        \\unit b.krt
        \\a.krt: a folder with data files holds one '.krt' file: the story whose data they are
        \\b.krt: a folder with data files holds one '.krt' file: the story whose data they are
        \\
    );
}

test "several files without story.krt, or none, are no story" {
    const several =
        \\.: a story of several files is a folder whose root holds 'story.krt'
        \\
    ;
    // Tool files are no data files: two scripts beside a cast are two stories' or none.
    try testing.expect(std.mem.endsWith(u8, try summary(&.{
        .{ .path = "a.krt", .bytes = "" },
        .{ .path = "b.krt", .bytes = "" },
        .{ .path = "cast.ziggy", .bytes = "{}" },
    }), several));
    try testing.expect(std.mem.endsWith(u8, try summary(&.{
        .{ .path = "a.krt", .bytes = "" },
        .{ .path = "sub/b.krt", .bytes = "" },
    }), several));
    try expect_summary(&.{
        .{ .path = "cards.ziggy", .bytes = "{}" },
    },
        \\single_file
        \\document cards.ziggy
        \\.: a story is a '.krt' file, or a folder whose root holds 'story.krt'
        \\
    );
}

test "a folder's name is an identifier and no keyword, said once at the folder" {
    try expect_summary(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "my-art/a.krt", .bytes = "" },
        .{ .path = "my-art/b.krt", .bytes = "" },
        .{ .path = "cue/c.krt", .bytes = "" },
        .{ .path = "fair/1st/d.krt", .bytes = "" },
        .{ .path = "fair/e.krt", .bytes = "" },
    },
        \\folder
        \\script cue/c.krt
        \\script fair/1st/d.krt
        \\script fair/e.krt
        \\script my-art/a.krt
        \\script my-art/b.krt
        \\script story.krt
        \\unit cue/c.krt
        \\unit fair/1st/d.krt
        \\unit fair/e.krt
        \\unit my-art/a.krt
        \\unit my-art/b.krt
        \\unit story.krt
        \\cue: a folder's name is its namespace's: an identifier, and no keyword
        \\fair/1st: a folder's name is its namespace's: an identifier, and no keyword
        \\my-art: a folder's name is its namespace's: an identifier, and no keyword
        \\
    );
}

test "a story's root holds story.krt or story.kreate, not both" {
    try testing.expect(std.mem.endsWith(u8, try summary(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "story.kreate", .bytes = "" },
    }), "story.kreate: a story's root holds 'story.krt' or 'story.kreate', not both\n"));
}

test "story tags stand at the top of story.krt, or of a single-file story" {
    try expect_summary(&.{
        .{ .path = "story.krt", .bytes = "# title: A\n" },
        .{ .path = "more.krt", .bytes = "# author: B\nvar a = 1\n" },
        .{ .path = "noted.krt", .bytes = "/// Who wrote it.\n# author: B\n" },
    },
        \\folder
        \\script more.krt
        \\script noted.krt
        \\script story.krt
        \\unit story.krt
        \\more.krt:1:1: story tags and notes stand at the top of 'story.krt' only
        \\noted.krt:1:1: story tags and notes stand at the top of 'story.krt' only
        \\
    );
    try expect_summary(&.{
        .{ .path = "alone.krt", .bytes = "/// Who wrote it.\n# author: B\n" },
    },
        \\single_file
        \\script alone.krt
        \\unit alone.krt
        \\
    );
}

test "a unit's diagnostics are the story's, in file order, and its image is not kept" {
    try expect_summary(&.{
        .{ .path = "story.krt", .bytes = "var a = 1\nvar a = 2\n" },
        .{ .path = "b/b.krt", .bytes = "var b = \n" },
        .{ .path = "c.krt", .bytes = "var c = 1\n" },
    },
        \\folder
        \\script b/b.krt
        \\script c.krt
        \\script story.krt
        \\unit c.krt
        \\b/b.krt:2:1: expected an expression
        \\story.krt:2:5: 'a' is already declared in this folder, at 1:5
        \\
    );
}

var long_path: [1100]u8 = undefined;
var long_file: [limits.file_bytes_max + 1]u8 = undefined;

/// Whether each of `lines` is a line of `text`.
fn expect_lines(text: []const u8, lines: []const []const u8) !void {
    for (lines) |line| {
        var found = false;
        var rows = std.mem.splitScalar(u8, text, '\n');
        while (rows.next()) |row| found = found or std.mem.eql(u8, row, line);
        if (!found) {
            std.debug.print("missing: {s}\n", .{line[0..@min(line.len, 100)]});
            return error.TestExpectedEqual;
        }
    }
}

test "the limits of a story's layout: depth, path length and file size" {
    @memset(&long_path, 'a');
    @memcpy(long_path[long_path.len - 4 ..], ".krt");
    @memset(&long_file, '\n');
    const text = try summary(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "a/b/c/d/e/f/g/h/i/deep.krt", .bytes = "" },
        .{ .path = "a/b/c/d/e/f/g/h/fine.krt", .bytes = "" },
        .{ .path = &long_path, .bytes = "" },
        .{ .path = "big.krt", .bytes = &long_file },
    });
    var long_line_buffer: [1200]u8 = undefined;
    const long_line = try std.fmt.bufPrint(
        &long_line_buffer,
        "{s}: a path in a story is at most 1024 bytes long",
        .{&long_path},
    );
    try expect_lines(text, &.{
        "unit a/b/c/d/e/f/g/h/i/deep.krt",
        "unit a/b/c/d/e/f/g/h/fine.krt",
        "a/b/c/d/e/f/g/h/i/deep.krt: folders nest at most 8 deep in a story",
        long_line,
        "big.krt: a file of a story is at most 1 MiB",
    });
    // Neither file past a limit builds a unit.
    try testing.expectEqual(null, std.mem.indexOf(u8, text, "unit big.krt"));
    try testing.expectEqual(null, std.mem.indexOf(u8, text, "unit aaaa"));
}

var many_paths: [limits.files_per_story_max + 1][16]u8 = undefined;
var many_entries: [limits.files_per_story_max + 2]Entry = undefined;

test "a story holds at most 1024 files" {
    many_entries[0] = .{ .path = "story.krt", .bytes = "" };
    for (&many_paths, many_entries[1..]) |*path, *entry| {
        const index = entry - &many_entries[1];
        const written = try std.fmt.bufPrint(path, "a/f{d:0>4}.krt", .{index});
        entry.* = .{ .path = written, .bytes = "" };
    }
    try expect_lines(try summary(&many_entries), &.{".: a story holds at most 1024 files"});
    const fits = try summary(many_entries[0..limits.files_per_story_max]);
    try testing.expect(std.mem.endsWith(u8, fits, "unit story.krt\n"));
}

/// Each sample story under `../samples/`, by the path the walk takes, and its files.
const sample_stories = [_]struct { []const u8, []const u8 }{
    .{ "00_showcase.krt", "00_showcase.krt" },
    .{ "01_last_ferry.krt", "01_last_ferry.krt" },
    .{
        "02_market_days/02_market_days.krt",
        "02_market_days.krt market.ziggy market.ziggy-schema",
    },
    .{
        "03_lighthouse_night/03_lighthouse_night.krt",
        "03_lighthouse_night.krt rooms.ziggy rooms.ziggy-schema",
    },
    .{
        "story",
        "fair/fair.krt harbour/harbour.krt harbour/pip.krt market/market.krt story.krt " ++
            "story.ziggy story.ziggy-schema",
    },
    .{
        "cabin",
        "cards.ziggy cards.ziggy-schema cast.ziggy cast.ziggy-schema game.ziggy-schema " ++
            "grammar.ziggy grammar.ziggy-schema story.krt story.ziggy story.ziggy-schema " ++
            "table/table.krt tags.ziggy-schema",
    },
    .{
        "stair",
        "depths/depths.krt events.ziggy events.ziggy-schema game.ziggy-schema relics.ziggy " ++
            "relics.ziggy-schema shallows/shallows.krt story.krt story.ziggy story.ziggy-schema",
    },
    .{
        "road",
        "cards.ziggy cards.ziggy-schema cast.ziggy cast.ziggy-schema events.ziggy " ++
            "events.ziggy-schema game.ziggy-schema outcomes.ziggy outcomes.ziggy-schema " ++
            "story.krt trail/trail.krt",
    },
    .{
        "cardgame-workflow",
        "cards.ziggy cards.ziggy-schema cast.ziggy cast.ziggy-schema events.ziggy " ++
            "events.ziggy-schema game.ziggy-schema grammar.ziggy grammar.ziggy-schema " ++
            "host.krt map/map.krt outcomes.ziggy outcomes.ziggy-schema snippets.ziggy " ++
            "snippets.ziggy-schema story.krt story.ziggy story.ziggy-schema " ++
            "table/table.krt tags.ziggy-schema ui.ziggy ui.ziggy-schema",
    },
};

var alone_image: [256 * 1024]u8 = undefined;

test "every sample story walks to its files, and imports a unit of each script" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    for (sample_stories) |sample| {
        const path, const files = sample;
        const entries = try story_walk.walk(testing.io, arena_state.allocator(), samples, path);
        const memory = try testing.allocator.alignedAlloc(
            u8,
            .fromByteUnits(memory_carver.alignment_max),
            @intCast(story_import.memory_bytes(entries)),
        );
        defer testing.allocator.free(memory);
        const imported = story_import.import(entries, memory);
        try testing.expect(!imported.failed());
        var names = std.mem.splitScalar(u8, files, ' ');
        var scripts: u32 = 0;
        for (imported.listing.files) |file| {
            try testing.expectEqualStrings(names.next().?, file.path);
            scripts += @intFromBool(file.kind == .script);
        }
        try testing.expectEqual(null, names.next());
        try testing.expectEqual(scripts, imported.units.len);
        for (imported.units, 0..) |image, index| {
            // Each unit is the one its file builds alone, though the files before it were
            // built in the same memory.
            const file = imported.listing.files[image.file];
            const alone = try unit_build_testing.build(file.path, file.bytes);
            var writer: std.Io.Writer = .fixed(&alone_image);
            try unit_image.write(&alone, &writer);
            const kept = imported.images[@intCast(image.start)..@intCast(image.end)];
            try testing.expectEqualSlices(u8, writer.buffered(), kept);
            const viewed = imported.unit(@intCast(index));
            try unit_testing.expect_equal_units(&alone, &viewed);
        }
    }
}

test "the same files in any order import to the same story" {
    const forward = [_]Entry{
        .{ .path = "story.krt", .bytes = "var a = 1\n" },
        .{ .path = "b/b.krt", .bytes = "area pier\ncue c\n| Gulls.\nend cue\nend area\n" },
        .{ .path = "c.ziggy", .bytes = "{}" },
    };
    const backward = [_]Entry{ forward[2], forward[1], forward[0] };
    const first = try summary(&forward);
    var copy: [1024]u8 = undefined;
    @memcpy(copy[0..first.len], first);
    try testing.expectEqualStrings(copy[0..first.len], try summary(&backward));
}

/// Imports `entries` with the image kept of each script but the one at `changed`, and checks
/// that it is what an import of them all gives.
fn expect_kept_import(
    arena: std.mem.Allocator,
    entries: []const Entry,
    changed: []const u8,
) !void {
    const alignment = comptime std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
    const whole_bytes = story_import.memory_bytes(entries);
    const whole_memory = try arena.alignedAlloc(u8, alignment, @intCast(whole_bytes));
    const whole = story_import.import(entries, whole_memory);
    const kept = try arena.alloc(?story_import.Image, entries.len);
    const build_bytes = story_import.build_memory_bytes(64 * 1024);
    const build_memory = try arena.alignedAlloc(u8, alignment, @intCast(build_bytes));
    const sink_memory = try arena.alignedAlloc(u8, alignment, 1024 * 1024);
    var sink_carver: memory_carver.Carver = .init(sink_memory);
    var sink: story_diagnostics.Sink = .init(.carve(&sink_carver));
    for (kept, entries) |*image, entry| {
        image.* = null;
        if (story_files.kind_of(entry.path) != .script) continue;
        if (std.mem.eql(u8, entry.path, changed)) continue;
        const image_bytes = unit_image.image_bytes_max(@intCast(entry.bytes.len));
        const image_memory = try arena.alignedAlloc(u8, alignment, @intCast(image_bytes));
        const shape = whole.listing.shape;
        image.* = story_import.import_script(entry, shape, &sink, build_memory, image_memory);
    }
    const memory_bytes = story_import.memory_bytes_kept(entries, kept);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(memory_bytes));
    // Nothing of what the images were built in is left.
    @memset(build_memory, 0xff);
    const imported = story_import.import_kept(entries, kept, memory, build_memory);
    try testing.expectEqualSlices(story_import.UnitImage, whole.units, imported.units);
    const used: usize = @intCast(whole.units[whole.units.len - 1].end);
    try testing.expectEqualSlices(u8, whole.images[0..used], imported.images[0..used]);
    try testing.expectEqual(whole.sink.total(), imported.sink.total());
    for (whole.sink.list(), imported.sink.list()) |expected, diagnostic| {
        try testing.expectEqualStrings(expected.message, diagnostic.message);
        try testing.expectEqualStrings(expected.path, diagnostic.path);
        try testing.expectEqual(expected.place, diagnostic.place);
    }
}

test "an import from kept images is that of the whole story" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    for (sample_stories) |sample| {
        const path, _ = sample;
        const entries = try story_walk.walk(testing.io, arena_state.allocator(), samples, path);
        for ([_][]const u8{ "", "story.krt" }) |changed| {
            var import_arena: std.heap.ArenaAllocator = .init(testing.allocator);
            defer import_arena.deinit();
            try expect_kept_import(import_arena.allocator(), entries, changed);
        }
    }
    // A script with errors has no image, and says them again.
    try expect_kept_import(arena_state.allocator(), &.{
        .{ .path = "story.krt", .bytes = "var a = 1\n" },
        .{ .path = "b/b.krt", .bytes = "var = 1\n" },
        .{ .path = "a.krt", .bytes = "#title: A\n" },
        .{ .path = "c.krt", .bytes = "var c = 1\n" },
    }, "c.krt");
}

test "a script alone in the walk brings only the Ziggy files beside it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    // `samples/` holds two scripts, but no data file: each is a story of its own.
    const arena = arena_state.allocator();
    const entries = try story_walk.walk(testing.io, arena, samples, "01_last_ferry.krt");
    try testing.expectEqual(1, entries.len);
    const not_a_story = story_walk.walk(testing.io, arena, samples, "README.md");
    try testing.expectError(error.NotAStory, not_a_story);
}

test "the walk brings a story's lock file, a folder's or a script's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    const io = testing.io;
    const lock = "the lock file";
    try temporary.dir.createDirPath(io, "folder/l10n/de");
    try temporary.dir.createDirPath(io, "alone/l10n");
    const files = [_]Entry{
        .{ .path = "folder/story.krt", .bytes = "" },
        .{ .path = "folder/l10n/de/cards.ziggy", .bytes = "{}" },
        .{ .path = "folder/l10n/lines.ziggy", .bytes = lock },
        .{ .path = "folder/l10n/lines.ziggy-schema", .bytes = "" },
        .{ .path = "alone/whale.krt", .bytes = "" },
        .{ .path = "alone/l10n/lines.ziggy", .bytes = lock },
    };
    for (files) |file| {
        try temporary.dir.writeFile(io, .{ .sub_path = file.path, .data = file.bytes });
    }
    const stories = [_]struct { []const u8, []const u8 }{
        .{ "folder", "story.krt" },
        .{ "alone/whale.krt", "whale.krt" },
    };
    for (stories) |story| {
        const path, const script = story;
        const entries = try story_walk.walk(io, arena, temporary.dir, path);
        try testing.expectEqual(2, entries.len);
        try testing.expectEqualStrings(story_files.lock_path, entries[0].path);
        try testing.expectEqualStrings(lock, entries[0].bytes);
        try testing.expectEqualStrings(script, entries[1].path);
    }
}

test "the walk refuses a folder without a story file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const io = testing.io;
    try temporary.dir.createDirPath(io, "story/l10n");
    try temporary.dir.writeFile(io, .{ .sub_path = "story/README.md", .data = "" });
    const nothing = story_walk.walk(io, arena_state.allocator(), temporary.dir, "story");
    try testing.expectError(error.NotAStory, nothing);
}

test "the walk lists a folder one level past the depth limit, and refuses one deeper" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const io = testing.io;
    try temporary.dir.createDirPath(io, "story/a/b/c/d/e/f/g/h/i/l10n");
    try temporary.dir.writeFile(io, .{ .sub_path = "story/story.krt", .data = "" });
    try temporary.dir.writeFile(io, .{ .sub_path = "story/a/b/c/d/e/f/g/h/i/x.krt", .data = "" });
    // Not the story's, so no deeper than a story's folders.
    try temporary.dir.writeFile(io, .{
        .sub_path = "story/a/b/c/d/e/f/g/h/i/l10n/y.krt",
        .data = "",
    });
    const entries = try story_walk.walk(io, arena, temporary.dir, "story");
    try expect_lines(try summary(entries), &.{
        "a/b/c/d/e/f/g/h/i/x.krt: folders nest at most 8 deep in a story",
    });
    try temporary.dir.createDirPath(io, "story/a/b/c/d/e/f/g/h/i/j");
    const deeper = story_walk.walk(io, arena, temporary.dir, "story");
    try testing.expectError(error.FoldersTooDeep, deeper);
}
