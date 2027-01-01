//! What a hover says of data (hovers.zig, spec §11.5.7): of a field, its type, its docs and
//! what its marker means; of a value or an item, what the data file has there.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const limits = @import("limits.zig");
const names_in_data = @import("names_in_data.zig");
const Hovering = @import("hovers.zig").Hovering;
const Page = @import("page.zig").Page;

const Doc = kreate_data.schema.Doc;
const Document = kreate_data.document.Document;
const Marker = kreate_data.schema.Marker;
const Schema = kreate_data.schema.Schema;
const Writer = std.Io.Writer;

const no_node = kreate_data.document.none;
const no_type = kreate_data.schema.none;
const none = compiler.story_tree.none;

/// An enum that data declares, or an item of one: a key's entry, or a case.
pub fn write_declaration(hovering: *const Hovering, index: u32) Writer.Error!void {
    const story = hovering.story;
    const page = hovering.page;
    const tree = &story.linking.tree;
    const documents = &story.linking.documents;
    const declaration = tree.declarations[index];
    const is_item = declaration.kind == .item;
    assert(is_item or declaration.kind == .@"enum");
    assert(declaration.origin != .script);
    const enum_index = if (is_item) declaration.scope else index;
    const enum_name = tree.strings.get(tree.declarations[enum_index].name);
    const name = tree.strings.get(declaration.name);
    try page.start_code(.kreate);
    if (is_item) {
        try page.writer().print("item .{s}.{s}", .{ enum_name, name });
    } else {
        try page.writer().print("enum {s}", .{enum_name});
    }
    try page.end_code();
    if (documents.keyed_map(enum_index)) |map| {
        const read = &documents.reads[map.data_file].?;
        if (!is_item) {
            try write_docs(page, &read.schema, read.schema.root_doc);
            const data_file = tree.data_files[map.data_file];
            return write_source(page, tree.strings.get(data_file.name), "The keys of ");
        }
        const node = documents.entry(tree, map, name) orelse return;
        return write_node(page, &read.document, node);
    }
    const schema = names_in_data.schema_of(story, declaration.file) orelse return;
    const declared = for (schema.declarations, 0..) |_, at| {
        const found: u32 = @intCast(at);
        if (std.mem.eql(u8, schema.declaration_name(found), enum_name)) break found;
    } else return;
    if (is_item) {
        const member = schema.find_member(declared, name) orelse return;
        // The item's name says it all of a case that holds nothing.
        if (schema.members[member].type == no_type) return write_member_docs(page, &schema, member);
        return write_member(page, &schema, member);
    }
    try write_docs(page, &schema, schema.declarations[declared].doc);
    try write_source(page, story.files()[declaration.file].path, "The cases of a union in ");
}

fn write_source(page: *Page, name: []const u8, comptime words: []const u8) Writer.Error!void {
    assert(name.len > 0);
    try page.start_words();
    try page.writer().writeAll(words);
    try page.write_name("{s}", .{name});
    try page.writer().writeByte('.');
}

/// Where a script's path into data stands: its field, and what the data file has there.
pub fn write_value(
    hovering: *const Hovering,
    value: compiler.story_paths.Cursor,
) Writer.Error!void {
    const read = &hovering.story.linking.documents.reads[value.data_file].?;
    const page = hovering.page;
    if (value.member != none) {
        try write_member(page, &read.schema, value.member);
    } else {
        const written = read.schema.type_text(value.type);
        try page.start_code(.ziggy);
        try page.writer().print("{s}: {s}", .{ value.name, written });
        try page.end_code();
    }
    const is_written = value.node != no_node and !kreate_data.document.is_absent(value.node);
    if (is_written) try write_node(page, &read.document, value.node);
}

fn write_node(page: *Page, document: *const Document, index: u32) Writer.Error!void {
    const node = document.node(index);
    // A default stands in the schema.
    const is_default = kreate_data.document.is_default(index);
    const source = if (is_default) document.defaults_source else document.source;
    try page.start_code(.ziggy);
    try page.write_lines(source, node.start, node.end, limits.hover_lines_max);
    try page.end_code();
}

