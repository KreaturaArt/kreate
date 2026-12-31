//! The name at a place of a Ziggy file (names.zig). In a document: a path for the host, an
//! item, a field or a case, which its schema has, or a name in a text template. In a schema: a
//! field or a case, or the NAME of a marker.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const names = @import("names.zig");
const names_in_template = @import("names_in_template.zig");
const ranges = @import("ranges.zig");

const memory_carver = compiler.memory_carver;
const story_data = compiler.story_data;
const story_resolve = compiler.story_resolve;
const Document = kreate_data.document.Document;
const Meaning = names.Meaning;
const Member = names.Member;
const Name = names.Name;
const Read = story_data.Read;
const Schema = kreate_data.schema.Schema;
const Span = ranges.Span;
const Story = names.Story;
const StoryName = kreate_data.StoryName;

const no_node = kreate_data.document.none;
const no_type = kreate_data.schema.none;

pub fn find_in_document(story: *const Story, document: *const DocumentRead, offset: u32) ?Name {
    const read = document.read;
    for (read.found.list()) |name| {
        const node = read.document.node(name.node);
        if (offset < node.start or offset > node.end) continue;
        switch (name.kind) {
            .area, .character => return find_in_path(story, &read.document, name, offset),
            .declared, .used => {
                const item = item_named(story, name.spelled(&read.document)) orelse return null;
                const span: Span = .{ .start = node.start, .end = node.end };
                return .{ .span = span, .meaning = .{ .declaration = item } };
            },
            .plural => {},
            .template => {
                const data_file = document.data_file orelse return null;
                const find = names_in_template.find_name;
                return find(story, data_file, &read, name.node, name.member, offset);
            },
        }
    }
    const span, const found = part_at(&read, offset) orelse return null;
    switch (found) {
        .member => |member| return .{ .span = span, .meaning = .{ .member = .{
            .file = document.schema_file,
            .schema = read.schema,
            .index = member,
        } } },
        .entry => |entry| return .{
            .span = span,
            .meaning = .{
                .value = .{
                    // No path steps into a tool file.
                    .data_file = document.data_file orelse return null,
                    .type = entry.type,
                    .node = read.document.value(entry.node),
                    .name = read.document.entry_key(entry.node),
                },
            },
        },
    }
}

/// A document with its schema, whose file that is, and which of the tree's data files the two
/// are: none for a tool file.
pub const DocumentRead = struct { read: Read, schema_file: u32, data_file: ?u32 };

/// The document `file` and its schema as the link read them, or, for a tool file, read again.
/// Null for one without a schema, or that there is no memory to read.
pub fn read_of(story: *const Story, file: u32) ?DocumentRead {
    const linking = story.linking;
    for (linking.tree.data_files, linking.documents.reads, 0..) |data_file, read, index| {
        if (data_file.document != file) continue;
        return .{
            .read = read orelse return null,
            .schema_file = data_file.schema,
            .data_file = @intCast(index),
        };
    }
    const files = story.files();
    const schema_path = std.mem.concat(story.arena, u8, &.{ files[file].path, "-schema" }) catch
        return null;
    const schema = story_data.find_file(files, schema_path) orelse return null;
    const bytes: u32 = @intCast(@max(files[file].bytes.len, files[schema].bytes.len));
    var counter: memory_carver.Carver = .counting_only;
    _ = story_data.Buffers.carve(&counter, bytes);
    const alignment = comptime std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
    const memory = story.arena.alignedAlloc(u8, alignment, @intCast(counter.used)) catch
        return null;
    var carver: memory_carver.Carver = .init(memory);
    const buffers: story_data.Buffers = .carve(&carver, bytes);
    var diagnostic: kreate_data.Diagnostic = .{};
    var failed: u32 = undefined;
    const read = story_data.read_file(files, .{
        .name = compiler.unit.empty_string,
        .folder = 0,
        .document = file,
        .schema = schema,
    }, buffers, &diagnostic, &failed) catch return null;
    return .{ .read = read, .schema_file = schema, .data_file = null };
}

