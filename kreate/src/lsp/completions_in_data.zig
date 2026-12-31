//! What may stand at a place of a document that kreate's markers say something of (spec
//! §3.6.10): a path for the host, a step at a time, an item of an enum, or what a text template
//! holds (completions_in_template.zig). The rest its schema says (completions_by_schema.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const candidates_module = @import("candidates.zig");
const completions = @import("completions.zig");
const completions_in_template = @import("completions_in_template.zig");
const cursor_module = @import("cursor_in_data.zig");
const names_in_data = @import("names_in_data.zig");
const ranges = @import("ranges.zig");

const Allocator = std.mem.Allocator;
const Candidates = candidates_module.Candidates;
const Cursor = cursor_module.Cursor;
const Offer = completions.Offer;
const Place = completions.Place;
const Span = ranges.Span;

const none = @import("kreate_data").schema.none;

/// What may stand at `place` of a document, by its schema as the story last linked with it.
pub fn find(place: *const Place) Allocator.Error!?Offer {
    const story = place.story orelse return null;
    const path = try std.mem.concat(place.arena, u8, &.{ place.path, "-schema" });
    const file = compiler.story_data.find_file(story.files(), path) orelse return null;
    const schema = names_in_data.schema_of(story, file) orelse return null;
    const cursor = cursor_module.find(&schema, place.text, place.offset) orelse return null;
    if (cursor.slot.type == none) return null;
    const expected = schema.types[cursor.slot.type].tag;
    switch (cursor.slot.marker.kind) {
        .area, .character => {
            const is_path = if (cursor.is_key) expected == .map else expected == .bytes;
            return if (is_path and cursor.written == .string)
                find_path(place, &cursor)
            else
                null;
        },
        .item => return if (expected == .any) find_item(place, &cursor) else null,
        .template => {
            // A template is read by the link, which finds its slots.
            const is_text = expected == .bytes and cursor.slot.marker.slots != none;
            if (!is_text) return null;
            return completions_in_template.find_in_text(place, &cursor, file);
        },
        .none, .text, .plural, .@"enum", .range => return null,
    }
}

/// The next step of a path for the host (§3.6.8).
fn find_path(place: *const Place, cursor: *const Cursor) Allocator.Error!?Offer {
    const string = cursor.written.string;
    const text = place.text;
    assert(string.start <= place.offset and place.offset <= string.end);
    const before = text[string.start..place.offset];
    // A path is names and dots, so it has no escapes.
    if (std.mem.findScalar(u8, before, '\\') != null) return null;
    const dot = std.mem.findScalarLast(u8, before, '.');
    const outer = before[0 .. dot orelse 0];
    var word: Span = .{ .start = place.offset, .end = place.offset };
    word.start = @intCast(string.start + if (dot) |at| at + 1 else 0);
    while (word.end < string.end and ranges.is_word_byte(text[word.end])) word.end += 1;
    var candidates: Candidates = .{
        .story = place.story.?,
        .names = .any,
        .host_kind = if (cursor.slot.marker.kind == .area) .area else .character,
    };
    // Nothing stands before a path's first dot.
    if (dot == null or outer.len > 0) try candidates.add_from_root(outer);
    return .{
        .word = word,
        .typed = text[word.start..place.offset],
        .candidates = candidates.list.items,
    };
}

/// The items of the enum that the marker names.
fn find_item(place: *const Place, cursor: *const Cursor) Allocator.Error!?Offer {
    const story = place.story.?;
    const word: Span = switch (cursor.written) {
        .nothing => .{ .start = place.offset, .end = place.offset },
        .name => |name| name,
        .string, .line, .word => return null,
    };
    if (place.offset < word.start) return null;
    const enum_index = names_in_data.item_named(story, cursor.slot.marker.name) orelse
        return null;
    var candidates: Candidates = .{ .story = story, .names = .any };
    const is_new = cursor.written == .nothing;
    try candidates.add_items(if (is_new) "." else "", enum_index);
    return .{
        .word = word,
        .typed = place.text[word.start..place.offset],
        .candidates = candidates.list.items,
    };
}
