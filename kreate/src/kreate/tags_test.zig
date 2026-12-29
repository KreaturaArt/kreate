//! Tags with inline logic against the tag schema (spec §9.4.5, §13.3.9): checked when they
//! are delivered, with a line, an option or the story's first line, by the link's own rules.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Entry = compiler.story_files.Entry;

const tag_schema =
    \\$ = Tags
    \\
    \\struct Tags {
    \\    count: int,
    \\    part: ?float,
    \\    mood: Mood,
    \\    note: bytes,
    \\
    \\    union Mood {
    \\        dim,
    \\        bright,
    \\    }
    \\}
    \\
;

/// The transcript of a run of `source`, with the tag schema, from area `a`.
fn transcript_of(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const entries = try arena.dupe(Entry, &.{
        .{ .path = "story.krt", .bytes = source },
        .{ .path = "tags.ziggy-schema", .bytes = tag_schema },
    });
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    const result = try kreate_testing.transcript(arena, story, "a", &.{});
    // An error stops the run, and the story starts again.
    if (story.fault != null) {
        try testing.expect(story.idle());
        _ = try story.state_hash();
    }
    return result;
}

/// A tag `# KEY: {given}` for a value `given`: how it is delivered, or null if it fails.
const Case = struct { key: []const u8, given: []const u8, delivered: ?[]const u8 };

const cases = [_]Case{
    .{ .key = "count", .given = "3", .delivered = "count: 3" },
    .{ .key = "count", .given = "0 - 3", .delivered = "count: -3" },
    .{ .key = "count", .given = "1.5", .delivered = null },
    .{ .key = "count", .given = "\"three\"", .delivered = null },
    .{ .key = "count", .given = "\"\"", .delivered = null },
    .{ .key = "part", .given = "3", .delivered = "part: 3" },
    .{ .key = "part", .given = "0.25", .delivered = "part: 0.25" },
    .{ .key = "part", .given = "true", .delivered = null },
    .{ .key = "mood", .given = ".dim", .delivered = "mood: dim" },
    .{ .key = "mood", .given = "\"bright\"", .delivered = "mood: bright" },
    .{ .key = "mood", .given = ".loud", .delivered = null },
    .{ .key = "mood", .given = "1", .delivered = null },
    .{ .key = "note", .given = ".loud", .delivered = "note: loud" },
    .{ .key = "note", .given = "false", .delivered = "note: false" },
    .{ .key = "note", .given = "\"\"", .delivered = "note:" },
};

/// Where the tag stands: with a line, in a `tag` row's place, with an option, or the story's.
const Holder = enum { line, tag_row, option, story };

fn source_of(arena: std.mem.Allocator, holder: Holder, case: Case) ![]const u8 {
    const tag = try std.fmt.allocPrint(arena, "# {s}: {{given}}", .{case.key});
    return std.fmt.allocPrint(arena,
        \\{s}
        \\enum Light: .dim, .loud
        \\var given = {s}
        \\area a
        \\    cue c
        \\        {s}
        \\        | Hi.
        \\        {s}
        \\        do o ? Go
        \\            {s}
        \\    end cue
        \\end area
        \\
    , .{
        if (holder == .story) tag else "# note: story",
        case.given,
        if (holder == .tag_row) tag else "# note: row",
        if (holder == .line) tag else "# note: line",
        if (holder == .option) tag else "# note: option",
    });
}

fn expected_of(arena: std.mem.Allocator, holder: Holder, case: Case) ![]const u8 {
    const tag = case.delivered orelse return switch (holder) {
        .line, .tag_row, .story => "= error TagInvalid in a.c\n",
        .option =>
        \\Hi. #note: story #note: row #note: line
        \\= error TagInvalid in a.o
        \\
        ,
    };
    return std.fmt.allocPrint(arena,
        \\Hi. #{s} #{s} #{s}
        \\= menu
        \\  1. Go #{s}
        \\
    , .{
        if (holder == .story) tag else "note: story",
        if (holder == .tag_row) tag else "note: row",
        if (holder == .line) tag else "note: line",
        if (holder == .option) tag else "note: option",
    });
}

