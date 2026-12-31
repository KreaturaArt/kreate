//! The name at a place of a text template (names.zig, spec §3.6.11): a slot, a field of its
//! item's entry, a style, or what a `@field` reads.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const names = @import("names.zig");
const names_in_data = @import("names_in_data.zig");
const ranges = @import("ranges.zig");

const text_template = compiler.text_template;
const Meaning = names.Meaning;
const Name = names.Name;
const Read = compiler.story_data.Read;
const Slots = text_template.Slots;
const Span = ranges.Span;
const Story = names.Story;
const Target = compiler.story_tree.Target;
const Token = compiler.tokenizer.Token;
const Tokenizer = compiler.tokenizer.Tokenizer;

const no_type = kreate_data.schema.none;

/// The name at byte `offset` of the document `read` of the tree's data file `data_file`, whose
/// node `node`, there, is a template of the schema's `member`.
pub fn find_name(
    story: *const Story,
    data_file: u32,
    read: *const Read,
    node: u32,
    member: u32,
    offset: u32,
) ?Name {
    const marker = read.schema.members[member].marker;
    assert(marker.kind == .template);
    const slots: Slots = .{
        .tree = &story.linking.tree,
        .documents = &story.linking.documents,
        .data_file = data_file,
        .declaration = marker.slots,
    };
    var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
    const text = text_template.text_at(&read.document, node, &buffer) orelse return null;
    const found = read.document.node(node);
    const written = read.document.text(node);
    var lines: text_template.Lines = .{ .text = text };
    // Each turn takes a line.
    for (0..text.len + 1) |_| {
        const span = lines.next() orelse return null;
        const start = kreate_data.values.offset_in(found.tag, written, span.start);
        const end = kreate_data.values.offset_in(found.tag, written, span.end);
        if (offset < found.start + start or offset > found.start + end) continue;
        const place: Place = .{ .tag = found.tag, .start = found.start, .written = written };
        return find_in_line(story, &slots, text, span, &place, offset);
    }
    return null;
}

/// Where a template's bytes stand in its file.
const Place = struct {
    tag: kreate_data.document.NodeTag,
    start: u32,
    written: []const u8,

    fn span_of(place: *const Place, line: *const text_template.Line, token: Token) Span {
        const start = line.offset_of(token.start);
        const end = line.offset_of(token.end);
        assert(start < end);
        return .{
            .start = place.start + kreate_data.values.offset_in(place.tag, place.written, start),
            .end = place.start + kreate_data.values.offset_in(place.tag, place.written, end),
        };
    }
};

fn find_in_line(
    story: *const Story,
    slots: *const Slots,
    text: []const u8,
    span: text_template.Lines.Span,
    place: *const Place,
    offset: u32,
) ?Name {
    var line: text_template.Line = undefined;
    var fault: text_template.Fault = .{};
    // A template of a story that linked reads.
    line.scan(text, span, &fault) catch return null;
    for (line.pieces) |piece| {
        if (piece.tag != .expression_head and piece.tag != .form_head) continue;
        var tokenizer: Tokenizer = .init_at(line.source[0..piece.end], piece.start);
        var code: Code = .{ .story = story, .slots = slots, .line = &line };
        // A token is a byte long at least.
        for (piece.start..piece.end + 1) |_| {
            const token = tokenizer.next();
            if (token.tag == .end_of_file) break;
            const maybe_meaning = code.next(token);
            const token_span = place.span_of(&line, token);
            if (offset < token_span.start or offset > token_span.end) continue;
            const meaning = maybe_meaning orelse continue;
            return .{ .span = token_span, .meaning = meaning };
        }
    }
    return null;
}

/// The code of an inline form, read a token at a time.
const Code = struct {
    story: *const Story,
    slots: *const Slots,
    line: *const text_template.Line,
    before: ?Token = null,
    /// How many of a `@field`'s arguments are read, null in another form.
    arguments: ?u32 = null,
    /// What its first argument names so far, a data file.
    table: ?Target = null,

    /// What `token` means, the next of the line.
    fn next(code: *Code, token: Token) ?Meaning {
        defer code.before = token;
        const word = code.line.source[token.start..token.end];
        if (token.tag == .builtin and std.mem.eql(u8, word, "@field")) code.arguments = 0;
        const arguments = code.arguments orelse return code.meaning_of(token, word);
        switch (token.tag) {
            .comma => code.arguments = arguments + 1,
            .identifier, .dot_name => {
                if (arguments > 0) return code.meaning_of(token, word);
                const name = if (token.tag == .dot_name) word[1..] else word;
                code.table = code.slots.step_path(code.table, name) orelse return null;
                return names.meaning_of(code.table.?);
            },
            .string => return code.field_named(word[1 .. word.len - 1]),
            else => {},
        }
        return null;
    }

    /// The field `name` of the table's entries.
    fn field_named(code: *const Code, name: []const u8) ?Meaning {
        const table = code.table orelse return null;
        // The link found that the template keeps the rules.
        assert(table.kind == .data_file);
        const schema = code.slots.documents.reads[table.index].?.schema;
        const row = code.slots.row_of(table.index) orelse return null;
        const member = schema.find_member(row, name) orelse return null;
        const file = code.slots.tree.data_files[table.index].schema;
        return .{ .member = .{ .file = file, .schema = schema, .index = member } };
    }

    /// What a slot, a step or an item means.
    fn meaning_of(code: *const Code, token: Token, word: []const u8) ?Meaning {
        const story = code.story;
        const slots = code.slots;
        const data_files = story.linking.tree.data_files;
        if (token.tag == .identifier) {
            const slot = slots.find(word) orelse return null;
            const schema = slots.schema().*;
            const file = data_files[slots.data_file].schema;
            return .{ .member = .{ .file = file, .schema = schema, .index = slot } };
        }
        if (token.tag != .dot_name) return null;
        const holder = code.before orelse return null;
        if (holder.tag != .identifier) {
            // `@style(.loud)`.
            const item = names_in_data.item_named(story, word[1..]) orelse return null;
            return .{ .declaration = item };
        }
        const slot = slots.find(code.line.source[holder.start..holder.end]) orelse return null;
        if (slots.member(slot).marker.kind != .item) return null;
        const map = slots.map_of(slot) orelse return null;
        const schema = slots.documents.reads[map.data_file].?.schema;
        const entry = schema.types[map.entry_type];
        if (entry.tag != .named or entry.child == no_type) return null;
        const member = schema.find_member(entry.child, word[1..]) orelse return null;
        const file = data_files[map.data_file].schema;
        return .{ .member = .{ .file = file, .schema = schema, .index = member } };
    }
};