/// The step at `offset` of a path for the host, a string's or a key's.
fn find_in_path(
    story: *const Story,
    document: *const Document,
    name: StoryName,
    offset: u32,
) ?Name {
    assert(name.kind == .area or name.kind == .character);
    const node = document.node(name.node);
    const text = document.text(name.node);
    // One written with escapes, or over lines, is only read as a whole.
    const is_plain = text.len >= 2 and text[0] == '"' and
        std.mem.indexOfScalar(u8, text, '\\') == null;
    if (!is_plain) {
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        const path = name.path_text(document, &buffer);
        const target = story_resolve.find_path(&story.linking.tree, path) orelse return null;
        const span: Span = .{ .start = node.start, .end = node.end };
        return .{ .span = span, .meaning = names.meaning_of(target) };
    }
    const path = text[1 .. text.len - 1];
    const at: u32 = @min(offset - @min(offset, node.start + 1), @as(u32, @intCast(path.len)));
    const dot = std.mem.lastIndexOfScalar(u8, path[0..at], '.');
    const start: usize = if (dot) |before| before + 1 else 0;
    const end = std.mem.indexOfScalarPos(u8, path, at, '.') orelse path.len;
    const target = story_resolve.find_path(&story.linking.tree, path[0..end]) orelse return null;
    const inside = node.start + 1;
    // The quotes count to the names beside them.
    const span_start = if (start == 0) node.start else inside + start;
    const span_end = if (end == path.len) node.end else inside + end;
    return .{
        .span = .{ .start = @intCast(span_start), .end = @intCast(span_end) },
        .meaning = names.meaning_of(target),
    };
}

/// The declaration of the story's item or enum `spelled`.
pub fn item_named(story: *const Story, spelled: []const u8) ?u32 {
    const tree = &story.linking.tree;
    const target = tree.find(.items, tree.find_string(spelled) orelse return null) orelse
        return null;
    assert(target.kind == .declaration);
    return target.index;
}

const Part = union(enum) {
    /// A field's name or a case, by the member of the schema it is.
    member: u32,
    /// A map's key, and the type of what it is for.
    entry: struct { node: u32, type: u32 },
};

/// The part of a document that has a name, at `offset`.
fn part_at(read: *const Read, offset: u32) ?struct { Span, Part } {
    const document = &read.document;
    const schema = &read.schema;
    var node = Document.root;
    var type_index = schema.root_type;
    // Each turn goes to a child, which comes after its parent.
    for (0..document.nodes.len) |_| {
        const found = document.node(node);
        // Between a field's name and its value.
        if (offset < found.start) return null;
        const expected = schema.types[type_index];
        switch (found.tag) {
            .@"struct" => {
                const field = child_at(document, node, offset) orelse return null;
                const member = schema.find_member(expected.child, document.name(field)) orelse
                    return null;
                const name = document.node(field);
                const span: Span = .{ .start = name.start, .end = name.end };
                if (offset <= name.end) return .{ span, .{ .member = member } };
                node = document.value(field);
                type_index = schema.members[member].type;
            },
            .map => {
                const entry = child_at(document, node, offset) orelse return null;
                const key = document.node(entry);
                if (offset <= key.end) return .{
                    .{ .start = key.start, .end = key.end },
                    .{ .entry = .{ .node = entry, .type = expected.child } },
                };
                node = document.value(entry);
                type_index = expected.child;
            },
            .array => {
                node = child_at(document, node, offset) orelse return null;
                type_index = expected.child;
            },
            .@"union", .@"enum" => {
                // An item of an enum that a marker names was found by its name.
                if (expected.tag != .named) return null;
                const name = document.name(node);
                const member = schema.find_member(expected.child, name) orelse return null;
                const end: u32 = @intCast(found.start + 1 + name.len);
                const span: Span = .{ .start = found.start, .end = end };
                if (offset <= end) return .{ span, .{ .member = member } };
                if (found.tag == .@"enum" or schema.members[member].type == no_type) return null;
                node = document.value(node);
                type_index = schema.members[member].type;
            },
            .string, .string_escaped, .string_lines, .integer, .float => return null,
            .true, .false, .null => return null,
            .field, .entry => unreachable,
        }
    }
    unreachable;
}

/// The child of the container `node` that holds `offset`, with its value.
fn child_at(document: *const Document, node: u32, offset: u32) ?u32 {
    var child = document.node(node).first_child;
    for (0..document.node(node).child_count + 1) |_| {
        if (child == no_node) return null;
        const found = document.node(child);
        const has_value = found.tag == .field or found.tag == .entry;
        const end = if (has_value) document.node(document.value(child)).end else found.end;
        if (found.start <= offset and offset <= end) return child;
        child = found.next_sibling;
    }
    unreachable;
}

/// Without its `schema`, only what the story declares there and what a marker names.
pub fn find_in_schema(story: *const Story, file: u32, maybe: ?Schema, offset: u32) ?Name {
    const source = story.files()[file].bytes;
    const place = core.source_place.place_of(source, offset);
    const tree = &story.linking.tree;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.file != file or declaration.place.line != place.line) continue;
        const start = ranges.offset_of(source, .{
            .line = declaration.place.line,
            .column = declaration.place.column,
        });
        const span = ranges.span_at(source, start);
        if (offset < span.start or offset > span.end) continue;
        return .{ .span = span, .meaning = .{ .declaration = @intCast(index) } };
    }
    if (find_in_marker(story, file, offset)) |name| return name;
    const schema = maybe orelse return null;
    const span, const declared = declared_at(&schema, offset) orelse return null;
    const index = switch (declared) {
        .member, .declaration => |index| index,
    };
    const found: Member = .{ .file = file, .schema = schema, .index = index };
    return .{ .span = span, .meaning = switch (declared) {
        .member => .{ .member = found },
        .declaration => .{ .data_type = found },
    } };
}

