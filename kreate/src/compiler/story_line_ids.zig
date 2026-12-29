//! The line IDs of a linked story (spec §10.2): the link reads the story's lock file,
//! `l10n/lines.ziggy`, and gives each message the ID of the live line of the same owner with
//! the same fingerprint; of several, the first in the file to the first in the script. It
//! never works out what became of a line that isn't there: that is `kreate lines`'s
//! (line_match.zig), and until it runs again an edited line has no ID, prints in the source
//! language, and a strict build refuses it.
//!
//! A game links in memory it gives, so nothing here allocates. The lines of data texts are
//! skipped by their owners: no script holds them.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const limits = core.limits;
const line_lock = @import("line_lock.zig");
const memory_carver = @import("memory_carver.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_import = @import("story_import.zig");
const story_linked = @import("story_linked.zig");
const story_state_keys = @import("story_state_keys.zig");
const story_tags = @import("story_tags.zig");
const story_tree = @import("story_tree.zig");

const document_module = kreate_data.document;
const Carver = memory_carver.Carver;
const Document = document_module.Document;
const Id = line_lock.Id;
const Imported = story_import.Imported;
const Linked = story_linked.Linked;
const Path = story_state_keys.Path;
const Schema = kreate_data.schema.Schema;
const Sink = story_diagnostics.Sink;
const none = story_tree.none;

/// A message without an ID.
pub const no_id: u32 = std.math.maxInt(u32);

/// A live line of the lock file.
const Entry = struct {
    owner: []const u8,
    fingerprint: u32,
    place: u32,
    id: u32,

    /// By owner, fingerprint and place.
    fn less(_: void, left: Entry, right: Entry) bool {
        const owners = std.mem.order(u8, left.owner, right.owner);
        if (owners != .eq) return owners == .lt;
        if (left.fingerprint != right.fingerprint) return left.fingerprint < right.fingerprint;
        return left.place < right.place;
    }

    fn less_id(_: void, left: Entry, right: Entry) bool {
        if (left.id != right.id) return left.id < right.id;
        return less({}, left, right);
    }
};

/// A message that a line of the lock file may be.
const Text = struct {
    message: u32,
    /// Its declaration, or `none` for the story's own tags.
    owner: u32,
    fingerprint: u32,
    /// Where it starts in its script, which holds all of its owner.
    offset: u32,

    fn less(_: void, left: Text, right: Text) bool {
        if (left.owner != right.owner) return left.owner < right.owner;
        if (left.fingerprint != right.fingerprint) return left.fingerprint < right.fingerprint;
        return left.offset < right.offset;
    }
};

/// The story's lock file as the link read it.
pub const Lock = struct {
    /// Sorted (`Entry.less`), each ID once.
    entries: []const Entry,
};

const Buffers = struct {
    nodes: []document_module.Node,
    entries: []Entry,
    texts: []Text,
    /// Each message's ID, or `no_id`.
    ids: []u32,

    /// Nothing for a story without a lock file.
    fn carve(carver: *Carver, imported: *const Imported) Buffers {
        const lock = imported.listing.lock orelse
            return .{ .nodes = &.{}, .entries = &.{}, .texts = &.{}, .ids = &.{} };
        const counts = line_lock.counts_max(lock);
        const messages = messages_of(imported);
        return .{
            .nodes = carver.take(document_module.Node, counts.nodes),
            .entries = carver.take(Entry, counts.lines),
            .texts = carver.take(Text, messages),
            .ids = carver.take(u32, messages),
        };
    }
};

fn messages_of(imported: *const Imported) u32 {
    var count: u32 = 0;
    for (0..imported.units.len) |index| {
        count += @intCast(imported.unit(@intCast(index)).tables.messages.len);
    }
    return count;
}

/// The bytes of memory `read` and `assign` need for `imported`.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, imported);
    assert((carver.used == 0) == (imported.listing.lock == null));
    return carver.used;
}

