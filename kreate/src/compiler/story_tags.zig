//! The tag schema (spec §3.7.3, §9.4.5, §13.2.8, M3.2.5): `tags.ziggy-schema` at the story's
//! root, a schema without a document, is one struct whose fields are the tag keys. With it,
//! every tag, the story's too, reads `KEY: VALUE` with a declared key, and a value reads as
//! the field's type: a whole number, a number, a case of the field's union by its name, or
//! text. The link checks each tag as written. One with inline logic it checks as far as its
//! text goes before the logic: its key, if that comes first. The runtime checks its value
//! when it is delivered (§13.3.9), by the same `failure_of`.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const core = @import("core");
const limits = core.limits;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_data = @import("story_data.zig");
const story_suggestions = @import("story_suggestions.zig");

const schema_module = kreate_data.schema;
const Schema = schema_module.Schema;
const values = kreate_data.values;
const Sink = story_diagnostics.Sink;
const Imported = story_import.Imported;
const Unit = unit_module.Unit;
const Nearest = core.nearest.Nearest;
const Span = story_suggestions.Span;

/// The tag schema's path at the story's root.
pub const path = "tags.ziggy-schema";

/// The bytes of the longest tag text this check reads: a tag's text before any logic.
const text_bytes_max = 1024;

/// Checks every tag of `imported` against the tag schema `schema`.
pub fn check(imported: *const Imported, schema: *const Schema, sink: *Sink) void {
    const keys = keys_of(schema) orelse {
        const message = "a tag schema is one struct, its fields the tag keys";
        return sink.add(path, .tool, null, message);
    };
    if (schema.declarations[keys].member_count > limits.tag_keys_max) {
        sink.add(path, .limit, null, "a tag schema declares at most 256 tag keys");
    }
    if (!check_fields(schema, keys, sink)) return;
    for (imported.units, 0..) |unit_image, unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        const file = imported.listing.files[unit_image.file];
        for (unit.tables.messages) |message| {
            if (message.kind_of() != .tag) continue;
            const tag: Tag = .{
                .unit = &unit,
                .message = message,
                .path = file.path,
                .source = file.bytes,
                .start = unit.position(message.position).offset,
            };
            check_tag(schema, &tag, sink);
        }
    }
}

/// The struct whose fields are the tag keys, or null for a schema of anything else.
pub fn keys_of(schema: *const Schema) ?u32 {
    assert(schema.root_type < schema.types.len);
    const root = schema.types[schema.root_type];
    if (root.tag != .named or root.optional) return null;
    return if (schema.declarations[root.child].kind == .@"struct") root.child else null;
}

