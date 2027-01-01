//! Whether a Zig type agrees with a schema type (decided 2026-12-26, f24739d): every Zig field
//! is a schema field of a matching type, and the Zig type may leave schema fields out; a Zig
//! field with a default may stand for a `?T` schema field; any Zig integer stands for `int`,
//! any float for `float`; every case of a schema union is a tag of the Zig enum or union.
//! A disagreement is an error naming both: the Zig type and field, and the schema's place.
//!
//! The walk is a stack of (Zig type, schema type) pairs; a pair already checked is skipped, so
//! recursive types end.

const std = @import("std");
const assert = std.debug.assert;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const Marker = schema_module.Marker;
const items_module = @import("items.zig");
const type_table = @import("type_table.zig");
const Kind = type_table.Kind;
const Diagnostic = @import("diagnostic.zig").Diagnostic;
const document_module = @import("document.zig");
const Document = document_module.Document;
const values = @import("values.zig");

const Pair = struct {
    type_id: u16,
    schema_type: u32,
    /// The marker of the field the pair stands for: an `item` decides what `any` holds.
    marker: Marker = .{},
};

/// At most this many distinct pairs are checked; more is an error.
const pairs_max = 1024;

pub fn agree(
    comptime Root: type,
    schema: *const Schema,
    items: []const items_module.Items,
    schema_path: []const u8,
    diagnostic: *Diagnostic,
) error{TypeMismatch}!void {
    @setEvalBranchQuota(type_table.evaluation_quota);
    const table = comptime type_table.reachable(Root);
    var walk: Walk = .{
        .schema = schema,
        .items = items,
        .path = schema_path,
        .diagnostic = diagnostic,
    };
    try walk.add(
        .{ .type_id = 0, .schema_type = schema.root_type, .marker = schema.root_marker },
    );
    while (walk.pending > 0) {
        walk.pending -= 1;
        const pair = walk.stack[walk.pending];
        inline for (table, 0..) |T, id| {
            if (pair.type_id == id) try agree_one(table, T, &walk, pair);
        }
    }
    assert(walk.seen_count <= pairs_max);
}