/// What a name in a schema means: a field or a case, or a struct or a union.
pub const Declared = union(enum) { member: u32, declaration: u32 };

/// The name at `offset` of a schema: a member's, or a struct's or a union's, where it is
/// declared or as a type.
pub fn declared_at(schema: *const Schema, offset: u32) ?struct { Span, Declared } {
    for (schema.members, 0..) |member, index| {
        if (offset < member.name_start or offset > member.name_end) continue;
        const span: Span = .{ .start = member.name_start, .end = member.name_end };
        return .{ span, .{ .member = @intCast(index) } };
    }
    const span: Span, const index = for (schema.declarations, 0..) |declaration, index| {
        const span: Span = .{ .start = declaration.name_start, .end = declaration.name_end };
        if (span.start <= offset and offset <= span.end) break .{ span, @as(u32, @intCast(index)) };
    } else for (schema.types) |found| {
        if (found.tag != .named or offset < found.start or offset > found.end) continue;
        break .{ .{ .start = found.start, .end = found.end }, found.child };
    } else return null;
    return .{ span, .{ .declaration = index } };
}

/// The schema `file`, read again: not every one of a story that linked is kept. Null if there
/// is no memory for it.
pub fn schema_of(story: *const Story, file: u32) ?Schema {
    const files = story.files();
    const found = files[file];
    assert(found.kind == .schema);
    const has_document = !story_data.is_enum_schema(files, found);
    return parse_schema(story.arena, found.bytes, found.path, has_document);
}

/// The schema `text`, or null if it has an error, or there is no memory for it.
pub fn parse_schema(
    arena: std.mem.Allocator,
    text: []const u8,
    path: []const u8,
    has_document: bool,
) ?Schema {
    const bytes: u32 = @intCast(text.len);
    var counter: memory_carver.Carver = .counting_only;
    _ = story_data.carve_schema(&counter, bytes);
    const alignment = comptime std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
    const memory = arena.alignedAlloc(u8, alignment, @intCast(counter.used)) catch
        return null;
    var carver: memory_carver.Carver = .init(memory);
    const buffers = story_data.carve_schema(&carver, bytes);
    var diagnostic: kreate_data.Diagnostic = .{};
    return kreate_data.schema.parse(text, buffers, path, has_document, &diagnostic) catch null;
}

/// The NAME at `offset` of a marker, and what it names: the enum, or the struct of a text
/// template's slots.
fn find_in_marker(story: *const Story, file: u32, offset: u32) ?Name {
    const source = story.files()[file].bytes;
    const before = std.mem.lastIndexOfScalar(u8, source[0..offset], '\n');
    const line_start = if (before) |at| at + 1 else 0;
    const line_end = std.mem.indexOfScalarPos(u8, source, offset, '\n') orelse source.len;
    const line = std.mem.trimStart(u8, source[line_start..line_end], " \t");
    if (!std.mem.startsWith(u8, line, "///")) return null;
    const start: u32 = @intCast(line_end - line.len);
    const read = kreate_data.schema_markers.read_line(line, start) catch return null;
    const marker = read orelse return null;
    if (marker.name.len == 0) return null;
    const name_start: u32 = @intCast(start + (marker.name.ptr - line.ptr));
    const span: Span = .{ .start = name_start, .end = @intCast(name_start + marker.name.len) };
    if (offset < span.start or offset > span.end) return null;
    const meaning: Meaning = switch (marker.kind) {
        .@"enum", .item => .{ .declaration = item_named(story, marker.name) orelse return null },
        .template => .{ .data_type = slots_of(story, file, start) orelse return null },
        .none, .text, .plural, .area, .character, .range => unreachable,
    };
    return .{ .span = span, .meaning = meaning };
}

/// The struct named by the template marker at `start` of the schema `file`.
fn slots_of(story: *const Story, file: u32, start: u32) ?Member {
    const linking = story.linking;
    for (linking.tree.data_files, linking.documents.reads) |data_file, maybe_read| {
        if (data_file.schema != file) continue;
        const schema: Schema = (maybe_read orelse return null).schema;
        for (schema.members) |member| {
            if (member.marker.kind != .template or member.marker.start != start) continue;
            return .{ .file = file, .schema = schema, .index = member.marker.slots };
        }
    }
    return null;
}
