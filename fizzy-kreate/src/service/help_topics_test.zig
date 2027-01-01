//! The headings that the plugin's help opens (help_topics.zig) stand in the repository's pages, and
//! no word of kreate's is without one.

const std = @import("std");
const testing = std.testing;
const lsp_server = @import("lsp_server");
const help_topics = @import("../help_topics.zig");

/// The anchors of a page's headings, as GitHub makes them: letters in lower case, digits, `_` and
/// `-`, a hyphen for each space.
fn anchors_of(arena: std.mem.Allocator, path: []const u8) !std.array_hash_map.String(void) {
    const text = try std.Io.Dir.cwd().readFileAlloc(testing.io, path, arena, .unlimited);
    var anchors: std.array_hash_map.String(void) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "##")) continue;
        const heading = std.mem.trim(u8, std.mem.trimStart(u8, line, "#"), " ");
        var anchor: std.ArrayList(u8) = .empty;
        for (heading) |byte| {
            const is_kept = std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '-';
            if (is_kept) try anchor.append(arena, std.ascii.toLower(byte));
            if (byte == ' ') try anchor.append(arena, '-');
        }
        try anchors.put(arena, anchor.items, {});
    }
    return anchors;
}

test "every heading is there, and every word has one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const anchors = try anchors_of(arena_state.allocator(), "../design/spec.md");
    try testing.expect(anchors.count() > 50);
    const others = [_][]const u8{
        help_topics.guide,      help_topics.data_files,
        help_topics.tool_files, help_topics.story_tests,
    };
    for (others) |anchor| try testing.expect(anchors.contains(anchor));
    for (&help_topics.topics) |*topic| {
        errdefer std.debug.print("no heading {s}\n", .{topic.anchor});
        try testing.expect(anchors.contains(topic.anchor));
    }
    for (lsp_server.keywords) |word| {
        errdefer std.debug.print("no topic for {s}\n", .{word});
        try testing.expect(help_topics.anchor_of(word) != null);
    }
    for (lsp_server.builtins) |builtin| {
        try testing.expect(anchors.contains(help_topics.anchor_of(builtin.name).?));
    }
}

test "what stands at a place" {
    // `^` marks the place.
    const cases = [_][2][]const u8{
        .{ "a^rea pier", "46-areas" },
        .{ "area^ pier", "46-areas" },
        .{ "area pi^er", "46-areas" },
        .{ "end ar^ea", "46-areas" },
        .{ "end cue ^", "47-cues" },
        .{ "    | If you g^o, go.", "51-text-tags-and-notes" },
        .{ "    | You have {co^ins}.", "62-inline-logic" },
        .{ "    | {@ti^mes(pier)} times.", "65-histories-and-counts" },
        .{ "    | {^@times(pier)} times.", "65-histories-and-counts" },
        .{ "    | {coins} g^o.", "51-text-tags-and-notes" },
        .{ "    do once ? Kno^ck", "48-options" },
        .{ "    do on^ce ? Knock", "83-how-often" },
        .{ "    wren: (d^ry) | You.", "52-spoken-lines" },
        .{ "    market.feud + ^1", "53-effects" },
        .{ "    give(.la^ntern)", "54-uses" },
        .{ "    give(.^end)", "54-uses" },
        .{ "    x = @m^ax(1, 2)", "7-built-ins" },
        .{ "    if coins > 3 a^nd open: | Yes.", "64-operators" },
        .{ "\n^\narea pier", help_topics.guide },
        .{ "// a comm^ent", help_topics.guide },
        .{ "^", help_topics.guide },
    };
    for (cases) |case| {
        const offset = std.mem.indexOfScalar(u8, case[0], '^').?;
        var buffer: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&buffer, "{s}{s}", .{
            case[0][0..offset], case[0][offset + 1 ..],
        });
        errdefer std.debug.print("at {s}\n", .{case[0]});
        try testing.expectEqualStrings(case[1], help_topics.topic_in_script(text, offset));
    }
}
