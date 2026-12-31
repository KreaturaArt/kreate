//! The cast at the link (spec §3.7.2, §13.2.8, M3.2.4): with `cast.ziggy`, every character
//! has an entry, and every tone a spoken line gives its speaker is one the entry lists. An
//! entry for no character is story_references.zig's, as any path for the host.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_strings = @import("unit_strings.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_data = @import("story_data.zig");
const story_cast_edits = @import("story_cast_edits.zig");
const story_state_keys = @import("story_state_keys.zig");
const story_suggestions = @import("story_suggestions.zig");

const document_module = kreate_data.document;
const Document = document_module.Document;
const values = kreate_data.values;
const Nearest = core.nearest.Nearest;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const Read = story_data.Read;
const Unit = unit_module.Unit;
const none = story_tree.none;

pub const Checking = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    sink: *Sink,
};

/// Checks the cast `read` against the story: `entries` holds each declaration's entry, the
/// cast's node, or `none`.
pub fn check(checking: *const Checking, read: *const Read, entries: []const u32) void {
    const tree = checking.tree;
    assert(entries.len == tree.declarations.len);
    assert(read.document.node(Document.root).tag == .map);
    check_counts(checking, &read.document);
    for (tree.declarations, entries, 0..) |declaration, entry, index| {
        if (declaration.kind != .character or entry != none) continue;
        report_character(checking, read, @intCast(index));
    }
    const imported = checking.imported;
    for (imported.units, 0..) |unit_image, unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        for (unit.tables.messages) |message| {
            if (message.speaker.is_none() or message.tone == unit_strings.empty) {
                continue;
            }
            const reference = message.speaker.to_int();
            const speaker = checking.resolved.resolution(@intCast(unit_index), reference);
            if (speaker.kind != .declaration) continue;
            if (tree.declarations[speaker.index].kind != .character) continue;
            const entry = entries[speaker.index];
            if (entry == none) continue;
            const tone = unit.strings.get(message.tone);
            if (lists_tone(&read.document, entry, tone)) continue;
            const speaker_path = unit.references[reference];
            const start = unit.position(speaker_path.position).offset;
            const file = imported.listing.files[unit_image.file];
            const span = story_suggestions.tone_span(file.bytes, start, speaker_path.names_count);
            report_tone(checking, &read.document, entry, .{
                .path = file.path,
                .place = story_data.place_of(file.bytes, span.start),
                .span = span,
                .tone = tone,
                .character = speaker.index,
            });
        }
    }
}

/// `'wren' has no entry in cast.ziggy`, at the character.
fn report_character(checking: *const Checking, read: *const Read, character: u32) void {
    const tree = checking.tree;
    const declaration = tree.declarations[character];
    assert(declaration.kind == .character);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", tree.strings.get(declaration.name)) catch unreachable;
    writer.writeAll(" has no entry in cast.ziggy") catch unreachable;
    const path: story_state_keys.Path = .of(tree, character);
    var path_buffer: [story_state_keys.Path.bytes_max]u8 = undefined;
    var path_writer: std.Io.Writer = .fixed(&path_buffer);
    path.write(tree, &path_writer) catch unreachable;
    var edit_buffer: story_cast_edits.Buffer = undefined;
    checking.sink.put(.{
        .path = checking.imported.listing.files[declaration.file].path,
        .code = .tool,
        .place = declaration.place,
        .message = writer.buffered(),
        .addition = story_cast_edits.entry(read, path_writer.buffered(), &edit_buffer),
    });
}

