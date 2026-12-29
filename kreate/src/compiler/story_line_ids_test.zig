//! The line IDs of a linked story (story_line_ids.zig, spec §10.2): what `kreate lines`
//! writes is what the link gives each message, on every sample; an edited line has none; and
//! a lock file that git merged, or that is broken.

const std = @import("std");
const testing = std.testing;
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const line_testing = @import("line_testing.zig");
const sample_testing = @import("sample_testing.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_testing = @import("story_testing.zig");
const story_walk = @import("story_walk.zig");
const translation_units = @import("translation_units.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Linked = story_linked.Linked;

/// Checks that the link gives each unit's message the ID that `kreate lines` gives the unit,
/// and no other message any.
fn expect_same_ids(arena: Allocator, entries: []const Entry) !void {
    const units = try line_testing.units_of(arena, entries);
    const result = try line_match.match(arena, &units, .{ .versions = &.{} });
    const bytes = try line_testing.bytes_of(arena, &result.lock);
    const linked = try line_testing.link(
        arena,
        try line_testing.with_bytes(arena, entries, bytes),
    );
    try testing.expectEqual(units.linked.tables.messages.len, linked.line_ids.len);
    var expected: u32 = 0;
    for (units.list, result.unit_ids) |*unit, id| {
        if (unit.message == translation_units.none) continue;
        expected += 1;
        const found = linked.line_id(unit.message) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings(id.text(), found.text());
    }
    var found: u32 = 0;
    for (0..linked.line_ids.len) |message| {
        found += @intFromBool(linked.line_id(@intCast(message)) != null);
    }
    try testing.expectEqual(expected, found);
}

test "each sample's lines get the IDs 'kreate lines' gives them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    for (sample_testing.sample_stories) |sample| {
        const path, _ = sample;
        const files = try story_walk.walk(io, arena, samples, path);
        try expect_same_ids(arena, try line_testing.without_lock(arena, files));
    }
}

const tag_schema =
    \\$ = Tags
    \\
    \\struct Tags {
    \\    /// kreate: text
    \\    title: bytes,
    \\    mood: bytes,
    \\}
;

const pier =
    \\# title: The Pier
    \\# mood: wet
    \\character wren
    \\    | Wren
    \\end character
    \\area pier
    \\    cue look
    \\        | A gull.
    \\        | The tide is out.
    \\        # title: Low tide
    \\        wren:
    \\            | A gull.
    \\            | {""}
    \\        do ? Go on
    \\            | A gull.
    \\        do ? Go on
    \\        do swim ? Swim
    \\            | A gull.
    \\    end cue
    \\end area
    \\
;

fn pier_entries(script: []const u8) [2]Entry {
    return .{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "tags.ziggy-schema", .bytes = tag_schema },
    };
}

/// Each message with its ID, or `-`, and its place, a line each.
fn write_ids(arena: Allocator, entries: []const Entry) ![]const u8 {
    const linked = try line_testing.link(arena, entries);
    var text: std.Io.Writer.Allocating = .init(arena);
    for (linked.tables.messages, 0..) |message, record| {
        const id = linked.line_id(@intCast(record));
        const position = linked.position(message.position);
        const shown = if (id) |*it| it.text() else "-";
        try text.writer.print("{s} {d}\n", .{ shown, position.line });
    }
    return text.written();
}

test "equal texts of one owner take their IDs in order, tags by the schema" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try expect_same_ids(arena, &pier_entries(pier));
    // Windows' line ends are no part of a line.
    const crlf = try std.mem.replaceOwned(u8, arena, pier, "\n", "\r\n");
    const unix = try line_testing.with_lock(arena, &pier_entries(pier), null);
    const lock = line_testing.lock_of(unix);
    const windows = try line_testing.with_bytes(arena, &pier_entries(crlf), lock);
    try testing.expectEqualStrings(try write_ids(arena, unix), try write_ids(arena, windows));
}

test "an edited line has no ID until 'kreate lines' runs again, and its neighbours keep theirs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try line_testing.with_lock(arena, &pier_entries(pier), null);
    const lock = line_testing.lock_of(entries);
    const edited = try std.mem.replaceOwned(u8, arena, pier, "tide is out", "tide was out");
    const before = try line_testing.link(arena, entries);
    const stale = try line_testing.with_bytes(arena, &pier_entries(edited), lock);
    const between = try line_testing.link(arena, stale);
    const after = try line_testing.link(
        arena,
        try line_testing.with_lock(arena, &pier_entries(edited), lock),
    );
    try testing.expectEqualSlices(u32, before.line_ids, after.line_ids);
    var changed: u32 = 0;
    for (before.line_ids, 0..) |id, message| {
        if (between.line_ids[message] == id) continue;
        try testing.expectEqual(null, between.line_id(@intCast(message)));
        changed += 1;
    }
    try testing.expectEqual(1, changed);
}

test "a story without a lock file has no IDs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const linked = try line_testing.link(arena_state.allocator(), &pier_entries(pier));
    try testing.expectEqual(0, linked.line_ids.len);
    try testing.expectEqual(null, linked.line_id(0));
}

/// A lock file of the entries `lines`, spelled as given.
fn lock_text(comptime lines: []const u8) []const u8 {
    return ".lines = [\n" ++ lines ++ "],\n.declarations = [],\n.sources = [],\n";
}

const one_line = [_]Entry{.{
    .path = "story.krt",
    .bytes = "area a\n    cue c\n        | A gull.\n        | A gull.\n    end cue\nend area\n",
}};

/// An entry for the line `A gull.` of `a.c`, as `kreate lines` writes one.
fn gull(comptime id: []const u8, comptime place: []const u8) []const u8 {
    const fingerprint = comptime text: {
        @setEvalBranchQuota(10_000);
        break :text std.fmt.comptimePrint("{x:0>8}", .{line_lock.fingerprint_of(&.{"A gull."})});
    };
    return "    .{ .id = \"" ++ id ++ "\", .owner = \"a.c\", .place = " ++ place ++
        ", .fingerprint = \"" ++ fingerprint ++
        "\", .state = .ok, .older = [], .moved_from = null },\n";
}

test "an ID that git's merge left twice is the first line's alone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const twice = comptime lock_text(gull("K7Q2M", "1") ++ gull("K7Q2M", "2"));
    const entries = try line_testing.with_bytes(arena, &one_line, twice);
    try testing.expectEqualStrings("K7Q2M 3\n- 4\n", try write_ids(arena, entries));
}

test "a broken lock file fails the link, and a conflict says what resolves it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_][]const u8{
        comptime lock_text(gull("K7Q2U", "1")),
        comptime lock_text(gull("K7Q2M", "null")),
        comptime lock_text(gull("K7Q2M", "-1")),
        "<<<<<<< ours\n=======\n>>>>>>> theirs\n",
        ".lines = [],\n",
    };
    var text: std.Io.Writer.Allocating = .init(arena);
    for (cases) |bytes| {
        const entries = try line_testing.with_bytes(arena, &one_line, bytes);
        try text.writer.writeAll(try story_testing.check_text(entries));
    }
    try testing.expectEqualStrings(
        \\l10n/lines.ziggy:2:15: 'K7Q2U' is no line ID
        \\l10n/lines.ziggy:2:15: 'K7Q2M' has a place and a fingerprint, or is retired
        \\l10n/lines.ziggy:2:15: 'K7Q2M' has a place no line has
        \\l10n/lines.ziggy:1:1: a merge conflict: run 'kreate lines --merge'
        \\l10n/lines.ziggy:1:1: missing field 'declarations'
        \\
    , text.written());
}
