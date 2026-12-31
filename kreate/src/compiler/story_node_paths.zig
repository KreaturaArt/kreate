//! Where a value stands in a data file's document, step by step from its root: how a save
//! names a data value (spec §8.11.1), and how one is found again in a document that replaces
//! its own (§3.6.9).

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const story_data = @import("story_data.zig");
const story_paths = @import("story_paths.zig");

const Document = kreate_data.document.Document;
const Read = story_data.Read;
const Schema = kreate_data.schema.Schema;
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

/// The value of `into` where `from` has `target`, of the schema's type `type_index`: by the same
/// fields, keys and places. Null if `into` has no such path, or another kind of value there.
/// A list or a map that one of them leaves out is an empty one there (§3.6.4).
pub fn find_same(from: *const Read, target: u32, type_index: u32, into: *const Read) ?u32 {
    if (!kreate_data.document.is_absent(target)) {
        const found = find_place(&from.document, target, into) orelse return null;
        const is_same = into.document.node(found).tag == from.document.node(target).tag;
        return if (is_same) found else null;
    }
    const parent = kreate_data.document.absent_parent(target);
    const parent_found = find_place(&from.document, parent, into) orelse return null;
    // Only a field is left out, and both have one schema.
    const member = from.schema.member_of_type(type_index).?;
    const found = story_paths.member_value(into, parent_found, member);
    return if (found == none) null else found;
}

/// The value of `into` where `from`, of the same schema, has the node `target`, of whatever
/// kind it is there.
pub fn find_place(from: *const Document, target: u32, into: *const Read) ?u32 {
    assert(target < from.nodes.len);
    const document = &into.document;
    var at: u32 = Document.root;
    var found: u32 = Document.root;
    var found_type: ?u32 = into.schema.root_type;
    for (0..limits.data_nesting_max + 1) |_| {
        if (at == target) break;
        const step = step_toward(from, at, target) orelse return null;
        const child_type = child_type_of(&into.schema, found_type);
        found_type = child_type;
        switch (step.kind) {
            .field => {
                const name = from.name(step.child);
                const member = member_of(&into.schema, child_type, name);
                found_type = if (member) |index| into.schema.members[index].type else null;
                found = if (member) |index|
                    story_paths.member_value(into, found, index)
                else
                    story_paths.field_value(document, found, name);
            },
            .entry => {
                var buffer: [limits.text_value_bytes_max]u8 = undefined;
                const span = from.text(step.child);
                // A key the check read fits.
                const key = kreate_data.values.decode_string(.string_escaped, span, &buffer) catch
                    unreachable;
                found = story_paths.entry_value(document, found, key);
            },
            .element => found = nth_child(document, found, step.place) orelse none,
        }
        if (found == none) return null;
        at = step.value;
    }
    assert(at == target);
    return found;
}

/// The type of the elements of a list or of the entries of a map, or the declaration of a
/// struct, or null in a plain `any`, whose values have no type.
fn child_type_of(schema: *const Schema, type_index: ?u32) ?u32 {
    const found = schema.types[type_index orelse return null];
    return switch (found.tag) {
        .slice, .map, .named => found.child,
        .any => null,
        // Nothing stands in one of these.
        .bytes, .int, .float, .bool => unreachable,
    };
}

fn member_of(schema: *const Schema, declaration: ?u32, name: []const u8) ?u32 {
    return schema.find_member(declaration orelse return null, name);
}

/// The `index`th element of the array at `node`, or null: when it is shorter, or no array.
fn nth_child(document: *const Document, node: u32, index: u32) ?u32 {
    const found = document.node(node);
    if (found.tag != .array or index >= found.child_count) return null;
    var child = found.first_child;
    for (0..index) |_| child = document.node(child).next_sibling;
    return child;
}

const TestRead = struct {
    nodes: [64]kreate_data.document.Node = undefined,
    declarations: [8]kreate_data.schema.Declaration = undefined,
    members: [16]kreate_data.schema.Member = undefined,
    types: [32]kreate_data.schema.Type = undefined,
    diagnostic: kreate_data.Diagnostic = .{},

    fn read(result: *TestRead, schema_text: []const u8, text: []const u8) !Read {
        const schema = try kreate_data.schema.parse(schema_text, .{
            .declarations = &result.declarations,
            .members = &result.members,
            .types = &result.types,
        }, "", true, &result.diagnostic);
        const document =
            try kreate_data.document.parse(text, &result.nodes, "", &result.diagnostic);
        try kreate_data.check(&document, &schema, "", &result.diagnostic);
        return .{ .schema = schema, .document = document, .found = .{ .items = &.{} } };
    }
};

const testing = std.testing;

test "a value is found by its fields, keys and places in another document" {
    const schema = "$ = A struct A { a: []{:}N, b: B } struct N { n: int } union B { c }";
    const first =
        \\.{ .a = [{ "x": .{ .n = 1 } }, { "y": .{ .n = 2 } }], .b = .c }
    ;
    const second =
        \\.{ .b = .c, .a = [{}, { "z": .{ .n = 3 }, "y": .{ .n = 4 } }] }
    ;
    var reads: [2]TestRead = .{ .{}, .{} };
    const from = try reads[0].read(schema, first);
    const into = try reads[1].read(schema, second);
    const number = from.schema.members[from.schema.find_member(1, "n").?].type;
    var found_count: u32 = 0;
    for (from.document.nodes, 0..) |node, position| {
        if (node.tag != .integer) continue;
        const index: u32 = @intCast(position);
        const found = find_same(&from, index, number, &into) orelse continue;
        found_count += 1;
        try testing.expectEqualStrings("2", from.document.text(index));
        try testing.expectEqualStrings("4", into.document.text(found));
        try testing.expectEqual(index, find_same(&into, found, number, &from).?);
    }
    try testing.expectEqual(1, found_count);
    const root = Document.root;
    try testing.expectEqual(root, find_same(&from, root, from.schema.root_type, &into).?);
}

test "a list or a map that one document leaves out is found as an empty one" {
    const schema = "$ = {:}A struct A { list: []int, map: {:}int, size: int }";
    var reads: [3]TestRead = .{ .{}, .{}, .{} };
    const full = try reads[0].read(schema,
        \\{ "x": .{ .list = [1], .map = { "k": 1 }, .size = 1 } }
    );
    const bare = try reads[1].read(schema,
        \\{ "w": .{ .size = 2 }, "x": .{ .size = 1 } }
    );
    const other = try reads[2].read(schema, "{}");
    const members = full.schema.members;
    for (members[0..2], [_]kreate_data.document.NodeTag{ .array, .map }, 0..) |member, tag, index| {
        const entry = story_paths.entry_value(&full.document, Document.root, "x");
        const written = story_paths.member_value(&full, entry, @intCast(index));
        const empty = find_same(&full, written, member.type, &bare).?;
        try testing.expect(kreate_data.document.is_absent(empty));
        try testing.expectEqual(tag, bare.document.node(empty).tag);
        try testing.expectEqual(0, bare.document.node(empty).child_count);
        try testing.expectEqual(written, find_same(&bare, empty, member.type, &full).?);
        try testing.expectEqual(empty, find_same(&bare, empty, member.type, &bare).?);
        try testing.expectEqual(null, find_same(&bare, empty, member.type, &other));
    }
}
