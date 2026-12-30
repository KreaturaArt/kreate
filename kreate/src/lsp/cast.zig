//! The tones that the cast lists for a character (spec §3.7.2).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const names_in_data = @import("names_in_data.zig");
const Story = @import("names.zig").Story;

const Document = kreate_data.document.Document;
const no_node = kreate_data.document.none;

pub const Tones = struct {
    document: Document,
    /// The next one's node.
    node: u32,
    left_count: u32,

    /// The next tone, a slice of the cast's text, or null after the last.
    pub fn next(tones: *Tones) ?[]const u8 {
        if (tones.left_count == 0) return null;
        assert(tones.node != no_node);
        const written = tones.document.text(tones.node);
        tones.node = tones.document.node(tones.node).next_sibling;
        tones.left_count -= 1;
        // A tone is a name, so it has no escapes.
        return std.mem.trim(u8, written, "\"");
    }
};

/// The tones of the tree's declaration `character`, or null if the story has no cast, or the
/// character no entry in it.
pub fn tones_of(story: *const Story, character: u32) ?Tones {
    const tree = &story.linking.tree;
    assert(tree.declarations[character].kind == .character);
    const cast = compiler.story_data.find_file(story.files(), "cast.ziggy") orelse return null;
    const read = (names_in_data.read_of(story, cast) orelse return null).read;
    const document = &read.document;
    const member = for (read.found.list()) |name| {
        if (name.kind != .character or document.node(name.node).tag != .entry) continue;
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        const path = name.path_text(document, &buffer);
        const target = compiler.story_resolve.find_path(tree, path) orelse continue;
        if (target.kind == .declaration and target.index == character) {
            break document.value(name.node);
        }
    } else return null;
    const list = document.find_field(member, "tones");
    if (list == no_node) return null;
    const node = document.node(list);
    return .{ .document = document.*, .node = node.first_child, .left_count = node.child_count };
}
