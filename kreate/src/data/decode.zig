//! Decodes one Ziggy document into a Zig type the caller declares (spec §11.3.4): the schema
//! is read, the document read and checked against it (check.zig), the type checked against
//! the schema (agree.zig), and then the values written into `T`. Slices and strings go into
//! the caller's `output` buffer; nothing else is allocated.
//!
//! The decoder walks an explicit stack of frames over the comptime table of the types it can
//! reach (type_table.zig), so it never recurses, even for recursive types.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const document_module = @import("document.zig");
const Document = document_module.Document;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const items_module = @import("items.zig");
const Items = items_module.Items;
const values = @import("values.zig");
const type_table = @import("type_table.zig");
const agree = @import("agree.zig").agree;
const check = @import("check.zig").check;
const Diagnostic = @import("diagnostic.zig").Diagnostic;

const no_node = document_module.none;

pub const Error = error{
    /// The schema doesn't parse or breaks a rule.
    SchemaInvalid,
    /// The document doesn't parse, doesn't fit its schema, or holds a value the Zig type can't
    /// (an integer out of its range, an item that isn't one of its tags).
    DocumentInvalid,
    /// The Zig type and the schema disagree; the diagnostic names both.
    TypeMismatch,
    NodeBufferFull,
    SchemaBufferFull,
    /// The caller's output buffer is too small for the document's slices and strings.
    OutputBufferFull,
};

/// The memory a decode works in, reused by the next one: the document's nodes and the
/// schema's tables.
pub const Scratch = struct {
    nodes: []document_module.Node,
    declarations: []schema_module.Declaration,
    members: []schema_module.Member,
    types: []schema_module.Type,
    /// The nodes of the schema's defaults; none for a schema without any.
    default_nodes: []document_module.Node = &.{},
};

pub const Input = struct {
    document_path: []const u8,
    document: []const u8,
    schema_path: []const u8,
    schema: []const u8,
    /// The items of the enums whose items `T` holds as places, but those the document or the
    /// schema has (items.zig).
    items: []const Items = &.{},
};

pub fn decode(
    comptime T: type,
    input: Input,
    scratch: Scratch,
    output: []u8,
    diagnostic: *Diagnostic,
) Error!T {
    const schema = try schema_module.parse(input.schema, .{
        .declarations = scratch.declarations,
        .members = scratch.members,
        .types = scratch.types,
        .default_nodes = scratch.default_nodes,
    }, input.schema_path, true, diagnostic);
    const document = try document_module.parse(
        input.document,
        scratch.nodes,
        input.document_path,
        diagnostic,
    );
    try check(&document, &schema, input.document_path, diagnostic);
    return decode_checked(T, .{
        .document_path = input.document_path,
        .document = &document,
        .schema_path = input.schema_path,
        .schema = &schema,
        .items = input.items,
    }, output, diagnostic);
}

/// A document and its schema, read, the document checked against it (check.zig).
pub const Checked = struct {
    document_path: []const u8,
    document: *const Document,
    schema_path: []const u8,
    schema: *const Schema,
    /// As `Input.items`.
    items: []const Items = &.{},
};

/// Decodes a document read before, as a linked story holds its data (spec §11.3.4.1): no
/// more memory than `output`, which `output_bytes_max` sizes.
pub fn decode_checked(
    comptime T: type,
    checked: Checked,
    output: []u8,
    diagnostic: *Diagnostic,
) Error!T {
    try agree(T, checked.schema, checked.items, checked.schema_path, diagnostic);
    // A field the document leaves out reads as its default (spec §3.6.4).
    const document = checked.schema.read_defaults(checked.document.*);
    var decoder: Decoder = .{
        .document = &document,
        .schema = checked.schema,
        .items = checked.items,
        .output = .init(output),
        .path = checked.document_path,
        .schema_path = checked.schema_path,
        .diagnostic = diagnostic,
    };
    var result: T = undefined;
    try decoder.run(T, &result);
    return result;
}

