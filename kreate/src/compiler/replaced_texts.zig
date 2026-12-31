//! Which of the marked texts of a replaced data file are still the shipped ones (spec
//! §3.6.9): one at the same place, with the same words, keeps its translation. So a balance
//! patch, which changes numbers, changes nothing of what is translated.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const story_data = @import("story_data.zig");
const story_node_paths = @import("story_node_paths.zig");
const text_template = @import("text_template.zig");

const Document = kreate_data.document.Document;
const Read = story_data.Read;
const none = kreate_data.document.none;

/// The node of `shipped` that has the text, or the plural forms, of the node `node` of `read`,
/// the document in its place, at the same path; or null.
pub fn find_shipped(read: *const Read, node: u32, shipped: *const Read) ?u32 {
    const found = story_node_paths.find_place(&read.document, node, shipped) orelse return null;
    const own = read.document.node(node);
    const other = shipped.document.node(found);
    if (own.tag != .array and other.tag != .array) {
        return if (is_same(&read.document, node, &shipped.document, found)) found else null;
    }
    if (own.tag != other.tag or own.child_count != other.child_count) return null;
    var child = own.first_child;
    var other_child = other.first_child;
    for (0..own.child_count) |_| {
        if (!is_same(&read.document, child, &shipped.document, other_child)) return null;
        child = read.document.node(child).next_sibling;
        other_child = shipped.document.node(other_child).next_sibling;
    }
    assert(child == none and other_child == none);
    return found;
}

fn is_same(left: *const Document, left_node: u32, right: *const Document, right_node: u32) bool {
    var buffers: [2][limits.text_value_bytes_max]u8 = undefined;
    const left_text = text_template.text_at(left, left_node, &buffers[0]) orelse return false;
    const right_text = text_template.text_at(right, right_node, &buffers[1]) orelse return false;
    return std.mem.eql(u8, left_text, right_text);
}