/// The story's lock file, read into `memory`, `memory_bytes` long; null for a story without
/// one, and for one that breaks a rule, which `sink` is told.
pub fn read(
    imported: *const Imported,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) ?Lock {
    assert(memory.len >= memory_bytes(imported));
    const source = imported.listing.lock orelse return null;
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, imported);
    if (line_lock.conflict_line(source)) |line| {
        const place: story_diagnostics.Place = .{ .line = line, .column = 1 };
        sink.add(line_lock.path, .tool, place, "a merge conflict: run 'kreate lines --merge'");
        return null;
    }
    var diagnostic: kreate_data.Diagnostic = .{};
    const entries = read_entries(source, &buffers, &diagnostic) catch {
        const place: story_diagnostics.Place = .{
            .line = diagnostic.line,
            .column = diagnostic.column,
        };
        sink.add(line_lock.path, .tool, place, diagnostic.message());
        return null;
    };
    return .{ .entries = keep_first(entries) };
}

fn read_entries(
    source: []const u8,
    buffers: *const Buffers,
    diagnostic: *kreate_data.Diagnostic,
) error{LockInvalid}![]Entry {
    const document = try line_lock.parse(source, buffers.nodes, diagnostic);
    const list = document.find_field(Document.root, "lines");
    // The schema has the field, and the document fits it.
    assert(list != document_module.none);
    var count: u32 = 0;
    var child = document.node(list).first_child;
    while (child != document_module.none) : (child = document.node(child).next_sibling) {
        if (try read_entry(&document, child, diagnostic)) |entry| {
            buffers.entries[count] = entry;
            count += 1;
        }
    }
    return buffers.entries[0..count];
}

/// The entry at `node`, or null for a retired one, or one whose owner is spelled with an
/// escape: that is a data entry's key.
fn read_entry(
    document: *const Document,
    node: u32,
    diagnostic: *kreate_data.Diagnostic,
) error{LockInvalid}!?Entry {
    const rules: line_lock.Rules = .{ .source = document.source, .diagnostic = diagnostic };
    const id = string_of(document, document.find_field(node, "id")).?;
    const state = document.name(document.find_field(node, "state"));
    const live = try rules.live(
        id,
        std.meta.stringToEnum(line_lock.State, state).?,
        try place_of(document, node, &rules, id),
        string_of(document, document.find_field(node, "fingerprint")),
    ) orelse return null;
    const id_number = (try rules.id_of(id)).number();
    const owner = document.find_field(node, "owner");
    if (document.node(owner).tag != .string) return null;
    return .{
        .owner = string_of(document, owner).?,
        .fingerprint = live.fingerprint,
        .place = live.place,
        .id = id_number,
    };
}

/// The string at `node` as spelled, or null for `null`. An ID or a fingerprint with an escape
/// is none.
fn string_of(document: *const Document, node: u32) ?[]const u8 {
    const spelled = document.text(node);
    return switch (document.node(node).tag) {
        .null => null,
        .string, .string_escaped => spelled[1 .. spelled.len - 1],
        // `\\\\` lines.
        .string_lines => spelled,
        else => unreachable,
    };
}

fn place_of(
    document: *const Document,
    node: u32,
    rules: *const line_lock.Rules,
    id: []const u8,
) error{LockInvalid}!?u32 {
    const place = document.find_field(node, "place");
    if (document.node(place).tag == .null) return null;
    const value = kreate_data.values.parse_integer(document.text(place)) orelse -1;
    return std.math.cast(u32, value) orelse rules.fail(id, "has a place no line has");
}

/// `entries` with each ID once, sorted. Git may merge two branches' lock files so that one
/// stands twice: until `kreate lines` runs, one line has it, and the other has none.
fn keep_first(entries: []Entry) []const Entry {
    std.mem.sort(Entry, entries, {}, Entry.less_id);
    var count: u32 = 0;
    for (entries) |entry| {
        if (count > 0 and entries[count - 1].id == entry.id) continue;
        entries[count] = entry;
        count += 1;
    }
    std.mem.sort(Entry, entries[0..count], {}, Entry.less);
    return entries[0..count];
}