test "§13.3.9: a tag's inline value reads as its key's type when it is delivered" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (std.enums.values(Holder)) |holder| {
        for (cases) |case| {
            errdefer std.debug.print("{t} {s}: {s}\n", .{ holder, case.key, case.given });
            const actual = try transcript_of(arena, try source_of(arena, holder, case));
            try testing.expectEqualStrings(try expected_of(arena, holder, case), actual);
            _ = arena_state.reset(.retain_capacity);
        }
    }
}

test "§13.3.9: a tag whose key is worked out, or whose logic prints nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const tags = [_]struct { []const u8, bool }{
        .{ "# {key}: 3", true },
        .{ "# {other}: 3", false },
        .{ "# {if yes: mood: dim}", true },
        .{ "# {if no: mood: dim}", false },
        .{ "# {key}", false },
        .{ "# count: {if yes: 1 / 2}", true },
        .{ "# count: 1{if no: x}", true },
        .{ "# count: 1{if yes: x}", false },
    };
    for (tags) |case| {
        const source = try std.fmt.allocPrint(arena,
            \\var key = "count"
            \\var other = "counts"
            \\var yes = true
            \\var no = false
            \\area a
            \\    cue c
            \\        | Hi.
            \\        {s}
            \\    end cue
            \\end area
            \\
        , .{case[0]});
        errdefer std.debug.print("{s}\n", .{case[0]});
        const actual = try transcript_of(arena, source);
        const failed = std.mem.eql(u8, actual, "= error TagInvalid in a.c\n");
        try testing.expectEqual(case[1], !failed);
    }
}

test "a story without a tag schema delivers any tag" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var coins = 3
        \\area a
        \\    cue c
        \\        | Hi.
        \\        # {coins} coins
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectEqualStrings(
        \\Hi. #3 coins
        \\= ran out in a
        \\
    , try kreate_testing.transcript(arena, story, "a", &.{}));
}

test "§9.4.2, §11.1.7: the host reads the story's tags before any run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\# title: The Last Ferry
        \\# coins: {coins}
        \\# {@cycle: one / two} {@shuffle: a / a}
        \\var coins = 3
        \\area a
        \\    cue c
        \\        | Hi.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const before = try story.state_hash();
    // Reading them counts nothing.
    for (0..2) |_| {
        try testing.expectEqualStrings(
            "title: The Last Ferry\ncoins: 3\none a\n",
            try story_tags_of(arena, story),
        );
    }
    try testing.expectEqual(before, try story.state_hash());
    try story.set_value("coins", .{ .whole = 4 }, &.{ .words = &.{} });
    // The first line still brings them.
    try testing.expectEqualStrings(
        \\Hi. #title: The Last Ferry #coins: 4 #one a
        \\= ran out in a
        \\
    , try kreate_testing.transcript(arena, story, "a", &.{}));
    try testing.expectEqualStrings(
        "title: The Last Ferry\ncoins: 4\ntwo a\n",
        try story_tags_of(arena, story),
    );
}

/// The story's tags, a line each.
fn story_tags_of(arena: std.mem.Allocator, story: *story_module.Story) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    for (0..story.story_tags_count()) |place| {
        try story.write_story_tag(@intCast(place), &text.writer);
        try text.writer.writeAll("\n");
    }
    return text.written();
}

test "§13.3.9: a story tag read before any run is checked against the tag schema" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (cases) |case| {
        errdefer std.debug.print("{s}: {s}\n", .{ case.key, case.given });
        const entries = try arena.dupe(Entry, &.{
            .{ .path = "story.krt", .bytes = try source_of(arena, .story, case) },
            .{ .path = "tags.ziggy-schema", .bytes = tag_schema },
        });
        const linked = try kreate_testing.link(arena, entries);
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        if (case.delivered) |delivered| {
            const line = try std.fmt.allocPrint(arena, "{s}\n", .{delivered});
            try testing.expectEqualStrings(line, try story_tags_of(arena, story));
        } else {
            try testing.expectError(error.TagInvalid, story_tags_of(arena, story));
        }
        try testing.expect(story.fault == null);
        _ = arena_state.reset(.retain_capacity);
    }
}