/// A field or a case, or a slot: as the schema declares it, with its docs.
pub fn write_member(page: *Page, schema: *const Schema, index: u32) Writer.Error!void {
    try page.start_code(.ziggy);
    try write_declared(page, schema, index);
    try page.end_code();
    try write_member_docs(page, schema, index);
}

/// The docs of a member, or else those of the struct or union it holds; and its marker.
pub fn write_member_docs(page: *Page, schema: *const Schema, index: u32) Writer.Error!void {
    const member = schema.members[index];
    if (member.doc.start < member.doc.end) {
        try write_docs(page, schema, member.doc);
    } else if (member.type != no_type) {
        const expected = schema.types[member.type];
        if (expected.tag == .named) {
            try write_docs(page, schema, schema.declarations[expected.child].doc);
        }
    }
    try write_marker(page, schema, member.marker);
}

/// `power: int`, or a case's name alone.
fn write_declared(page: *Page, schema: *const Schema, index: u32) Writer.Error!void {
    try page.writer().writeAll(schema.member_name(index));
    const type_index = schema.members[index].type;
    if (type_index == no_type) return;
    try page.writer().print(": {s}", .{schema.type_text(type_index)});
    if (schema.default_text(index)) |default| try page.writer().print(" = {s}", .{default});
}

/// A struct with its fields, or a union with its cases.
pub fn write_data_type(page: *Page, schema: *const Schema, index: u32) Writer.Error!void {
    const declaration = schema.declarations[index];
    try page.start_code(.ziggy);
    const name = schema.declaration_name(index);
    try page.writer().print("{t} {s} {{\n", .{ declaration.kind, name });
    for (schema.members_of(index), declaration.first_member..) |_, member| {
        try page.writer().writeAll("    ");
        try write_declared(page, schema, @intCast(member));
        try page.writer().writeAll(",\n");
    }
    try page.writer().writeByte('}');
    try page.end_code();
    try write_docs(page, schema, declaration.doc);
}

/// The lines of a doc comment, without their `///`.
pub fn write_docs(page: *Page, schema: *const Schema, doc: Doc) Writer.Error!void {
    assert(doc.start <= doc.end);
    if (doc.start == doc.end) return;
    try page.start_words();
    var lines = std.mem.splitScalar(u8, schema.source[doc.start..doc.end], '\n');
    var is_first = true;
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!std.mem.startsWith(u8, line, "///")) continue;
        const text = line["///".len..];
        if (!is_first) try page.writer().writeByte('\n');
        is_first = false;
        try page.writer().writeAll(if (std.mem.startsWith(u8, text, " ")) text[1..] else text);
    }
}

/// What a marker means, in words.
pub fn write_marker(page: *Page, schema: *const Schema, marker: Marker) Writer.Error!void {
    if (marker.kind == .none) return;
    try page.start_words();
    const writer = page.writer();
    switch (marker.kind) {
        .none => unreachable,
        .text => try writer.writeAll("Translated text"),
        .plural => try writer.writeAll("Translated plural forms"),
        .area => try writer.writeAll("The path of an area"),
        .character => try writer.writeAll("The path of a character"),
        .@"enum" => {
            try writer.writeAll("Each key is an item of ");
            try page.write_name("{s}", .{marker.name});
        },
        .item => {
            try writer.writeAll("An item of ");
            try page.write_name("{s}", .{marker.name});
        },
        .template => {
            assert(marker.slots < schema.declarations.len);
            try writer.writeAll("Text template with the slots of ");
            try page.write_name("{s}", .{marker.name});
        },
        .range => try writer.print("From {d} to {d}", .{ marker.range.first, marker.range.last }),
    }
    if (marker.limit > 0) try writer.print(", at most {d} code points", .{marker.limit});
    try writer.writeByte('.');
}
