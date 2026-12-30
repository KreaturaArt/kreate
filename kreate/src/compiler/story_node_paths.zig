//! Where a value stands in a data file's document, step by step from its root: how a save
//! names a data value (spec §8.11.1), and how one is found again in a document that replaces
//! its own (§3.6.9).

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const story_paths = @import("story_paths.zig");

const Document = kreate_data.document.Document;
const none = kreate_data.document.none;

/// A step into a value: a struct's field, a map's entry or an array's element. A save holds
/// its number (docs/save_format.md).
pub const StepKind = enum(u8) { field, entry, element };

pub const Step = struct {
    kind: StepKind,
    /// The field, entry or element node, its place among its container's children, and
    /// the value it steps to.
    child: u32,
    place: u32,
    value: u32,
};

/// The step from the node at `at` toward `target`, below it: a node's children follow it,
/// each child's own nodes before the next child, so it is the last child at or before
/// `target`. Null into a union's payload, which no path of a story reaches.
pub fn step_toward(document: *const Document, at: u32, target: u32) ?Step {
    assert(at < target);
    const found = document.node(at);
    const kind: StepKind = switch (found.tag) {
        .@"struct" => .field,
        .map => .entry,
        .array => .element,
        .@"union" => return null,
        else => unreachable,
    };
    var child = found.first_child;
    var chosen: u32 = none;
    var place: u32 = 0;
    for (0..found.child_count) |index| {
        if (child > target) break;
        chosen = child;
        place = @intCast(index);
        child = document.node(child).next_sibling;
    }
    assert(chosen != none);
    const value = if (kind == .element) chosen else document.value(chosen);
    return .{ .kind = kind, .child = chosen, .place = place, .value = value };
}

/// The value of `into` where `from` has `target`: by the same fields, keys and places. Null
/// if `into` has no such path, or another kind of value there.
pub fn find_same(from: *const Document, target: u32, into: *const Document) ?u32 {
    const found = find_place(from, target, into) orelse return null;
    return if (into.node(found).tag == from.node(target).tag) found else null;
}

/// The same, of whatever kind the value there is.
pub fn find_place(from: *const Document, target: u32, into: *const Document) ?u32 {
    assert(target < from.nodes.len);
    var at: u32 = Document.root;
    var found: u32 = Document.root;
    for (0..limits.data_nesting_max + 1) |_| {
        if (at == target) break;
        const step = step_toward(from, at, target) orelse return null;
        found = switch (step.kind) {
            .field => story_paths.field_value(into, found, from.name(step.child)),
            .entry => entry: {
                var buffer: [limits.text_value_bytes_max]u8 = undefined;
                const span = from.text(step.child);
                // A key the check read fits.
                const key = kreate_data.values.decode_string(.string_escaped, span, &buffer) catch
                    unreachable;
                break :entry story_paths.entry_value(into, found, key);
            },
            .element => nth_child(into, found, step.place) orelse none,
        };
        if (found == none) return null;
        at = step.value;
    }
    assert(at == target);
    return found;
}

/// The `index`th element of the array at `node`, or null: when it is shorter, or no array.
fn nth_child(document: *const Document, node: u32, index: u32) ?u32 {
    const found = document.node(node);
    if (found.tag != .array or index >= found.child_count) return null;
    var child = found.first_child;
    for (0..index) |_| child = document.node(child).next_sibling;
    return child;
}

test "a value is found by its fields, keys and places in another document" {
    const testing = std.testing;
    const first =
        \\.{ .a = [{ "x": .{ .n = 1 } }, { "y": .{ .n = 2 } }], .b = .c }
    ;
    const second =
        \\.{ .b = .c, .a = [{}, { "z": .{ .n = 3 }, "y": .{ .n = 4 } }] }
    ;
    var diagnostic: kreate_data.Diagnostic = .{};
    var nodes: [2][64]kreate_data.document.Node = undefined;
    const from = try kreate_data.document.parse(first, &nodes[0], "", &diagnostic);
    const into = try kreate_data.document.parse(second, &nodes[1], "", &diagnostic);
    var found_count: u32 = 0;
    for (from.nodes, 0..) |node, index| {
        if (node.tag != .integer) continue;
        const found = find_same(&from, @intCast(index), &into) orelse continue;
        found_count += 1;
        try testing.expectEqualStrings("2", from.text(@intCast(index)));
        try testing.expectEqualStrings("4", into.text(found));
        try testing.expectEqual(@as(u32, @intCast(index)), find_same(&into, found, &from).?);
    }
    try testing.expectEqual(1, found_count);
    try testing.expectEqual(Document.root, find_same(&from, Document.root, &into).?);
}