/// Each message's ID by `lock`, or `no_id`, in the `memory` it was read into. `linked` is
/// the story merged from `imported`.
pub fn assign(
    imported: *const Imported,
    linked: *const Linked,
    lock: *const Lock,
    tag_schema: ?*const Schema,
    memory: []align(memory_carver.alignment_max) u8,
) []const u32 {
    assert(imported.listing.lock != null);
    assert(memory.len >= memory_bytes(imported));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, imported);
    assert(buffers.ids.len == linked.tables.messages.len);
    @memset(buffers.ids, no_id);
    const texts = find_texts(imported, linked, tag_schema, buffers.texts);
    std.mem.sort(Text, texts, {}, Text.less);
    var start: u32 = 0;
    while (start < texts.len) {
        const owner = texts[start].owner;
        var end = start + 1;
        while (end < texts.len and texts[end].owner == owner) end += 1;
        assign_owner(linked, lock.entries, texts[start..end], buffers.ids);
        start = end;
    }
    return buffers.ids;
}

/// The IDs of `texts`, all of one owner, sorted as its entries are.
fn assign_owner(
    linked: *const Linked,
    entries: []const Entry,
    texts: []const Text,
    ids: []u32,
) void {
    assert(texts.len > 0);
    var buffer: [Path.bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    if (texts[0].owner != none) {
        const path: Path = .of(&linked.tree, texts[0].owner);
        path.write(&linked.tree, &writer) catch unreachable;
    }
    const owner = writer.buffered();
    var at = std.sort.lowerBound(Entry, entries, owner, order_owner);
    for (texts) |text| {
        while (at < entries.len and std.mem.eql(u8, entries[at].owner, owner)) : (at += 1) {
            if (entries[at].fingerprint >= text.fingerprint) break;
        }
        if (at == entries.len or !std.mem.eql(u8, entries[at].owner, owner)) return;
        if (entries[at].fingerprint != text.fingerprint) continue;
        assert(ids[text.message] == no_id);
        ids[text.message] = entries[at].id;
        at += 1;
    }
}

fn order_owner(owner: []const u8, entry: Entry) std.math.Order {
    return std.mem.order(u8, owner, entry.owner);
}

/// Each message that is translated (spec §10.1.4), as translation_units.zig finds them: a
/// line's text or a title that isn't empty, and the text of a tag whose key is marked.
fn find_texts(
    imported: *const Imported,
    linked: *const Linked,
    tag_schema: ?*const Schema,
    texts: []Text,
) []Text {
    var count: u32 = 0;
    var record: u32 = 0;
    const messages = linked.tables.messages;
    for (linked.units) |unit| {
        const source = imported.listing.files[unit.file].bytes;
        const positions_end = unit.positions.start + unit.positions.count;
        while (record < messages.len) : (record += 1) {
            const message = messages[record];
            if (message.position.to_int() >= positions_end) break;
            const offset = linked.position(message.position).offset;
            const written = line_text(source, offset);
            const text = switch (message.kind_of()) {
                .text, .title => written,
                .tag => story_tags.translated_text(tag_schema orelse continue, written) orelse
                    continue,
            };
            if (text.len == 0) continue;
            texts[count] = .{
                .message = record,
                .owner = if (message.owner.is_none()) none else message.owner.to_int(),
                .fingerprint = line_lock.fingerprint_of(&.{text}),
                .offset = offset,
            };
            count += 1;
        }
    }
    assert(record == messages.len);
    return texts[0..count];
}

/// The text of the line token that starts at `offset`, without its sigil and the spaces
/// around it.
fn line_text(source: []const u8, offset: u32) []const u8 {
    assert(offset < source.len);
    var end = std.mem.indexOfScalarPos(u8, source, offset, '\n') orelse source.len;
    if (end > offset + 1 and source[end - 1] == '\r') end -= 1;
    return std.mem.trim(u8, source[offset + 1 .. end], " ");
}
