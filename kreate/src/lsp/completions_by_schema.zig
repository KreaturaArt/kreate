//! What may stand at a place of a document by its schema alone (spec §11.5.6), where no story
//! has more to say of it: the fields that a struct doesn't have yet, and as a value a union's
//! cases, and what else its type takes. Each comes with its docs, as no story is there to ask
//! for them later.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const lsp = @import("lsp");
const candidates_module = @import("candidates.zig");
const completions = @import("completions.zig");
const cursor_in_data = @import("cursor_in_data.zig");
const fields_in_data = @import("fields_in_data.zig");
const hover_in_data = @import("hover_in_data.zig");
const Page = @import("page.zig").Page;
const Span = @import("ranges.zig").Span;

const Allocator = std.mem.Allocator;
const Candidate = candidates_module.Candidate;
const Kind = lsp.types.completion.Item.Kind;
const MarkupContent = lsp.types.MarkupContent;
const Offer = completions.Offer;
const Schema = kreate_data.schema.Schema;

const none = kreate_data.schema.none;

/// A place in an open document, whose schema was read as it is right now.
pub const Place = struct {
    /// Memory for the answer.
    arena: Allocator,
    schema: *const Schema,
    text: []const u8,
    offset: u32,
    takes_markdown: bool,
};

const Finding = struct {
    place: *const Place,
    list: std.ArrayList(Candidate) = .empty,

    /// Adds the members of a struct or a union but those in `skipped`, which may be none.
    fn add_members(
        finding: *Finding,
        declaration: u32,
        prefix: []const u8,
        skipped: []const bool,
    ) Allocator.Error!void {
        const arena = finding.place.arena;
        const schema = finding.place.schema;
        const declared = schema.declarations[declaration];
        for (schema.members_of(declaration), declared.first_member..) |member, position| {
            const index: u32 = @intCast(position);
            if (skipped.len > 0 and skipped[index]) continue;
            const has_type = member.type != none;
            const is_case = declared.kind == .@"union";
            // What a case holds stands in parentheses.
            const suffix = if (is_case and has_type) "()" else "";
            const name = schema.member_name(index);
            try finding.list.append(arena, .{
                .label = try std.mem.concat(arena, u8, &.{ prefix, name, suffix }),
                .kind = if (is_case) .EnumMember else .Field,
                .detail = if (has_type) try detail_of(arena, schema, index) else null,
                .rank = if (is_case or !may_be_missing(schema, index)) .inside else .optional,
                .documentation = try finding.docs_of(index),
            });
        }
    }

    fn docs_of(finding: *const Finding, member: u32) Allocator.Error!?MarkupContent {
        const place = finding.place;
        var page: Page = .init(place.arena, place.takes_markdown);
        const write_member_docs = hover_in_data.write_member_docs;
        write_member_docs(&page, place.schema, member) catch return error.OutOfMemory;
        if (page.text.written().len == 0) return null;
        return page.finish() catch return error.OutOfMemory;
    }

    /// Adds what a value of type `type_index` may be, whatever is in it.
    fn add_values(
        finding: *Finding,
        type_index: u32,
        first_number: ?i32,
    ) Allocator.Error!void {
        const schema = finding.place.schema;
        const arena = finding.place.arena;
        const expected = schema.types[type_index];
        const values: []const []const u8 = switch (expected.tag) {
            .bytes => &.{"\"\""},
            .int => &.{try std.fmt.allocPrint(arena, "{d}", .{first_number orelse 0})},
            .float => &.{"0.0"},
            .bool => &.{ "true", "false" },
            .slice => &.{"[]"},
            .map => &.{"{}"},
            .named => switch (schema.declarations[expected.child].kind) {
                .@"struct" => &.{".{}"},
                .@"union" => &.{},
            },
            // It may be anything.
            .any => &.{},
        };
        const detail = schema.type_text(type_index);
        for (values) |value| {
            const kind: Kind = if (expected.tag == .bool) .Keyword else .Value;
            try finding.add_value(value, kind, detail);
        }
        if (expected.optional) try finding.add_value("null", .Keyword, detail);
    }

    fn add_value(
        finding: *Finding,
        value: []const u8,
        kind: Kind,
        detail: []const u8,
    ) Allocator.Error!void {
        assert(value.len > 0);
        try finding.list.append(finding.place.arena, .{
            .label = value,
            .kind = kind,
            .detail = detail,
            .rank = .item,
        });
    }

    fn offer(finding: *const Finding, word: Span) Offer {
        const place = finding.place;
        assert(word.start <= place.offset and place.offset <= word.end);
        return .{
            .word = word,
            .typed = place.text[word.start..place.offset],
            .candidates = finding.list.items,
        };
    }
};

/// Whether a struct may do without its field `member`: it reads as null, empty or its default.
fn may_be_missing(schema: *const Schema, member: u32) bool {
    const field = schema.members[member];
    if (field.default.is_given()) return true;
    return schema.types[field.type].optional or schema.may_be_left_out(member);
}

/// A field's type, and its default if it has one: `int = 0`.
fn detail_of(arena: Allocator, schema: *const Schema, member: u32) Allocator.Error![]const u8 {
    const type_text = schema.type_text(schema.members[member].type);
    const default = schema.default_text(member) orelse return type_text;
    return std.mem.concat(arena, u8, &.{ type_text, " = ", default });
}

/// What may stand at `place`: a field's name, or a value.
pub fn find(place: *const Place) Allocator.Error!?Offer {
    assert(place.offset <= place.text.len);
    var finding: Finding = .{ .place = place };
    if (fields_in_data.place_at(place.schema, place.text, place.offset)) |field| {
        // Before a name's `.`, there is nothing to add to.
        if (place.offset < field.word.start) return null;
        const is_written = try place.arena.alloc(bool, place.schema.members.len);
        fields_in_data.mark_written(place.schema, place.text, &field, is_written);
        const prefix = if (field.has_dot) "" else ".";
        try finding.add_members(field.declaration, prefix, is_written);
        return finding.offer(field.word);
    }
    const cursor = cursor_in_data.find(place.schema, place.text, place.offset) orelse return null;
    if (cursor.is_key or cursor.slot.type == none) return null;
    const word: Span, const has_dot = switch (cursor.written) {
        .nothing => .{ .{ .start = place.offset, .end = place.offset }, false },
        .name => |name| .{ name, true },
        .word => |word| .{ word, false },
        .string, .line => return null,
    };
    if (place.offset < word.start) return null;
    const expected = place.schema.types[cursor.slot.type];
    if (expected.tag == .named) {
        if (place.schema.declarations[expected.child].kind == .@"union") {
            try finding.add_members(expected.child, if (has_dot) "" else ".", &.{});
        }
    }
    const marker = cursor.slot.marker;
    const first_number = if (marker.kind == .range) marker.range.first else null;
    if (!has_dot) try finding.add_values(cursor.slot.type, first_number);
    return finding.offer(word);
}