/// The bytes of `output` that decoding `document` into a `T` takes at most: every string as
/// long as it is written, and every array and map as if of T's largest element.
pub fn output_bytes_max(comptime T: type, document: *const Document) u64 {
    const element_bytes, const element_alignment = comptime largest_element(T);
    var total: u64 = document.source.len;
    if (element_bytes == 0) return total;
    for (document.nodes) |node| {
        if (node.tag != .array and node.tag != .map) continue;
        total += element_bytes * node.child_count + element_alignment;
    }
    assert(total >= document.source.len);
    return total;
}

/// At least `output_bytes_max` of the document that `source` spells, before it is read: each
/// array and map has a bracket, and each element of one is the first or follows a comma.
pub fn output_bytes_max_of_source(comptime T: type, source: []const u8) u64 {
    const element_bytes, const element_alignment = comptime largest_element(T);
    var brackets: u64 = 0;
    var commas: u64 = 0;
    for (source) |byte| {
        brackets += @intFromBool(byte == '[' or byte == '{');
        commas += @intFromBool(byte == ',');
    }
    return source.len + element_bytes * (brackets + commas) + element_alignment * brackets;
}

/// The size and the alignment of the largest element an array or a map of `T` has: 0 and 1
/// without one.
fn largest_element(comptime T: type) struct { u64, u64 } {
    @setEvalBranchQuota(type_table.evaluation_quota);
    var bytes: u64 = 0;
    var alignment: u64 = 1;
    for (type_table.reachable(T)) |Z| {
        const kind = type_table.kind_of(Z);
        if (kind != .slice and kind != .entries) continue;
        const Element = @typeInfo(Z).pointer.child;
        bytes = @max(bytes, @sizeOf(Element));
        alignment = @max(alignment, @alignOf(Element));
    }
    return .{ bytes, alignment };
}

const FrameKind = enum(u8) {
    /// Decode the node into the destination, of the frame's type.
    value,
    /// Decode the struct's field number `index`, then the ones after it.
    fields,
    /// Decode the array element `node` into element `index`, then its next siblings.
    elements,
    /// Decode the map entry `node` into entry `index`, then its next siblings.
    entries,
    /// Decode the map entry `node` into the `std.EnumArray`, then its next siblings.
    enum_entries,
};

const Frame = struct {
    kind: FrameKind,
    type_id: u16,
    node: u32,
    destination: *anyopaque,
    index: u32 = 0,
    /// The schema's type of the node: a struct's while its fields are decoded, but the
    /// elements' and the entries' values' while those are.
    schema_type: u32,
    /// The schema's member whose value the node is, or an element of: its marker is the
    /// node's. `no_member` for any other.
    member: u32 = no_member,
};

const no_member = schema_module.none;

/// Each level of nesting holds at most a continuation and the value under way.
const stack_capacity = 2 * limits.data_nesting_max + 4;