/// Whether `check` reports nothing about `schema` itself: a linked story's always passes.
pub fn is_tag_schema(schema: *const Schema) bool {
    const keys = keys_of(schema) orelse return false;
    if (schema.declarations[keys].member_count > limits.tag_keys_max) return false;
    for (schema.members_of(keys)) |member| {
        if (value_type(schema, member.type) == null) return false;
    }
    return true;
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

pub const ValueType = union(enum) { whole, number, text, cases: u32 };

/// What a value of the schema type `type_index` reads as, or null for a type no tag holds.
pub fn value_type(schema: *const Schema, type_index: u32) ?ValueType {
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
    source: []const u8,
    /// The byte of its `#`.
    start: u32,

    /// Where `text` stands as it is written: the tag's first word after its `#`, or after its
    /// `:`. Null for one that is empty, or written with escapes.
    fn span_of(tag: *const Tag, text: []const u8, after: u8) ?Span {
        assert(after == '#' or after == ':');
        const start = std.mem.indexOfScalarPos(u8, tag.source, tag.start, after) orelse return null;
        const rest = tag.source[start + 1 ..];
        const blanks = rest.len - std.mem.trimStart(u8, rest, " ").len;
        if (text.len == 0 or !std.mem.startsWith(u8, rest[blanks..], text)) return null;
        const first: u32 = @intCast(start + 1 + blanks);
        return .{ .start = first, .end = first + @as(u32, @intCast(text.len)) };
    }

    /// Reports `message` at `span`, or at the `#`, and the name that `nearest` found for it.
    fn report(
        tag: *const Tag,
        span: ?Span,
        message: []const u8,
        nearest: ?*const Nearest,
        sink: *Sink,
    ) void {
        const nearly = if (span) |it|
            if (nearest) |found| story_suggestions.edit_at(found, tag.path, it) else null
        else
            null;
        sink.put(.{
            .path = tag.path,
            .code = .tool,
            .place = story_data.place_of(tag.source, if (span) |it| it.start else tag.start),
            .message = message,
            .nearly = nearly,
        });
    }
};

/// Why a tag's text fails a tag schema: slices of the text.
pub const Failure = union(enum) {
    /// It doesn't read `KEY: VALUE`.
    no_colon,
    unknown_key: []const u8,
    wrong_value: struct { key: []const u8, value: []const u8, expected: ValueType },
};

/// Whether the tag `text`, its inline logic worked out, reads `KEY: VALUE` with a key of
/// `schema`, a tag schema, and a value of the key's type: null, or why it doesn't.
pub fn failure_of(schema: *const Schema, text: []const u8) ?Failure {
    const keys = keys_of(schema).?;
    const colon = std.mem.indexOfScalar(u8, text, ':') orelse return .no_colon;
    const key = std.mem.trim(u8, text[0..colon], " ");
    const field = schema.find_member(keys, key) orelse return .{ .unknown_key = key };
    const value = std.mem.trim(u8, text[colon + 1 ..], " ");
    // A tag schema's fields each hold a tag value.
    const expected = value_type(schema, schema.members[field].type).?;
    if (reads_as(schema, expected, value)) return null;
    return .{ .wrong_value = .{ .key = key, .value = value, .expected = expected } };
}

/// Whether the key of the tag that starts with `written`, its text up to its inline logic, is
/// marked `kreate: text`: such a tag is translated (§10.1.4).
pub fn is_translated(schema: *const Schema, written: []const u8) bool {
    return translated_field(schema, written) != null;
}

/// The field, a member of `schema`, of the key of the tag that starts with `written`, if it is
/// marked `kreate: text`.
pub fn translated_field(schema: *const Schema, written: []const u8) ?u32 {
    const keys = keys_of(schema).?;
    const colon = std.mem.indexOfScalar(u8, written, ':') orelse return null;
    const key = std.mem.trim(u8, written[0..colon], " ");
    const field = schema.find_member(keys, key) orelse return null;
    return if (schema.members[field].marker.kind == .text) field else null;
}

/// The text after the key of the tag `written`, if its key is marked `kreate: text`.
pub fn translated_text(schema: *const Schema, written: []const u8) ?[]const u8 {
    if (translated_field(schema, written) == null) return null;
    return value_of(written);
}

/// The text after a tag's key and `:`, which it has.
pub fn value_of(written: []const u8) []const u8 {
    const colon = std.mem.indexOfScalar(u8, written, ':').?;
    return std.mem.trim(u8, written[colon + 1 ..], " ");
}

/// The tag as written, up to its inline logic, if it has any: then only a wrong key is sure.
fn check_tag(schema: *const Schema, tag: *const Tag, sink: *Sink) void {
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
    const failure = failure_of(schema, buffer[0..length]) orelse return;
    switch (failure) {
        .no_colon => if (!logic) {
            const message = "with a tag schema, a tag reads 'KEY: VALUE'";
            tag.report(null, message, null, sink);
        },
        .unknown_key => |key| report_key(schema, tag, key, sink),
        .wrong_value => |wrong| if (!logic) {
            report_value(schema, tag, wrong.key, wrong.expected, wrong.value, sink);
        },
    }
}

fn reads_as(schema: *const Schema, expected: ValueType, value: []const u8) bool {
    assert(std.mem.trim(u8, value, " ").len == value.len);
    return switch (expected) {
        .whole => value.len > 0 and values.parse_integer(value) != null,
        .number => value.len > 0 and
            (values.parse_integer(value) != null or is_decimal(value)),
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
fn report_key(schema: *const Schema, tag: *const Tag, key: []const u8, sink: *Sink) void {
    assert(tag.message.kind_of() == .tag);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A key, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", key) catch unreachable;
    writer.writeAll(" is no tag key of " ++ path) catch unreachable;
    const nearest = nearest_member(schema, keys_of(schema).?, key);
    tag.report(tag.span_of(key, '#'), writer.buffered(), &nearest, sink);
}

/// What `name` was meant to be of a struct's fields or a union's cases.
fn nearest_member(schema: *const Schema, declaration: u32, name: []const u8) Nearest {
    var nearest: Nearest = .init(name);
    const first = schema.declarations[declaration].first_member;
    for (schema.members_of(declaration), first..) |_, member| {
        nearest.offer(schema.member_name(@intCast(member)));
    }
    return nearest;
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
    // Where no value is written, the key stands for it.
    const span = tag.span_of(value, ':') orelse
        return tag.report(tag.span_of(key, '#'), writer.buffered(), null, sink);
    const nearest: ?Nearest = switch (expected) {
        .cases => |declaration| nearest_member(schema, declaration, value),
        .whole, .number, .text => null,
    };
    tag.report(span, writer.buffered(), if (nearest) |*it| it else null, sink);
}
