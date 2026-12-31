//! The edits that add what the cast lacks (spec §13.2.10): an entry for a character, or a tone
//! to a character's entry. Each inserts a few words into `cast.ziggy` and leaves every byte
//! that is there.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const story_data = @import("story_data.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_templates = @import("story_templates.zig");

const Document = kreate_data.document.Document;
const Edit = story_diagnostics.Edit;
const Schema = kreate_data.schema.Schema;
const Writer = std.Io.Writer;
const no_node = kreate_data.document.none;

pub const Buffer = [story_diagnostics.edit_bytes_max]u8;

/// The edit that adds an entry for the character at `path`, with a field for each the schema
/// asks for, empty: written into `buffer`. None when the cast is full, a field's type has no
/// empty value, or the entry is too long.
pub fn entry(read: *const story_data.Read, path: []const u8, buffer: *Buffer) ?Edit {
    assert(path.len > 0);
    for (path) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '.') return null;
    }
    const document = &read.document;
    const map = document.node(Document.root);
    assert(map.tag == .map);
    if (map.child_count >= limits.cast_members_max) return null;
    var writer: Writer = .fixed(buffer);
    const at = if (map.child_count == 0)
        write_only(&writer, &read.schema, document.source, map.start, path)
    else
        write_last(&writer, &read.schema, document, map.last_child, path);
    return insertion(at catch return null, writer.buffered());
}

const WriteError = Writer.Error || error{NoEmptyValue};

/// The first entry, after the map's brace at byte `start`. Gives back where it goes.
fn write_only(
    writer: *Writer,
    schema: *const Schema,
    source: []const u8,
    start: u32,
    path: []const u8,
) WriteError!u32 {
    assert(source[start] == '{');
    try write_member(writer, schema, path);
    try writer.writeByte(',');
    // What stands after the brace starts a line of its own.
    if (!ends_line(source[start + 1 ..])) try writer.writeByte('\n');
    return start + 1;
}

/// An entry after `last`, the map's last. Gives back where it goes.
fn write_last(
    writer: *Writer,
    schema: *const Schema,
    document: *const Document,
    last: u32,
    path: []const u8,
) WriteError!u32 {
    const source = document.source;
    const end = document.node(document.value(last)).end;
    const rest = source[end..];
    const blanks = rest.len - std.mem.trimStart(u8, rest, " \r\n").len;
    const has_comma = blanks < rest.len and rest[blanks] == ',';
    if (!has_comma) {
        try writer.writeByte(',');
        try write_member(writer, schema, path);
        return end;
    }
    try write_member(writer, schema, path);
    try writer.writeByte(',');
    const after: u32 = end + @as(u32, @intCast(blanks)) + 1;
    // A comment after the comma is the last entry's.
    return if (ends_line(source[after..])) after + line_length(source[after..]) else after;
}

/// Whether only blanks or a comment stand in `rest` before its line ends.
fn ends_line(rest: []const u8) bool {
    const line = std.mem.trimStart(u8, rest[0..line_length(rest)], " ");
    return (line.len == 0 or std.mem.startsWith(u8, line, "//")) and line_length(rest) < rest.len;
}

fn line_length(rest: []const u8) u32 {
    return @intCast(std.mem.indexOfAny(u8, rest, "\r\n") orelse rest.len);
}

/// `"market.wren": .{ .tones = [] }` on a line of its own.
fn write_member(writer: *Writer, schema: *const Schema, path: []const u8) WriteError!void {
    const root = schema.types[schema.root_type];
    assert(root.tag == .map);
    const member_type = schema.types[root.child];
    // The template's root is a map of structs, and the cast's schema fits it.
    assert(member_type.tag == .named);
    try writer.print("\n    \"{s}\": .{{", .{path});
    const first = schema.declarations[member_type.child].first_member;
    var is_first = true;
    for (schema.members_of(member_type.child), first..) |member, index| {
        const found = schema.types[member.type];
        if (found.optional) continue;
        var digits: [11]u8 = undefined;
        const range = member.marker.range;
        const whole = if (range.contains(0)) 0 else range.first;
        const value = switch (found.tag) {
            .bytes => "\"\"",
            .int => std.fmt.bufPrint(&digits, "{d}", .{whole}) catch unreachable,
            .float => "0.0",
            .bool => "false",
            .slice => "[]",
            .map => "{}",
            .any, .named => return error.NoEmptyValue,
        };
        try writer.print("{s} .{s} = {s}", .{
            if (is_first) "" else ",", schema.member_name(@intCast(index)), value,
        });
        is_first = false;
    }
    try writer.writeAll(if (is_first) "}" else " }");
}

/// The edit that adds `tone` to `tones`, the array of a character's entry. None when it is full,
/// or `tone` needs an escape.
pub fn tone_of(document: *const Document, tones: u32, tone: []const u8, buffer: *Buffer) ?Edit {
    if (!is_plain(tone)) return null;
    const array = document.node(tones);
    assert(array.tag == .array);
    if (array.child_count >= limits.tones_per_cast_member_max) return null;
    var writer: Writer = .fixed(buffer);
    if (array.child_count == 0) {
        writer.print("\"{s}\"", .{tone}) catch return null;
        return insertion(array.start + 1, writer.buffered());
    }
    const last = document.node(array.last_child);
    // A comma after lines of text needs a line of its own.
    if (last.tag == .string_lines) return null;
    writer.print(", \"{s}\"", .{tone}) catch return null;
    return insertion(last.end, writer.buffered());
}

/// The edit that gives the cast's `entry`, which leaves its tones out, `tone` as its only one.
/// None when it has them, or `tone` needs an escape.
pub fn tones_with(
    document: *const Document,
    entry_node: u32,
    tone: []const u8,
    buffer: *Buffer,
) ?Edit {
    if (!is_plain(tone)) return null;
    const member_node = document.value(entry_node);
    // A `null` is no list, but it is written.
    if (document.find_field(member_node, "tones") != no_node) return null;
    const member = document.node(member_node);
    var writer: Writer = .fixed(buffer);
    if (member.child_count == 0) {
        const start: u32 = member.start + 2;
        assert(std.mem.eql(u8, document.source[member.start..start], ".{"));
        const is_closed = document.source[start] == '}';
        writer.print(" .tones = [\"{s}\"]{s}", .{ tone, if (is_closed) " " else "" }) catch
            return null;
        return insertion(start, writer.buffered());
    }
    const last = document.node(document.value(member.last_child));
    if (last.tag == .string_lines) return null;
    writer.print(", .tones = [\"{s}\"]", .{tone}) catch return null;
    return insertion(last.end, writer.buffered());
}

/// Whether `tone` stands between quotes as it is.
fn is_plain(tone: []const u8) bool {
    assert(tone.len > 0);
    for (tone) |byte| {
        if (std.ascii.isControl(byte) or byte == '"' or byte == '\\') return false;
    }
    return true;
}

fn insertion(at: u32, text: []const u8) Edit {
    assert(text.len > 0);
    return .{ .path = story_templates.cast.path, .start = at, .end = at, .text = text };
}
