//! The pieces of script that a story's own `snippets.ziggy` lists (spec §3.7.5), for the
//! editors to offer.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const limits = @import("limits.zig");
const names_in_data = @import("names_in_data.zig");
const Server = @import("server.zig").Server;
const Story = @import("names.zig").Story;

const Allocator = std.mem.Allocator;
const Document = kreate_data.document.Document;
const no_node = kreate_data.document.none;

pub const path = "snippets.ziggy";

pub const Snippet = struct {
    title: []const u8,
    /// Null for one that stands by itself.
    group: ?[]const u8,
    /// Its lines, without the newline after the last.
    text: []const u8,
};

/// The snippets of the story of the open file in `slot`, for who has the server in its own
/// process, or none before it first links. They are in `arena`.
pub fn of_open_file(
    server: *Server,
    slot: u32,
    arena: Allocator,
) Allocator.Error![]const Snippet {
    const stories = &server.stories;
    const index = stories.find(&server.documents, slot) orelse return &.{};
    const link = stories.stories[index].linked orelse return &.{};
    server.sink = .init(stories.scratch.diagnostics);
    const story: Story = .of(link, arena, &server.sink);
    return all_of(&story, arena);
}

/// The snippets of `story` as it last linked, in their order, in `arena`: at most
/// `limits.snippets_max`. One without a title or a text is none.
pub fn all_of(story: *const Story, arena: Allocator) Allocator.Error![]const Snippet {
    const file = compiler.story_data.find_file(story.files(), path) orelse return &.{};
    const read = (names_in_data.read_of(story, file) orelse return &.{}).read;
    const document = &read.document;
    const root = document.node(Document.root);
    if (root.tag != .array) return &.{};
    const snippets = try arena.alloc(Snippet, @min(root.child_count, limits.snippets_max));
    var count: u32 = 0;
    var index = root.first_child;
    for (0..root.child_count) |_| {
        if (count == snippets.len) break;
        assert(index != no_node);
        defer index = document.node(index).next_sibling;
        if (document.node(index).tag != .@"struct") continue;
        const title = try text_of(document, index, "title", arena) orelse continue;
        const text = try text_of(document, index, "text", arena) orelse continue;
        const group = try text_of(document, index, "group", arena);
        snippets[count] = .{ .title = title, .group = group, .text = text };
        count += 1;
    }
    return snippets[0..count];
}

/// The text of a field, or null where it is left out or has nothing to show.
fn text_of(
    document: *const Document,
    entry: u32,
    field: []const u8,
    arena: Allocator,
) Allocator.Error!?[]const u8 {
    const node = document.find_field(entry, field);
    if (node == no_node or kreate_data.document.is_absent(node)) return null;
    const tag = document.node(node).tag;
    switch (tag) {
        .string, .string_escaped, .string_lines => {},
        else => return null,
    }
    const written = document.text(node);
    const buffer = try arena.alloc(u8, written.len);
    // An escape is never shorter than what it stands for.
    const text = kreate_data.values.decode_string(tag, written, buffer) catch unreachable;
    if (std.mem.trim(u8, text, " \t\r\n").len == 0) return null;
    return std.mem.trimEnd(u8, text, "\r\n");
}

/// `text` with `indent` before each of its lines but the first, which stands after it already,
/// and but the empty ones.
pub fn moved_in(text: []const u8, indent: []const u8, arena: Allocator) Allocator.Error![]u8 {
    const lines_count = std.mem.countScalar(u8, text, '\n') + 1;
    var moved: std.ArrayList(u8) = try .initCapacity(arena, text.len + lines_count * indent.len);
    var lines = std.mem.splitScalar(u8, text, '\n');
    for (0..lines_count) |index| {
        const line = lines.next().?;
        if (index > 0) {
            moved.appendAssumeCapacity('\n');
            if (line.len > 0) moved.appendSliceAssumeCapacity(indent);
        }
        moved.appendSliceAssumeCapacity(line);
    }
    assert(lines.next() == null);
    return moved.items;
}

test "a text moves in with its line" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "cue a\n\n    | Hi.\nend cue", "  ", "cue a\n\n      | Hi.\n  end cue" },
        .{ "| Hi.", "    ", "| Hi." },
        .{ "a\nb", "", "a\nb" },
    };
    for (cases) |case| {
        const moved = try moved_in(case[0], case[1], memory.allocator());
        try std.testing.expectEqualStrings(case[2], moved);
    }
}
