//! What the marked texts of the story's data show in another language (spec §3.6.9, §10.5): the
//! language pack's translations of the shipped documents, and a mod's of the texts that its
//! own documents changed (data_pack.zig).
//!
//! A text of a replaced document that is the shipped one, at the same place with the same
//! words, keeps the language pack's. So a balance patch, which changes numbers, changes nothing
//! of what is translated.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const data_pack = @import("data_pack.zig");
const pack_image = @import("pack_image.zig");
const story_data = @import("story_data.zig");
const story_linked = @import("story_linked.zig");
const story_node_paths = @import("story_node_paths.zig");
const text_template = @import("text_template.zig");

const limits = core.limits;
const DataPack = data_pack.DataPack;
const Document = kreate_data.document.Document;
const Language = core.Language;
const Linked = story_linked.Linked;
const Pack = pack_image.Pack;
const Read = story_data.Read;
const none = kreate_data.document.none;

/// The data packs that a host gave for a replaced data file, of whatever languages.
pub const DataPacks = []const *const DataPack;

/// A text's translation. It lasts as long as the packs do.
pub const Translation = struct {
    language: Language,
    from: union(enum) {
        story: struct { pack: *const Pack, text: *const pack_image.DataText },
        data: struct { pack: *const DataPack, text: *const data_pack.Text },
    },

    /// Form `place`, in CLDR's order, of a plural; 0 for another text.
    pub fn form(translation: *const Translation, place: u32) []const u8 {
        return switch (translation.from) {
            .story => |found| found.pack.form_of(found.text, place),
            .data => |found| found.pack.form_of(found.text, place),
        };
    }
};

/// Where a marked text stands: in data file `data_file` of `linked`, at `node` of the document
/// `read` that is read for it, and the data packs that were given with that.
pub const Place = struct {
    linked: *const Linked,
    data_file: u32,
    read: *const Read,
    node: u32,
    data_packs: DataPacks,
};

/// What the text at `place` shows in the language of `pack`, or null for its own words.
pub fn translation_of(pack: *const Pack, place: *const Place) ?Translation {
    assert(pack.parts.languages.len > 0);
    const shipped = &place.linked.documents.reads[place.data_file].?;
    const read = place.read;
    if (read.document.nodes.ptr == shipped.document.nodes.ptr) {
        return story_translation(pack, place.data_file, place.node);
    }
    const path = path_of(place.linked, place.data_file);
    // The language's own, then the one that it falls back on.
    for (pack.parts.languages) |*code| {
        for (place.data_packs) |own| {
            if (!std.mem.eql(u8, own.code(), code.text())) continue;
            const text = own.find(path, place.node) orelse continue;
            return .{
                .language = own.language(),
                .from = .{ .data = .{ .pack = own, .text = text } },
            };
        }
    }
    const node = find_shipped(read, place.node, shipped) orelse return null;
    return story_translation(pack, place.data_file, node);
}

fn story_translation(pack: *const Pack, data_file: u32, node: u32) ?Translation {
    const text = pack.data_text(data_file, node) orelse return null;
    return .{
        .language = pack.language_at(text.language),
        .from = .{ .story = .{ .pack = pack, .text = text } },
    };
}

/// The path of the document of data file `data_file` in the story.
pub fn path_of(linked: *const Linked, data_file: u32) []const u8 {
    return linked.files[linked.tree.data_files[data_file].document].path;
}

/// The node of `shipped` that has the text, or the plural forms, of the node `node` of `read`,
/// the document in its place, at the same path; or null.
pub fn find_shipped(read: *const Read, node: u32, shipped: *const Read) ?u32 {
    const found = story_node_paths.find_place(&read.document, node, shipped) orelse return null;
    const own = read.document.node(node);
    const other = shipped.document.node(found);
    if (own.tag != .array and other.tag != .array) {
        return if (is_same(&read.document, node, &shipped.document, found)) found else null;
    }
    if (own.tag != other.tag or own.child_count != other.child_count) return null;
    var child = own.first_child;
    var other_child = other.first_child;
    for (0..own.child_count) |_| {
        if (!is_same(&read.document, child, &shipped.document, other_child)) return null;
        child = read.document.node(child).next_sibling;
        other_child = shipped.document.node(other_child).next_sibling;
    }
    assert(child == none and other_child == none);
    return found;
}

fn is_same(left: *const Document, left_node: u32, right: *const Document, right_node: u32) bool {
    var buffers: [2][limits.text_value_bytes_max]u8 = undefined;
    const left_text = text_template.text_at(left, left_node, &buffers[0]) orelse return false;
    const right_text = text_template.text_at(right, right_node, &buffers[1]) orelse return false;
    return std.mem.eql(u8, left_text, right_text);
}