/// At most `cast_members_max` members, each with at most `tones_per_cast_member_max` tones
/// (§13.1).
fn check_counts(checking: *const Checking, document: *const Document) void {
    const root = document.node(Document.root);
    assert(root.tag == .map);
    if (root.child_count > limits.cast_members_max) {
        const message = "the cast holds at most 256 members";
        checking.sink.add("cast.ziggy", .limit, null, message);
    }
    var entry = root.first_child;
    var steps: u32 = 0;
    while (entry != document_module.none) : (entry = document.node(entry).next_sibling) {
        assert(steps < document.nodes.len);
        steps += 1;
        const tones = tones_of(document, entry) orelse continue;
        const node = document.node(tones);
        if (node.child_count <= limits.tones_per_cast_member_max) continue;
        const place = story_data.place_of(document.source, node.start);
        const message = "a cast member lists at most 16 tones";
        checking.sink.add("cast.ziggy", .limit, place, message);
    }
}

/// The `tones` array of the cast's `entry`, if it has one.
fn tones_of(document: *const Document, entry: u32) ?u32 {
    assert(document.node(entry).tag == .entry);
    const member = document.value(entry);
    // A cast that fits its template has a struct for each entry.
    assert(document.node(member).tag == .@"struct");
    var field = document.node(member).first_child;
    const tones = while (field != document_module.none) {
        if (std.mem.eql(u8, document.name(field), "tones")) break document.value(field);
        field = document.node(field).next_sibling;
    } else return null;
    if (document.node(tones).tag != .array) return null;
    return tones;
}

/// Whether the cast's `entry` lists `tone` among its `tones`.
fn lists_tone(document: *const Document, entry: u32, tone: []const u8) bool {
    const tones = tones_of(document, entry) orelse return false;
    var element = document.node(tones).first_child;
    var steps: u32 = 0;
    while (element != document_module.none) : (element = document.node(element).next_sibling) {
        assert(steps < document.nodes.len);
        steps += 1;
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const node = document.node(element);
        // A string that read against `[]bytes` decodes into the longest a text may be.
        const text = values.decode_string(node.tag, document.text(element), &buffer) catch
            unreachable;
        if (std.mem.eql(u8, text, tone)) return true;
    }
    return false;
}

/// A spoken line with a tone.
const Spoken = struct {
    /// The script's, and the tone's place in it.
    path: []const u8,
    place: Place,
    span: story_suggestions.Span,
    tone: []const u8,
    /// Its speaker, a declaration.
    character: u32,
};

/// `the cast lists no tone 'booming' for 'hollis'`, at the tone.
fn report_tone(
    checking: *const Checking,
    document: *const Document,
    entry: u32,
    spoken: Spoken,
) void {
    const tone = spoken.tone;
    const tree = checking.tree;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Two names, cut, and a few words fit.
    writer.writeAll("the cast lists no tone ") catch unreachable;
    unit_names.write_quoted(&writer, "", tone) catch unreachable;
    writer.writeAll(" for ") catch unreachable;
    const name = tree.declarations[spoken.character].name;
    unit_names.write_quoted(&writer, "", tree.strings.get(name)) catch unreachable;
    var nearest: Nearest = .init(tone);
    var addition: ?story_diagnostics.Edit = null;
    var edit_buffer: story_cast_edits.Buffer = undefined;
    if (tones_of(document, entry)) |tones| {
        offer_tones(&nearest, document, tones);
        addition = story_cast_edits.tone_of(document, tones, tone, &edit_buffer);
    } else {
        addition = story_cast_edits.tones_with(document, entry, tone, &edit_buffer);
    }
    checking.sink.put(.{
        .path = spoken.path,
        .code = .tool,
        .place = spoken.place,
        .message = writer.buffered(),
        .nearly = story_suggestions.edit_at(&nearest, spoken.path, spoken.span),
        .addition = addition,
    });
}

/// Offers the names in the array `tones`.
fn offer_tones(nearest: *Nearest, document: *const Document, tones: u32) void {
    var element = document.node(tones).first_child;
    for (0..document.node(tones).child_count) |_| {
        const text = document.text(element);
        // One with an escape, or of lines, is no plain name, so it is never suggested.
        if (text.len >= 2) nearest.offer(text[1 .. text.len - 1]);
        element = document.node(element).next_sibling;
    }
    assert(element == document_module.none);
}
