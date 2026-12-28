//! The tag schema at the link (spec §3.7.3, §9.4.5, §13.2.8, M3.2.5): `tags.ziggy-schema` at
//! the story's root, a schema without a document, is one struct whose fields are the tag
//! keys. With it, every tag, the story's too, reads `KEY: VALUE` with a declared key, and a
//! value as written reads as the field's type: a whole number, a number, a case of the
//! field's union by its name, or text. A tag with inline logic is checked as far as its
//! text goes before the logic: its key, if that comes first; its value when it is delivered.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_data = @import("story_data.zig");

const schema_module = kreate_data.schema;
const Schema = schema_module.Schema;
const values = kreate_data.values;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const Imported = story_import.Imported;
const Unit = unit_module.Unit;

/// The tag schema's path at the story's root.
pub const path = "tags.ziggy-schema";

/// The bytes of the longest tag text this check reads: a tag's text before any logic.
const text_bytes_max = 1024;

/// Checks every tag of `imported` against the tag schema `schema`.
pub fn check(imported: *const Imported, schema: *const Schema, sink: *Sink) void {
    assert(schema.root_type < schema.types.len);
    const root = schema.types[schema.root_type];
    const is_struct = root.tag == .named and !root.optional and
        schema.declarations[root.child].kind == .@"struct";
    if (!is_struct) {
        const message = "a tag schema is one struct, its fields the tag keys";
        return sink.add(path, .tool, null, message);
    }
    if (schema.declarations[root.child].member_count > limits.tag_keys_max) {
        sink.add(path, .limit, null, "a tag schema declares at most 256 tag keys");
    }
    if (!check_fields(schema, root.child, sink)) return;
    for (imported.units, 0..) |unit_image, unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        const file = imported.listing.files[unit_image.file].path;
        for (unit.tables.messages) |message| {
            if (message.kind_of() != .tag) continue;
            const position = unit.position(message.position);
            const tag: Tag = .{
                .unit = &unit,
                .message = message,
                .path = file,
                .place = .{ .line = position.line, .column = position.column },
            };
            check_tag(schema, root.child, &tag, sink);
        }
    }
}

/// Whether each field of the struct `keys` holds a type a tag's value reads as.
fn check_fields(schema: *const Schema, keys: u32, sink: *Sink) bool {
    assert(schema.declarations[keys].kind == .@"struct");
    var fits = true;
    const first = schema.declarations[keys].first_member;
    for (schema.members_of(keys), first..) |member, member_index| {
        if (value_type(schema, member.type) != null) continue;
        fits = false;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        unit_names.write_quoted(&writer, "", schema.member_name(@intCast(member_index))) catch
            unreachable;
        writer.writeAll(" holds no tag value: a number, a union or text") catch unreachable;
        const place = story_data.place_of(schema.source, member.name_start);
        sink.add(path, .tool, place, writer.buffered());
    }
    return fits;
}

const ValueType = union(enum) { whole, number, text, cases: u32 };

/// What a value of the schema type `type_index` reads as, or null for a type no tag holds.
fn value_type(schema: *const Schema, type_index: u32) ?ValueType {
    assert(type_index < schema.types.len);
    const found = schema.types[type_index];
    return switch (found.tag) {
        .int => .whole,
        .float => .number,
        .bytes => .text,
        .named => named: {
            const declaration = schema.declarations[found.child];
            if (declaration.kind != .@"union") break :named null;
            for (schema.members_of(found.child)) |member| {
                if (member.type != schema_module.none) break :named null;
            }
            break :named .{ .cases = found.child };
        },
        .bool, .any, .slice, .map => null,
    };
}

/// A tag message, and where it stands.
const Tag = struct {
    unit: *const Unit,
    message: unit_module.unit_tables.Message,
    path: []const u8,
    place: Place,
};

/// The tag reads `KEY: VALUE`, the key a field of `keys` and the value of its type.
fn check_tag(schema: *const Schema, keys: u32, tag: *const Tag, sink: *Sink) void {
    assert(tag.message.kind_of() == .tag);
    var buffer: [text_bytes_max]u8 = undefined;
    var length: u32 = 0;
    var logic = false;
    const pieces = tag.unit.tables.message_pieces;
    const range = tag.message.pieces;
    for (pieces[range.start..][0..range.count]) |piece| {
        if (piece.kind_of() != .text) {
            logic = true;
            break;
        }
        const text = tag.unit.strings.get(piece.text);
        // A tag's text fits a line, which fits the buffer.
        assert(length + text.len <= buffer.len);
        @memcpy(buffer[length..][0..text.len], text);
        length += @intCast(text.len);
    }
    const text = buffer[0..length];
    const colon = std.mem.indexOfScalar(u8, text, ':') orelse {
        if (logic) return;
        const message = "with a tag schema, a tag reads 'KEY: VALUE'";
        return sink.add(tag.path, .tool, tag.place, message);
    };
    const key = std.mem.trim(u8, text[0..colon], " ");
    const field = schema.find_member(keys, key) orelse {
        return report_key(tag, key, sink);
    };
    if (logic) return;
    const value = std.mem.trim(u8, text[colon + 1 ..], " ");
    // The fields were checked to hold a tag value.
    const expected = value_type(schema, schema.members[field].type).?;
    if (reads_as(schema, expected, value)) return;
    report_value(schema, tag, key, expected, value, sink);
}

fn reads_as(schema: *const Schema, expected: ValueType, value: []const u8) bool {
    assert(std.mem.trim(u8, value, " ").len == value.len);
    return switch (expected) {
        .whole => values.parse_integer(value) != null,
        .number => values.parse_integer(value) != null or is_decimal(value),
        .text => true,
        .cases => |declaration| schema.find_member(declaration, value) != null,
    };
}

/// Whether `value` reads as a decimal number, `1.5` or `-0.25`.
fn is_decimal(value: []const u8) bool {
    const digits = if (value.len > 0 and value[0] == '-') value[1..] else value;
    const point = std.mem.indexOfScalar(u8, digits, '.') orelse return false;
    if (point == 0 or point + 1 == digits.len) return false;
    for (digits, 0..) |byte, index| {
        if (index != point and !std.ascii.isDigit(byte)) return false;
    }
    return true;
}

/// `'moodd' is no tag key of tags.ziggy-schema`.
fn report_key(tag: *const Tag, key: []const u8, sink: *Sink) void {
    assert(tag.message.kind_of() == .tag);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A key, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", key) catch unreachable;
    writer.writeAll(" is no tag key of " ++ path) catch unreachable;
    sink.add(tag.path, .tool, tag.place, writer.buffered());
}

/// `'mood' takes a case of 'Mood', not 'bright'`.
fn report_value(
    schema: *const Schema,
    tag: *const Tag,
    key: []const u8,
    expected: ValueType,
    value: []const u8,
    sink: *Sink,
) void {
    assert(expected != .text);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Three names, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", key) catch unreachable;
    switch (expected) {
        .whole => writer.writeAll(" takes a whole number") catch unreachable,
        .number => writer.writeAll(" takes a number") catch unreachable,
        .text => unreachable,
        .cases => |declaration| {
            writer.writeAll(" takes a case of ") catch unreachable;
            const name = schema.declaration_name(declaration);
            unit_names.write_quoted(&writer, "", name) catch unreachable;
        },
    }
    writer.writeAll(", not ") catch unreachable;
    unit_names.write_quoted(&writer, "", value) catch unreachable;
    sink.add(tag.path, .tool, tag.place, writer.buffered());
}