const Walk = struct {
    schema: *const Schema,
    items: []const items_module.Items,
    path: []const u8,
    diagnostic: *Diagnostic,
    seen: [pairs_max]Pair = undefined,
    seen_count: u32 = 0,
    stack: [pairs_max]Pair = undefined,
    pending: u32 = 0,

    /// Queues a pair unless it was queued before.
    fn add(walk: *Walk, pair: Pair) error{TypeMismatch}!void {
        for (walk.seen[0..walk.seen_count]) |seen| {
            if (std.meta.eql(seen, pair)) return;
        }
        if (walk.seen_count == pairs_max) {
            return walk.fail(pair.schema_type, "more than {d} type pairs to check", .{pairs_max});
        }
        walk.seen[walk.seen_count] = pair;
        walk.seen_count += 1;
        assert(walk.pending < pairs_max);
        walk.stack[walk.pending] = pair;
        walk.pending += 1;
    }

    fn fail_at(
        walk: *Walk,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{TypeMismatch} {
        assert(offset < walk.schema.source.len);
        walk.diagnostic.set(walk.path, walk.schema.source, offset, format, arguments);
        return error.TypeMismatch;
    }

    fn fail(
        walk: *Walk,
        schema_type: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{TypeMismatch} {
        const offset = walk.schema.types[schema_type].start;
        walk.diagnostic.set(walk.path, walk.schema.source, offset, format, arguments);
        return error.TypeMismatch;
    }

    /// The schema type's text as written: `?[]Op`, `int`.
    fn written(walk: *const Walk, schema_type: u32) []const u8 {
        const types = walk.schema.types;
        var last = schema_type;
        while (types[last].tag == .slice or types[last].tag == .map) last = types[last].child;
        return walk.schema.source[types[schema_type].start..types[last].end];
    }
};

fn agree_one(
    comptime table: []const type,
    comptime T: type,
    walk: *Walk,
    pair: Pair,
) error{TypeMismatch}!void {
    const schema = walk.schema;
    assert(pair.schema_type < schema.types.len);
    const expected = schema.types[pair.schema_type];
    const kind = comptime type_table.kind_of(T);
    if (kind == .optional) {
        const Child = @typeInfo(T).optional.child;
        const child = comptime type_table.id_of(table, Child);
        return walk.add(
            .{ .type_id = child, .schema_type = pair.schema_type, .marker = pair.marker },
        );
    }
    const fits = switch (expected.tag) {
        .bytes => kind == .string or (kind == .@"enum" and pair.marker.kind == .area),
        .int => kind == .int,
        .float => kind == .float,
        .bool => kind == .bool,
        .any => pair.marker.kind == .item and
            (kind == .@"enum" or kind == .string or kind == .int),
        .slice => kind == .slice,
        .map => kind == .enum_array or (kind == .entries and
            (EntryKey(T) == []const u8 or pair.marker.kind == .area)),
        .named => kind == .@"struct" or kind == .@"enum" or kind == .tagged_union,
    };
    if (!fits) return mismatch(T, walk, pair.schema_type);
    const holds_place = kind == .int or (comptime type_table.is_place(T));
    if (expected.tag == .any and holds_place) {
        const enum_name = pair.marker.name;
        if (!items_module.are_known(schema, walk.items, enum_name)) {
            return walk.fail(pair.schema_type, "the Zig type {s} holds the place of an item of " ++
                "{s}, whose items the decode isn't given", .{ @typeName(T), enum_name });
        }
    }
    switch (kind) {
        .slice => {
            const Element = @typeInfo(T).pointer.child;
            const element = comptime type_table.id_of(table, Element);
            try walk.add(
                .{ .type_id = element, .schema_type = expected.child, .marker = pair.marker },
            );
        },
        .enum_array, .entries => {
            const Value = if (kind == .enum_array) T.Value else @FieldType(
                @typeInfo(T).pointer.child,
                "value",
            );
            const value = comptime type_table.id_of(table, Value);
            try walk.add(.{ .type_id = value, .schema_type = expected.child });
        },
        .@"struct" => try agree_struct(table, T, walk, pair.schema_type),
        .@"enum", .tagged_union => if (expected.tag == .named) {
            try agree_union(table, T, walk, pair.schema_type);
        },
        else => {},
    }
}

/// The type of the keys of a list of entries; `[]const u8` for any other type.
fn EntryKey(comptime T: type) type {
    if (type_table.kind_of(T) != .entries) return []const u8;
    return @FieldType(@typeInfo(T).pointer.child, "key");
}

fn mismatch(comptime T: type, walk: *Walk, schema_type: u32) error{TypeMismatch} {
    return walk.fail(schema_type, "the Zig type {s} doesn't fit the schema's {s}", .{
        @typeName(T),
        walk.written(schema_type),
    });
}

fn agree_struct(
    comptime table: []const type,
    comptime T: type,
    walk: *Walk,
    schema_type: u32,
) error{TypeMismatch}!void {
    const schema = walk.schema;
    assert(schema.types[schema_type].tag == .named);
    const declaration = schema.types[schema_type].child;
    if (schema.declarations[declaration].kind != .@"struct") return mismatch(T, walk, schema_type);
    @setEvalBranchQuota(type_table.evaluation_quota);
    const info = @typeInfo(T).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
        const member = schema.find_member(declaration, name) orelse return walk.fail(
            schema_type,
            "the Zig field {s}.{s} has no field in the schema's {s}",
            .{ @typeName(T), name, schema.declaration_name(declaration) },
        );
        const member_type = schema.members[member].type;
        const optional_in_zig = @typeInfo(Field) == .optional or attrs.default_value_ptr != null;
        if (schema.types[member_type].optional and !optional_in_zig) {
            return walk.fail(member_type, "the Zig field {s}.{s} needs a default or a `?`: the " ++
                "schema's {s}.{s} is optional", .{
                @typeName(T),
                name,
                schema.declaration_name(declaration),
                name,
            });
        }
        if (comptime attrs.defaultValue(Field)) |own| {
            if (schema.default_value(member)) |value| {
                try agree_default(Field, own, walk, @typeName(T), member, value);
            }
        }
        try walk.add(.{
            .type_id = comptime type_table.id_of(table, Field),
            .schema_type = member_type,
            .marker = schema.members[member].marker,
        });
    }
}

/// A Zig field's own default is the schema's, the default node `value` of the field `member`
/// (spec §11.3.4), or the field gives none where a decode can't tell: a union's case with a
/// value, an item's place.
fn agree_default(
    comptime Field: type,
    own: Field,
    walk: *Walk,
    owner: []const u8,
    member: u32,
    value: u32,
) error{TypeMismatch}!void {
    const schema = walk.schema;
    const empty: Document = .{ .source = schema.source, .nodes = &.{} };
    const document = schema.read_defaults(empty);
    assert(document_module.is_default(value));
    const is_optional = @typeInfo(Field) == .optional;
    const Child = if (is_optional) @typeInfo(Field).optional.child else Field;
    const same: ?bool = if (is_optional) same: {
        if (document.node(value).tag == .null) break :same own == null;
        const written = own orelse break :same false;
        break :same same_value(Child, written, &document, value);
    } else same_value(Child, own, &document, value);
    const text = schema.default_text(member).?;
    const offset = schema.members[member].default.start;
    const name = schema.member_name(member);
    if (same == null) return walk.fail_at(offset, "the Zig field {s}.{s} gives a default of " ++
        "its own, which a decode can't compare with the schema's '{s}': give none", .{
        owner,
        name,
        text,
    });
    if (!same.?) return walk.fail_at(offset, "the Zig field {s}.{s} has a default that " ++
        "differs from the schema's '{s}'", .{ owner, name, text });
}

/// Whether `own` is the value at the default node `value`, or null where that can't be told.
fn same_value(comptime Child: type, own: Child, document: *const Document, value: u32) ?bool {
    const found = document.node(value);
    const text = document.text(value);
    assert(found.tag != .null);
    return switch (comptime type_table.kind_of(Child)) {
        .int => if (found.tag == .integer)
            @as(i128, values.parse_integer(text).?) == @as(i128, own)
        else
            null,
        .float => @as(Child, @floatCast(values.parse_float(text))) == own,
        .bool => (found.tag == .true) == own,
        .@"enum" => if (found.tag == .@"enum")
            std.mem.eql(u8, @tagName(own), document.name(value))
        else
            null,
        .tagged_union => if (found.tag == .@"enum")
            std.mem.eql(u8, @tagName(std.meta.activeTag(own)), document.name(value))
        else
            null,
        else => null,
    };
}

/// Every case of the schema's union is a tag of the Zig enum or a field of the Zig union, with
/// a payload exactly where the schema has one.
fn agree_union(
    comptime table: []const type,
    comptime T: type,
    walk: *Walk,
    schema_type: u32,
) error{TypeMismatch}!void {
    const schema = walk.schema;
    assert(schema.types[schema_type].tag == .named);
    const declaration = schema.types[schema_type].child;
    if (schema.declarations[declaration].kind != .@"union") return mismatch(T, walk, schema_type);
    const first = schema.declarations[declaration].first_member;
    for (schema.members_of(declaration), first..) |member, member_index| {
        const case = schema.member_name(@intCast(member_index));
        if (comptime type_table.kind_of(T) == .@"enum") {
            if (member.type != schema_module.none or std.meta.stringToEnum(T, case) == null) {
                return missing_case(T, walk, schema_type, case);
            }
        } else {
            try agree_case(table, T, walk, schema_type, case, member.type);
        }
    }
}

/// One case of the schema's union against the Zig union's field of the same name.
fn agree_case(
    comptime table: []const type,
    comptime T: type,
    walk: *Walk,
    schema_type: u32,
    case: []const u8,
    payload: u32,
) error{TypeMismatch}!void {
    @setEvalBranchQuota(type_table.evaluation_quota);
    const info = @typeInfo(T).@"union";
    inline for (info.field_names, info.field_types) |name, Field| {
        if (std.mem.eql(u8, name, case)) {
            if ((Field == void) != (payload == schema_module.none)) {
                return missing_case(T, walk, schema_type, case);
            }
            if (Field == void) return;
            return walk.add(.{
                .type_id = comptime type_table.id_of(table, Field),
                .schema_type = payload,
            });
        }
    }
    return missing_case(T, walk, schema_type, case);
}

fn missing_case(
    comptime T: type,
    walk: *Walk,
    schema_type: u32,
    case: []const u8,
) error{TypeMismatch} {
    const format = "the Zig type {s} has no case '{s}' as the schema's {s} has it";
    return walk.fail(schema_type, format, .{
        @typeName(T),
        case,
        walk.written(schema_type),
    });
}
