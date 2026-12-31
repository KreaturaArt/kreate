//! What there is to say of a place in an open file (spec §11.5.7). A story that linked says
//! the most of it. Of a Ziggy file in no story, or of a place where its story has nothing,
//! as in a document that doesn't parse, the schema says the rest, as it is right now
//! (§11.5.6).

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const lsp = @import("lsp");
const completions = @import("completions.zig");
const completions_by_schema = @import("completions_by_schema.zig");
const definitions = @import("definitions.zig");
const fields_in_data = @import("fields_in_data.zig");
const hover_in_data = @import("hover_in_data.zig");
const hovers = @import("hovers.zig");
const names_in_data = @import("names_in_data.zig");
const Page = @import("page.zig").Page;
const ranges = @import("ranges.zig");
const schema_files = @import("schema_files.zig");
const Server = @import("server.zig").Server;

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Declared = names_in_data.Declared;
const Schema = kreate_data.schema.Schema;
const Span = ranges.Span;

/// A place in the open file in `slot`.
pub const Place = struct {
    slot: u32,
    /// The file's open story.
    story: ?u32,
    position: types.Position,
};

pub fn complete(server: *Server, place: *const Place) Allocator.Error!?types.completion.List {
    if (place.story) |index| {
        const found = try completions.find(server, index, place.slot, place.position);
        if (found) |list| return list;
    }
    if (server.documents.documents[place.slot].language != .document) return null;
    const source = try Source.of(server, place) orelse return null;
    const offer = try completions_by_schema.find(&.{
        .arena = server.request.allocator(),
        .schema = &source.schema,
        .text = source.text,
        .offset = source.offset,
        .takes_markdown = server.takes_markdown_items,
    }) orelse return null;
    return completions.list_of(server, source.text, &offer, null);
}

pub fn hover(server: *Server, place: *const Place) Allocator.Error!?types.Hover {
    if (place.story) |index| {
        const found = try hovers.find(server, index, place.slot, place.position);
        if (found) |answer| return answer;
    }
    const source = try Source.of(server, place) orelse return null;
    const span, const declared = source.name() orelse return null;
    var page: Page = .init(server.request.allocator(), server.takes_markdown);
    const schema = &source.schema;
    (switch (declared) {
        .member => |index| hover_in_data.write_member(&page, schema, index),
        .declaration => |index| hover_in_data.write_data_type(&page, schema, index),
    }) catch return error.OutOfMemory;
    const content = page.finish() catch return error.OutOfMemory;
    return .{
        .contents = .{ .markup_content = content },
        .range = ranges.range_of(source.text, span, server.encoding),
    };
}

pub fn define(server: *Server, place: *const Place) Allocator.Error!?types.Location {
    if (place.story) |index| {
        const found = try definitions.find(server, index, place.slot, place.position);
        if (found) |location| return location;
    }
    const source = try Source.of(server, place) orelse return null;
    _, const declared = source.name() orelse return null;
    const schema = &source.schema;
    const span: Span = switch (declared) {
        .member => |index| .{
            .start = schema.members[index].name_start,
            .end = schema.members[index].name_end,
        },
        .declaration => |index| .{
            .start = schema.declarations[index].name_start,
            .end = schema.declarations[index].name_end,
        },
    };
    return .{
        .uri = try source.file.uri(server, server.request.allocator()),
        .range = ranges.range_of(schema.source, span, server.encoding),
    };
}

/// An open Ziggy file with its schema, which for a schema is itself.
const Source = struct {
    is_schema: bool,
    text: []const u8,
    offset: u32,
    file: schema_files.Schema,
    schema: Schema,

    /// Null for a script, and without a schema that kreate can read.
    fn of(server: *Server, place: *const Place) Allocator.Error!?Source {
        const arena = server.request.allocator();
        const documents = &server.documents;
        const text = documents.text_of(place.slot) orelse return null;
        const language = documents.documents[place.slot].language;
        const file: schema_files.Schema = switch (language) {
            .script => return null,
            .schema => .{
                .path = documents.path_of(place.slot) orelse return null,
                .text = text,
                .slot = place.slot,
            },
            .document => try schema_files.find(server, place.slot, arena) orelse return null,
        };
        // An answer is JSON, which has no other bytes.
        if (!std.unicode.utf8ValidateSlice(file.text)) return null;
        const parse = names_in_data.parse_schema;
        return .{
            .is_schema = language == .schema,
            .text = text,
            .offset = ranges.offset_at(text, place.position, server.encoding),
            .file = file,
            .schema = parse(arena, file.text, file.path, true) orelse return null,
        };
    }

    /// The name at the place, and what it means.
    fn name(source: *const Source) ?struct { Span, Declared } {
        assert(source.offset <= source.text.len);
        if (source.is_schema) return names_in_data.declared_at(&source.schema, source.offset);
        const member_at = fields_in_data.member_at;
        const span, const member = member_at(&source.schema, source.text, source.offset) orelse
            return null;
        return .{ span, .{ .member = member } };
    }
};