const Decoder = struct {
    document: *const Document,
    schema: *const Schema,
    items: []const Items,
    output: std.heap.FixedBufferAllocator,
    path: []const u8,
    /// Where an error in a default stands.
    schema_path: []const u8,
    diagnostic: *Diagnostic,
    stack: core.BoundedStack(Frame, stack_capacity) = .{},

    fn run(decoder: *Decoder, comptime T: type, result: *T) Error!void {
        @setEvalBranchQuota(type_table.evaluation_quota);
        const table = comptime type_table.reachable(T);
        decoder.push(.{
            .kind = .value,
            .type_id = 0,
            .node = Document.root,
            .destination = @ptrCast(result),
            .schema_type = decoder.schema.root_type,
        });
        // A node takes a frame of its own, one in an optional, one as an element or entry, and
        // one for each field of its struct, written or not; a field left out, its default's.
        const document = decoder.document;
        const nodes: u64 = document.nodes.len * (1 + document.defaults.len);
        const steps_max = nodes * (3 + comptime fields_max(table));
        var steps: u64 = 0;
        while (decoder.stack.pop()) |frame| : (steps += 1) {
            assert(steps < steps_max);
            inline for (table, 0..) |Z, id| {
                if (frame.type_id == id) try step(table, Z, decoder, frame);
            }
        }
    }

    fn push(decoder: *Decoder, frame: Frame) void {
        assert(decoder.document.has_node(frame.node));
        assert(frame.schema_type < decoder.schema.types.len);
        // The checked document nests no deeper than the stack holds.
        decoder.stack.push(frame) catch unreachable;
    }

    fn alloc(decoder: *Decoder, comptime E: type, count: u32) Error![]E {
        return decoder.output.allocator().alloc(E, count) catch error.OutputBufferFull;
    }

    /// A string node's or an entry's key's text, its escapes worked out in `buffer`, or an
    /// enum literal's name.
    fn text_of(
        decoder: *const Decoder,
        index: u32,
        buffer: *[limits.text_value_bytes_max]u8,
    ) []const u8 {
        const document = decoder.document;
        const node = document.node(index);
        if (node.tag == .@"enum") return document.name(index);
        // An entry's key is a string token, read the same way.
        const tag: document_module.NodeTag = if (node.tag == .entry) .string_escaped else node.tag;
        // The check allowed no string longer than the buffer.
        return values.decode_string(tag, document.text(index), buffer) catch unreachable;
    }

    /// As `text_of`, copied into the output.
    fn copy_string(decoder: *Decoder, index: u32) Error![]const u8 {
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        return decoder.copy_bytes(decoder.text_of(index, &buffer));
    }

    /// The tag of `Z` that an enum literal, a string or an entry's key names.
    fn tag_of(decoder: *Decoder, comptime Z: type, index: u32) Error!Z {
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const name = decoder.text_of(index, &buffer);
        return std.meta.stringToEnum(Z, name) orelse decoder.fail(
            index,
            "the Zig enum {s} has no tag '{s}'",
            .{ @typeName(Z), name },
        );
    }

    fn copy_bytes(decoder: *Decoder, bytes: []const u8) Error![]const u8 {
        assert(bytes.len <= limits.data_file_bytes_max);
        const copy = try decoder.alloc(u8, @intCast(bytes.len));
        @memcpy(copy, bytes);
        return copy;
    }

    /// The place of the item that `frame`'s node, an enum literal, names (§11.3.4.2), as a
    /// `Place`, the core's number.
    fn place_of(decoder: *Decoder, comptime Place: type, frame: Frame) Error!Place {
        const member = decoder.schema.members[frame.member];
        assert(member.marker.kind == .item);
        const name = decoder.document.name(frame.node);
        const enum_name = member.marker.name;
        const place = items_module.place_of(
            decoder.document,
            decoder.schema,
            decoder.items,
            enum_name,
            name,
        ) orelse return decoder.fail(frame.node, "the field '{s}' holds '.{s}', which is no " ++
            "item of {s}", .{ decoder.schema.member_name(frame.member), name, enum_name });
        return std.math.cast(Place, place) orelse decoder.fail(frame.node, "the place {d} of " ++
            "'.{s}' is out of range for the Zig type {s}", .{ place, name, @typeName(Place) });
    }

    /// As `place_of` for an item, in a non-exhaustive enum: its own tags name other values,
    /// `none` say, and any value but an item's.
    fn place_or_tag_of(decoder: *Decoder, comptime Z: type, frame: Frame) Error!Z {
        comptime assert(type_table.is_place(Z));
        const is_item = frame.member != no_member and
            decoder.schema.members[frame.member].marker.kind == .item;
        if (!is_item) return decoder.tag_of(Z, frame.node);
        const place = try decoder.place_of(@typeInfo(Z).@"enum".tag_type, frame);
        const value: Z = @fromBackingInt(place);
        const tag = std.enums.tagName(Z, value) orelse return value;
        return decoder.fail(frame.node, "the place {d} of '.{s}' is the tag '{s}' of the Zig " ++
            "type {s}", .{ place, decoder.document.name(frame.node), tag, @typeName(Z) });
    }

    fn fail(
        decoder: *Decoder,
        index: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{DocumentInvalid} {
        const document = decoder.document;
        const offset = document.node(index).start;
        // A default stands in the schema.
        const in_schema = document_module.is_default(index);
        const path = if (in_schema) decoder.schema_path else decoder.path;
        const source = if (in_schema) document.defaults_source else document.source;
        decoder.diagnostic.set(path, source, offset, format, arguments);
        return error.DocumentInvalid;
    }
};

/// The fields of the struct in `table` with the most.
fn fields_max(comptime table: []const type) u32 {
    @setEvalBranchQuota(type_table.evaluation_quota);
    var most: u32 = 0;
    for (table) |Z| {
        if (type_table.kind_of(Z) != .@"struct") continue;
        most = @max(most, @typeInfo(Z).@"struct".field_names.len);
    }
    return most;
}

fn step(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
) Error!void {
    const kind = comptime type_table.kind_of(Z);
    switch (frame.kind) {
        .value => return decode_value(table, Z, decoder, frame),
        .fields => switch (kind) {
            .@"struct" => return decode_field(table, Z, decoder, frame),
            else => unreachable,
        },
        .elements => return decode_element(table, Z, decoder, frame),
        .entries => switch (kind) {
            .@"struct" => if (@hasDecl(Z, "kreate_data_entry")) {
                return decode_entry(table, Z, decoder, frame);
            } else unreachable,
            else => unreachable,
        },
        .enum_entries => switch (kind) {
            .enum_array => return decode_enum_entry(table, Z, decoder, frame),
            else => unreachable,
        },
    }
}

fn decode_value(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
) Error!void {
    const target: *Z = @ptrCast(@alignCast(frame.destination));
    const index = frame.node;
    const document = decoder.document;
    assert(document.has_node(index));
    const node = document.node(index);
    switch (comptime type_table.kind_of(Z)) {
        .bool => target.* = node.tag == .true,
        .int => if (node.tag == .@"enum") {
            target.* = try decoder.place_of(Z, frame);
        } else {
            // The check proved a 32-bit whole number.
            const value = values.parse_integer(document.text(index)).?;
            target.* = std.math.cast(Z, value) orelse return decoder.fail(index, "{d} is out " ++
                "of range for the Zig type {s}", .{ value, @typeName(Z) });
        },
        .float => target.* = @floatCast(values.parse_float(document.text(index))),
        .string => target.* = try decoder.copy_string(index),
        .@"enum" => target.* = if (comptime type_table.is_place(Z))
            try decoder.place_or_tag_of(Z, frame)
        else
            try decoder.tag_of(Z, index),
        .void => {},
        .optional => if (node.tag == .null) {
            target.* = null;
        } else if (comptime is_written_at_once(type_table.kind_of(@typeInfo(Z).optional.child))) {
            // An optional slice has no flag: its null is the slice's pointer. Set from an
            // `undefined` slice it may read as null (ReleaseSafe does), so the slice is made
            // first and the optional set from it. Its elements' frames point at their own
            // memory, not at this local.
            const Child = @typeInfo(Z).optional.child;
            var child: Child = undefined;
            if (comptime type_table.kind_of(Child) == .string) {
                child = try decoder.copy_string(index);
            } else {
                try decode_list(table, Child, decoder, frame, &child);
            }
            target.* = child;
        } else {
            const Child = @typeInfo(Z).optional.child;
            // The optional has a flag of its own, which this sets: the payload is decoded in
            // place by the frame below.
            comptime assert(@sizeOf(Z) > @sizeOf(Child));
            target.* = @as(Child, undefined);
            var payload = frame;
            payload.type_id = comptime type_table.id_of(table, Child);
            payload.destination = @ptrCast(&target.*.?);
            decoder.push(payload);
        },
        .slice, .entries => try decode_list(table, Z, decoder, frame, target),
        .enum_array => try decode_enum_array(table, Z, decoder, frame, target),
        .@"struct" => if (@typeInfo(Z).@"struct".field_names.len > 0) decoder.push(.{
            .kind = .fields,
            .type_id = comptime type_table.id_of(table, Z),
            .node = index,
            .destination = @ptrCast(target),
            .schema_type = frame.schema_type,
        }),
        .tagged_union => try decode_union(table, Z, decoder, frame, target),
    }
}

/// The kinds whose value is written whole by the time its decode returns: a string's bytes,
/// and a list's slice (its elements are filled later, in their own memory).
fn is_written_at_once(comptime kind: type_table.Kind) bool {
    return kind == .string or kind == .slice or kind == .entries;
}

/// An array into `[]const E`, or a map into `[]const Entry(V)`: the slice is allocated, and
/// its elements follow in frames.
fn decode_list(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
    target: *Z,
) Error!void {
    const Element = @typeInfo(Z).pointer.child;
    const node = decoder.document.node(frame.node);
    assert(node.tag == .array or node.tag == .map);
    const elements = try decoder.alloc(Element, node.child_count);
    target.* = elements;
    if (node.child_count == 0) return;
    const kind = comptime type_table.kind_of(Z);
    decoder.push(.{
        .kind = if (kind == .entries) .entries else .elements,
        .type_id = comptime type_table.id_of(table, Element),
        .node = node.first_child,
        .destination = @ptrCast(elements.ptr),
        .schema_type = decoder.schema.types[frame.schema_type].child,
        .member = frame.member,
    });
}

fn decode_element(
    comptime table: []const type,
    comptime E: type,
    decoder: *Decoder,
    frame: Frame,
) Error!void {
    const base: [*]E = @ptrCast(@alignCast(frame.destination));
    assert(frame.kind == .elements);
    const next = decoder.document.node(frame.node).next_sibling;
    if (next != no_node) {
        var continuation = frame;
        continuation.node = next;
        continuation.index += 1;
        decoder.push(continuation);
    }
    decoder.push(.{
        .kind = .value,
        .type_id = comptime type_table.id_of(table, E),
        .node = frame.node,
        .destination = @ptrCast(&base[frame.index]),
        .schema_type = frame.schema_type,
        .member = frame.member,
    });
}

fn decode_entry(
    comptime table: []const type,
    comptime E: type,
    decoder: *Decoder,
    frame: Frame,
) Error!void {
    const base: [*]E = @ptrCast(@alignCast(frame.destination));
    const document = decoder.document;
    assert(document.node(frame.node).tag == .entry);
    const next = document.node(frame.node).next_sibling;
    if (next != no_node) {
        var continuation = frame;
        continuation.node = next;
        continuation.index += 1;
        decoder.push(continuation);
    }
    base[frame.index].key = if (@FieldType(E, "key") == []const u8)
        try decoder.copy_string(frame.node)
    else
        try decoder.tag_of(@FieldType(E, "key"), frame.node);
    decoder.push(.{
        .kind = .value,
        .type_id = comptime type_table.id_of(table, @FieldType(E, "value")),
        .node = document.value(frame.node),
        .destination = @ptrCast(&base[frame.index].value),
        .schema_type = frame.schema_type,
    });
}

/// A map into `std.EnumArray(K, V)`: its keys must be exactly K's tags, each once (the check
/// already refused a key written twice).
fn decode_enum_array(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
    target: *Z,
) Error!void {
    const document = decoder.document;
    const node = document.node(frame.node);
    assert(node.tag == .map);
    var child = node.first_child;
    while (child != no_node) : (child = document.node(child).next_sibling) {
        const key = document.entry_key(child);
        if (std.meta.stringToEnum(Z.Key, key) == null) {
            return decoder.fail(
                child,
                "the Zig enum {s} has no tag '{s}'",
                .{ @typeName(Z.Key), key },
            );
        }
    }
    if (node.child_count != Z.len) {
        return decoder.fail(frame.node, "{d} keys, but the Zig enum {s} has {d} tags: write " ++
            "each once", .{ node.child_count, @typeName(Z.Key), Z.len });
    }
    target.* = undefined;
    if (node.child_count == 0) return;
    decoder.push(.{
        .kind = .enum_entries,
        .type_id = comptime type_table.id_of(table, Z),
        .node = node.first_child,
        .destination = @ptrCast(target),
        .schema_type = decoder.schema.types[frame.schema_type].child,
    });
}

fn decode_enum_entry(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
) Error!void {
    const target: *Z = @ptrCast(@alignCast(frame.destination));
    const document = decoder.document;
    const next = document.node(frame.node).next_sibling;
    if (next != no_node) {
        var continuation = frame;
        continuation.node = next;
        decoder.push(continuation);
    }
    const key = std.meta.stringToEnum(Z.Key, document.entry_key(frame.node)).?;
    decoder.push(.{
        .kind = .value,
        .type_id = comptime type_table.id_of(table, Z.Value),
        .node = document.value(frame.node),
        .destination = @ptrCast(target.getPtr(key)),
        .schema_type = frame.schema_type,
    });
}

/// The struct's field number `frame.index`: its value from the document, or else the schema's
/// default, or else the Zig field's default or null (the agreement check proved one of them
/// exists where the schema marks it optional), or else an empty list. The next field follows
/// in its own frame.
fn decode_field(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
) Error!void {
    const target: *Z = @ptrCast(@alignCast(frame.destination));
    @setEvalBranchQuota(type_table.evaluation_quota);
    const info = @typeInfo(Z).@"struct";
    assert(frame.index < info.field_names.len);
    if (frame.index + 1 < info.field_names.len) {
        var continuation = frame;
        continuation.index += 1;
        decoder.push(continuation);
    }
    const document = decoder.document;
    const schema = decoder.schema;
    const declaration = schema.types[frame.schema_type].child;
    inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attrs, i| {
        if (frame.index == i) {
            // The agreement check found the field in the schema.
            const member = schema.find_member(declaration, name).?;
            const written = document.find_field(frame.node, name);
            const default = schema.default_value(member) orelse no_node;
            const value = if (written == no_node) default else written;
            if (value != no_node and document.node(value).tag != .null) {
                decoder.push(.{
                    .kind = .value,
                    .type_id = comptime type_table.id_of(table, Field),
                    .node = value,
                    .destination = @ptrCast(&@field(target.*, name)),
                    .schema_type = schema.members[member].type,
                    .member = member,
                });
            } else if (written != no_node and @typeInfo(Field) == .optional) {
                // A written `null` is null, whatever the defaults.
                if (comptime @typeInfo(Field) != .optional) unreachable;
                @field(target.*, name) = null;
            } else if (comptime attrs.defaultValue(Field)) |own| {
                @field(target.*, name) = own;
            } else {
                if (schema.types[schema.members[member].type].optional) {
                    if (comptime @typeInfo(Field) != .optional) unreachable;
                    @field(target.*, name) = null;
                } else {
                    // Any other field is written, the check found.
                    assert(schema.may_be_left_out(member));
                    try decode_left_out(Field, decoder, frame.node, name, &@field(target.*, name));
                }
            }
        }
    }
}

/// A list or map that the struct of node `parent` leaves out: empty.
fn decode_left_out(
    comptime Field: type,
    decoder: *Decoder,
    parent: u32,
    name: []const u8,
    target: *Field,
) Error!void {
    const List = if (@typeInfo(Field) == .optional) @typeInfo(Field).optional.child else Field;
    assert(decoder.document.node(parent).tag == .@"struct");
    switch (comptime type_table.kind_of(List)) {
        .slice, .entries => target.* = @as(List, &.{}),
        // Its map must have every key.
        .enum_array => return decoder.fail(parent, "missing field '{s}': the Zig enum {s} " ++
            "has {d} tags: write each once", .{ name, @typeName(List.Key), List.len }),
        // The agreement check found a list's or a map's type.
        else => unreachable,
    }
}

fn decode_union(
    comptime table: []const type,
    comptime Z: type,
    decoder: *Decoder,
    frame: Frame,
    target: *Z,
) Error!void {
    const document = decoder.document;
    const schema = decoder.schema;
    const index = frame.node;
    assert(document.node(index).tag == .@"union" or document.node(index).tag == .@"enum");
    const name = document.name(index);
    @setEvalBranchQuota(type_table.evaluation_quota);
    const info = @typeInfo(Z).@"union";
    const declaration = schema.types[frame.schema_type].child;
    inline for (info.field_names, info.field_types) |field_name, Field| {
        if (std.mem.eql(u8, field_name, name)) {
            if (Field == void) {
                target.* = @unionInit(Z, field_name, {});
                return;
            }
            target.* = @unionInit(Z, field_name, undefined);
            decoder.push(.{
                .kind = .value,
                .type_id = comptime type_table.id_of(table, Field),
                .node = document.value(index),
                .destination = @ptrCast(&@field(target.*, field_name)),
                .schema_type = schema.members[schema.find_member(declaration, name).?].type,
            });
            return;
        }
    }
    // The agreement check proved every schema case is a field.
    unreachable;
}
