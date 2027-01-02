//! A language pack as bytes (spec §10.5, docs/pack_format.md): what `kreate build` writes for
//! each language beside the linked story, and what a host loads to play the story in it.
//!
//! A pack is an addition to one linked story, whose hash it holds. It has a line for each of
//! the story's messages, translated or not, and the pieces, code, strings and paths of the
//! translated ones; the texts of the data; the names of items; and the data files that the
//! language has of its own. Its indices are those the
//! story would have with the pack's records after its own, so `load` gives the story with the
//! translated lines in place: all that plays a story plays that one, and every record but the
//! messages' pieces is the story's.
//!
//! `load` trusts nothing, as the linked story's (linked_image.zig).

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const image_layout = @import("image_layout.zig");
const language_overlays = @import("language_overlays.zig");
const linked_image = @import("linked_image.zig");
const linked_image_checks = @import("linked_image_checks.zig");
const memory_carver = @import("memory_carver.zig");
const story_linked = @import("story_linked.zig");
const story_replacement = @import("story_replacement.zig");
const unit_module = @import("unit.zig");
const unit_strings = @import("unit_strings.zig");
const unit_tables = @import("unit_tables.zig");

const limits = core.limits;
const Carver = memory_carver.Carver;
const Code = core.languages.Code;
const ImagePath = linked_image.ImagePath;
const Language = core.languages.Language;
const Linked = story_linked.Linked;
const Message = unit_tables.Message;
const MessagePiece = unit_tables.MessagePiece;
const Node = kreate_data.document.Node;
const PackedCounts = linked_image.PackedCounts;
const Path = story_linked.Path;
const Range = unit_tables.Range;
const Read = @import("story_data.zig").Read;
const StoryName = kreate_data.StoryName;
const StringId = unit_module.StringId;

pub const none = std.math.maxInt(u32);
pub const magic = "KREATEPK";
/// Goes up with every change to the header, a section or a record, and with the linked
/// story's when it changes a piece's, the code's or a path's. 1: the first. 2: the language's
/// data files.
pub const format_version: u32 = 2;

/// `load`'s faults: the pack's own, then those of the story it makes.
pub const Fault = linked_image.Fault || error{
    /// Not a language pack: too short for a header, or another magic.
    NotALanguagePack,
    /// A pack of another linked story, or of an older build of this one.
    PackOfAnotherStory,
    /// A line of a language the pack hasn't, or whose pieces don't follow the line's before.
    InvalidLine,
    /// A text of data that isn't there, of a language the pack hasn't, with the wrong number
    /// of forms or a form too long, or out of order.
    InvalidDataText,
    /// A name of what is no item, of a language the pack hasn't, too long, or out of order.
    InvalidItemName,
    /// A document of what is no data file or one with texts for the catalog, that breaks the
    /// file's schema or the story, or out of order.
    InvalidOverlay,
};

/// A message's line: its language's place in the pack's, and its pieces among the pack's. The
/// source's own has no language and no pieces.
pub const Line = extern struct {
    language: u32,
    pieces: Range,

    pub const of_source: Line = .{ .language = none, .pieces = .empty };
};

/// The translation of a data field: the node of its value, and its forms in `data_forms`, one
/// for a field marked `kreate: text` or `kreate: template`, and the language's for a `kreate:
/// plural` one. A render checks a template's text again (text_template.zig): the load doesn't.
pub const DataText = extern struct {
    data_file: u32,
    node: u32,
    language: u32,
    forms: Range,
};

/// The name of the item declared at `declaration`.
pub const ItemName = extern struct {
    declaration: u32,
    language: u32,
    name: StringId,
};

/// The document of a data file in the pack's language (language_overlays.zig), whole.
pub const Overlay = extern struct {
    data_file: u32,
    /// Its bytes in `overlay_bytes`.
    bytes: Range,
};

/// A pack's sections.
pub const Parts = struct {
    /// `linked_image.hash_of` the story it belongs to.
    story: []const u64,
    /// The pack's language, then those that give the lines it lacks.
    languages: []const Code,
    /// One for each message.
    lines: []const Line,
    /// Their string, code and site indices are the story's, then the pack's.
    pieces: []const MessagePiece,
    /// The pack's strings follow the story's: the first is the story's count.
    string_bytes: []const u8,
    string_ends: []const u32,
    code_opcodes: []const u8,
    code_operands: []const u32,
    paths: []const ImagePath,
    path_steps: []const StringId,
    /// Sorted by data file, then node.
    data_texts: []const DataText,
    data_forms: []const StringId,
    /// Sorted by declaration.
    item_names: []const ItemName,
    /// Sorted by data file.
    overlays: []const Overlay,
    overlay_bytes: []const u8,
};

const names = std.meta.fieldNames(Parts);

fn ElementOf(comptime name: []const u8) type {
    return std.meta.Elem(@FieldType(Parts, name));
}

const element_sizes: [names.len]u32 = sizes: {
    var sizes: [names.len]u32 = undefined;
    for (names, &sizes) |name, *size| size.* = @sizeOf(ElementOf(name));
    break :sizes sizes;
};

const Layout = image_layout.LayoutOf(.{
    .magic = magic,
    .version = format_version,
    .element_sizes = &element_sizes,
});

/// The pack's own records' fields, in order: changing one changes the format, and
/// `format_version`. The others are pinned by linked_image.zig and unit_image.zig.
const record_layouts = .{
    .{ Line, 12, .{ .{ "language", 0 }, .{ "pieces", 4 } } },
    .{ DataText, 20, .{
        .{ "data_file", 0 }, .{ "node", 4 }, .{ "language", 8 }, .{ "forms", 12 },
    } },
    .{ ItemName, 12, .{ .{ "declaration", 0 }, .{ "language", 4 }, .{ "name", 8 } } },
    .{ Overlay, 12, .{ .{ "data_file", 0 }, .{ "bytes", 4 } } },
};

comptime {
    for (names) |name| assert(std.meta.hasUniqueRepresentation(ElementOf(name)));
    for (record_layouts) |record| {
        const Record = record[0];
        assert(@sizeOf(Record) == record[1]);
        assert(std.meta.fieldNames(Record).len == record[2].len);
        for (record[2], std.meta.fieldNames(Record)) |field, name| {
            assert(std.mem.eql(u8, field[0], name));
            assert(@offsetOf(Record, name) == field[1]);
        }
    }
}

fn counts_of(parts: *const Parts) [names.len]u32 {
    var counts: [names.len]u32 = undefined;
    inline for (names, &counts) |name, *count| count.* = @intCast(@field(parts, name).len);
    return counts;
}

/// The image's size in bytes, as `write` writes it.
pub fn image_bytes(parts: *const Parts) u64 {
    const counts = counts_of(parts);
    return Layout.bytes_of(&counts);
}

/// Writes `parts` as an image. The same parts always give the same bytes.
pub fn write(parts: *const Parts, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(parts.story.len == 1 and parts.languages.len > 0);
    assert(parts.code_opcodes.len == parts.code_operands.len);
    const counts = counts_of(parts);
    try Layout.write_head(&counts, writer);
    inline for (names, 0..) |name, position| {
        try writer.writeAll(std.mem.sliceAsBytes(@field(parts, name)));
        try Layout.write_padding(&counts, position, writer);
    }
}

/// A language pack, loaded. It borrows the story it belongs to, and the memory it was loaded
/// into.
pub const Pack = struct {
    /// The story with the pack's lines in the place of its own, and the pack's strings, code
    /// and paths after its own. All other records are the story's.
    linked: Linked,
    parts: Parts,
    /// By data file, its schema and the language's document of it, or null for one that the
    /// language reads as the story has it.
    data: []const ?Read,

    /// The language that message `message` prints in, or null for the source's.
    pub fn language_of(pack: *const Pack, message: u32) ?Language {
        const place = pack.parts.lines[message].language;
        return if (place == none) null else pack.language_at(place);
    }

    /// The language `place` of the pack's.
    pub fn language_at(pack: *const Pack, place: u32) Language {
        // The load checked every code.
        return Language.find(pack.parts.languages[place].text()) catch unreachable;
    }

    /// The translation of the data field whose value is at `node` of `data_file`, or null.
    pub fn data_text(pack: *const Pack, data_file: u32, node: u32) ?*const DataText {
        const texts = pack.parts.data_texts;
        const wanted: DataText = .{
            .data_file = data_file,
            .node = node,
            .language = none,
            .forms = .empty,
        };
        const place = std.sort.binarySearch(DataText, texts, wanted, order_data) orelse
            return null;
        assert(texts[place].node == node);
        return &texts[place];
    }

    /// Form `form` of `text`: the load checked that it has each of its language's.
    pub fn form_of(pack: *const Pack, text: *const DataText, form: u32) []const u8 {
        assert(form < text.forms.count);
        const place = text.forms.start + form;
        return pack.linked.strings.get(pack.parts.data_forms[place]);
    }

    /// The name of the item declared at `declaration`, or null for one that has none.
    pub fn item_name(pack: *const Pack, declaration: u32) ?[]const u8 {
        const found = std.sort.binarySearch(
            ItemName,
            pack.parts.item_names,
            declaration,
            order_item,
        ) orelse return null;
        assert(pack.parts.item_names[found].declaration == declaration);
        return pack.linked.strings.get(pack.parts.item_names[found].name);
    }
};

pub fn order_data(left: DataText, right: DataText) std.math.Order {
    const by_file = std.math.order(left.data_file, right.data_file);
    return if (by_file == .eq) std.math.order(left.node, right.node) else by_file;
}

fn order_item(declaration: u32, item: ItemName) std.math.Order {
    return std.math.order(declaration, item.declaration);
}

const PartBuffers = buffers: {
    var types: [names.len]type = undefined;
    for (names, &types) |name, *Field| Field.* = []ElementOf(name);
    break :buffers @Struct(.auto, null, names, &types, &@splat(.{}));
};

/// What a load fills.
const Buffers = struct {
    /// The sections, copied.
    parts: PartBuffers,
    /// The story's tables and the pack's after them.
    string_bytes: []u8,
    string_ends: []u32,
    messages: []Message,
    pieces: []MessagePiece,
    code_opcodes: []u8,
    code_operands: []u32,
    paths: []Path,
    path_steps: []StringId,
    data: []?Read,
    /// The overlays' documents, one after the other: a node a byte at most, and the names that
    /// the checks find in them.
    nodes: []Node,
    names: []StoryName,
    /// For the checks.
    declarations: []unit_module.Declaration,

    fn carve(carver: *Carver, story: *const PackedCounts, layout: *const Layout) Buffers {
        var buffers: Buffers = undefined;
        inline for (names, 0..) |name, position| {
            const count = layout.count_at(position);
            @field(buffers.parts, name) = carver.take(ElementOf(name), count);
        }
        const string_bytes = story.string_bytes + count_in(layout, "string_bytes");
        buffers.string_bytes = carver.take(u8, string_bytes);
        buffers.string_ends = carver.take(u32, story.strings + count_in(layout, "string_ends"));
        buffers.messages = carver.take(Message, story.messages);
        // At most all of the story's own, and all of the pack's.
        buffers.pieces = carver.take(MessagePiece, story.pieces + count_in(layout, "pieces"));
        const code = story.code + count_in(layout, "code_opcodes");
        buffers.code_opcodes = carver.take(u8, code);
        buffers.code_operands = carver.take(u32, code);
        buffers.paths = carver.take(Path, story.paths + count_in(layout, "paths"));
        const path_steps = story.path_steps + count_in(layout, "path_steps");
        buffers.path_steps = carver.take(StringId, path_steps);
        buffers.data = carver.take(?Read, story.data_files);
        const nodes = count_in(layout, "overlay_bytes") + count_in(layout, "overlays");
        buffers.nodes = carver.take(Node, nodes);
        buffers.names = carver.take(StoryName, nodes);
        buffers.declarations = carver.take(unit_module.Declaration, story.declarations);
        return buffers;
    }
};

/// How many elements the section `name` has.
fn count_in(layout: *const Layout, comptime name: []const u8) u64 {
    const position = comptime for (names, 0..) |own, index| {
        if (std.mem.eql(u8, own, name)) break index;
    } else unreachable;
    return layout.count_at(position);
}

fn layout_of(bytes: []const u8) Fault!Layout {
    return Layout.read(bytes) catch |fault| switch (fault) {
        error.WrongMagic => error.NotALanguagePack,
        else => |other| other,
    };
}

/// The bytes of memory `load` needs for the pack `bytes` of the story `linked`, once its form
/// and its counts are checked.
pub fn load_memory_bytes(linked: *const Linked, bytes: []const u8) Fault!u64 {
    return load_memory_bytes_by(&.of(linked), bytes);
}

/// As `load_memory_bytes`, for a story that isn't loaded yet: by its counts.
pub fn load_memory_bytes_by(story: *const PackedCounts, bytes: []const u8) Fault!u64 {
    const layout = try layout_of(bytes);
    return memory_bytes_of(story, &layout);
}

/// As `load_memory_bytes_by`, for a pack of `bytes` bytes that `reader` unpacks: it reads as
/// far as the counts.
pub fn load_needs(
    story: *const PackedCounts,
    reader: *std.Io.Reader,
    bytes: u64,
) (Fault || std.Io.Reader.Error)!u64 {
    const layout = Layout.outline(reader, bytes, &.{}) catch |fault| return switch (fault) {
        error.WrongMagic => error.NotALanguagePack,
        else => |other| other,
    };
    return memory_bytes_of(story, &layout);
}

fn memory_bytes_of(story: *const PackedCounts, layout: *const Layout) Fault!u64 {
    try check_counts(story, layout);
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, story, layout);
    assert(carver.used > 0);
    return carver.used;
}

/// A pack of a story has a line for each message, and leaves every index of the two together
/// a u32.
fn check_counts(story: *const PackedCounts, layout: *const Layout) Fault!void {
    if (count_in(layout, "story") != 1) return error.InvalidCount;
    const languages = count_in(layout, "languages");
    if (languages == 0 or languages > limits.languages_max) return error.InvalidCount;
    if (count_in(layout, "lines") != story.messages) return error.InvalidCount;
    if (count_in(layout, "code_opcodes") != count_in(layout, "code_operands")) {
        return error.InvalidCount;
    }
    if (count_in(layout, "overlays") > story.data_files) return error.InvalidCount;
    const sums = [_]u64{
        story.string_bytes + count_in(layout, "string_bytes"),
        story.strings + count_in(layout, "string_ends"),
        story.pieces + count_in(layout, "pieces"),
        story.code + count_in(layout, "code_opcodes"),
        story.path_steps + count_in(layout, "path_steps"),
        count_in(layout, "overlay_bytes") + count_in(layout, "overlays"),
    };
    for (sums) |sum| if (sum >= none) return error.InvalidCount;
    if (story.paths + count_in(layout, "paths") > core.code.Target.index_max) {
        return error.InvalidCount;
    }
}

/// Loads a language pack of the story `linked`, read from anywhere, into `memory`,
/// `load_memory_bytes(linked, bytes)` long. Everything is checked: bytes that aren't a pack of
/// this story are a named fault, and those of a pack of another story leave `memory` as it
/// was. The pack borrows `linked` and `memory`, not `bytes`.
pub fn load(
    linked: *const Linked,
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
) Fault!Pack {
    return load_as(linked, bytes, memory, .checked);
}

/// Loads a pack that this build wrote of the story `linked`, as `load` does: the header, the
/// counts and the data files are checked, the rest is trusted. Safe builds check it as `load`
/// does, and panic on a bad one.
pub fn load_trusted(
    linked: *const Linked,
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
) Fault!Pack {
    return load_as(linked, bytes, memory, .trusted);
}

const Trust = enum { checked, trusted };

/// A check's fault: `load`'s to return, a trusted load's to panic on.
fn expect(comptime trust: Trust, result: Fault!void) Fault!void {
    result catch |fault| {
        if (trust == .trusted) @panic("a trusted language pack is bad");
        return fault;
    };
}

fn load_as(
    linked: *const Linked,
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
    comptime trust: Trust,
) Fault!Pack {
    const layout = try layout_of(bytes);
    assert(memory.len >= try load_memory_bytes(linked, bytes));
    const checks = trust == .checked or std.debug.runtime_safety;
    if (checks) try expect(trust, check_story_hash(linked, &layout));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, &.of(linked), &layout);
    var parts: Parts = undefined;
    inline for (names, 0..) |name, position| {
        const buffer = @field(buffers.parts, name);
        layout.copy_at(position, ElementOf(name), buffer);
        @field(parts, name) = buffer;
    }
    if (checks) try expect(trust, check_parts(linked, &parts));
    const pack: Pack = .{
        .linked = add_to(linked, &parts, &buffers),
        .parts = parts,
        .data = buffers.data,
    };
    if (checks) {
        const story = linked_image_checks.check_story(&pack.linked, buffers.declarations);
        try expect(trust, story);
    }
    try read_overlays(linked, &parts, &buffers);
    if (checks) {
        try expect(trust, check_data_texts(&pack));
        try expect(trust, check_item_names(&pack));
    }
    return pack;
}

fn check_story_hash(linked: *const Linked, layout: *const Layout) Fault!void {
    var story: [1]u64 = undefined;
    comptime assert(std.mem.eql(u8, names[0], "story"));
    layout.copy_at(0, u64, &story);
    if (story[0] != linked_image.hash_of(linked)) return error.PackOfAnotherStory;
}

/// What the records need before the pack's are added to the story's.
fn check_parts(linked: *const Linked, parts: *const Parts) Fault!void {
    assert(parts.lines.len == linked.tables.messages.len);
    try check_languages(parts);
    try check_strings(parts);
    try check_lines(parts);
    try check_paths(linked, parts);
}

/// Reads each overlay as a document in the place of its data file's, and checks it as one that
/// the host gives is (story_replacement.zig).
fn read_overlays(linked: *const Linked, parts: *const Parts, buffers: *const Buffers) Fault!void {
    @memset(buffers.data, null);
    var next: u32 = 0;
    var nodes: usize = 0;
    var data_files: u32 = 0;
    for (parts.overlays) |overlay| {
        if (overlay.data_file < data_files or overlay.data_file >= buffers.data.len) {
            return error.InvalidOverlay;
        }
        data_files = overlay.data_file + 1;
        const shipped = &(linked.documents.reads[overlay.data_file] orelse
            return error.InvalidOverlay);
        if (language_overlays.has_texts(&shipped.schema)) return error.InvalidOverlay;
        if (overlay.bytes.start != next) return error.InvalidOverlay;
        if (!overlay.bytes.fits(parts.overlay_bytes.len)) return error.InvalidOverlay;
        next += overlay.bytes.count;
        const bytes = parts.overlay_bytes[overlay.bytes.start..][0..overlay.bytes.count];
        const room = buffers.nodes[nodes..][0 .. bytes.len + 1];
        const names_room = buffers.names[nodes..][0..room.len];
        nodes += room.len;
        var diagnostic: kreate_data.Diagnostic = .{};
        const document = kreate_data.document.parse(bytes, room, "", &diagnostic) catch
            return error.InvalidOverlay;
        buffers.data[overlay.data_file] = story_replacement.check_document(
            linked,
            overlay.data_file,
            &document,
            names_room,
            &diagnostic,
        ) catch return error.InvalidOverlay;
    }
    if (next != parts.overlay_bytes.len) return error.InvalidOverlay;
    assert(nodes <= buffers.nodes.len);
}

fn check_languages(parts: *const Parts) Fault!void {
    assert(parts.languages.len > 0);
    for (parts.languages, 0..) |*code, index| {
        if (!code.is_valid()) return error.InvalidLanguage;
        for (parts.languages[0..index]) |*before| {
            if (std.mem.eql(u8, &before.bytes, &code.bytes)) return error.InvalidLanguage;
        }
    }
}

/// No string is empty: that one is the story's first.
fn check_strings(parts: *const Parts) Fault!void {
    const bytes = parts.string_bytes;
    var start: u32 = 0;
    for (parts.string_ends) |end| {
        if (end <= start or end > bytes.len) return error.InvalidStrings;
        if (!std.unicode.utf8ValidateSlice(bytes[start..end])) return error.InvalidStrings;
        start = end;
    }
    if (start != bytes.len) return error.InvalidStrings;
}

fn check_lines(parts: *const Parts) Fault!void {
    assert(parts.languages.len <= limits.languages_max);
    var next: u32 = 0;
    for (parts.lines) |line| {
        if (line.pieces.count == 0) {
            if (line.pieces.start != 0) return error.InvalidLine;
        } else {
            if (line.pieces.start != next) return error.InvalidLine;
            if (!line.pieces.fits(parts.pieces.len)) return error.InvalidLine;
            next += line.pieces.count;
        }
        if (line.language == none) {
            if (line.pieces.count != 0) return error.InvalidLine;
        } else if (line.language >= parts.languages.len) return error.InvalidLine;
    }
    if (next != parts.pieces.len) return error.InvalidLine;
}

fn check_paths(linked: *const Linked, parts: *const Parts) Fault!void {
    const strings = linked.strings.ends.len + parts.string_ends.len;
    for (parts.path_steps) |step| {
        if (step.is_none() or step.to_int() >= strings) return error.InvalidPath;
    }
    const steps: u32 = @intCast(linked.path_steps.len + parts.path_steps.len);
    assert(steps < none);
    const data_bytes: u32 = @intCast(linked.documents.bytes.len);
    var next: u32 = @intCast(linked.path_steps.len);
    for (parts.paths) |*path| {
        if (!linked_image_checks.path_fits(path, steps, data_bytes)) return error.InvalidPath;
        if (path.steps.start != next) return error.InvalidPath;
        next += path.steps.count;
    }
    if (next != steps) return error.InvalidPath;
}

/// The story `linked` with the lines, the strings, the code and the paths of `parts`.
fn add_to(linked: *const Linked, parts: *const Parts, buffers: *const Buffers) Linked {
    const tables = &linked.tables;
    assert(parts.lines.len == tables.messages.len);
    append(u8, buffers.string_bytes, linked.strings.bytes, parts.string_bytes);
    const own_ends = linked.strings.ends.len;
    append(u32, buffers.string_ends, linked.strings.ends, parts.string_ends);
    for (buffers.string_ends[own_ends..]) |*end| end.* += @intCast(linked.strings.bytes.len);
    append(u8, buffers.code_opcodes, tables.code_opcodes, parts.code_opcodes);
    append(u32, buffers.code_operands, tables.code_operands, parts.code_operands);
    append(StringId, buffers.path_steps, linked.path_steps, parts.path_steps);
    @memcpy(buffers.paths[0..linked.paths.len], linked.paths);
    for (buffers.paths[linked.paths.len..], parts.paths) |*path, *record| {
        path.* = record.path_of(linked.documents.bytes);
    }
    var pieces: u32 = 0;
    for (buffers.messages, tables.messages, parts.lines) |*message, own, line| {
        message.* = own;
        const from = if (line.language == none)
            tables.message_pieces[own.pieces.start..][0..own.pieces.count]
        else
            parts.pieces[line.pieces.start..][0..line.pieces.count];
        message.pieces = if (from.len == 0)
            .empty
        else
            .{ .start = pieces, .count = @intCast(from.len) };
        @memcpy(buffers.pieces[pieces..][0..from.len], from);
        pieces += @intCast(from.len);
    }
    var result = linked.*;
    result.strings = .{ .bytes = buffers.string_bytes, .ends = buffers.string_ends };
    result.tree.strings = result.strings;
    result.path_steps = buffers.path_steps;
    result.paths = buffers.paths;
    result.tables.messages = buffers.messages;
    result.tables.message_pieces = buffers.pieces[0..pieces];
    result.tables.code_opcodes = buffers.code_opcodes;
    result.tables.code_operands = buffers.code_operands;
    return result;
}

fn append(
    comptime Element: type,
    into: []Element,
    own: []const Element,
    more: []const Element,
) void {
    assert(into.len == own.len + more.len);
    @memcpy(into[0..own.len], own);
    @memcpy(into[own.len..], more);
}

/// Whether `string` is one of the pack's story, and no longer than a text value.
fn is_text(pack: *const Pack, string: StringId) bool {
    const strings: unit_strings.Strings = pack.linked.strings;
    if (string.is_none() or string.to_int() >= strings.count()) return false;
    const length = strings.get(string).len;
    return length > 0 and length <= limits.text_value_bytes_max;
}

fn check_data_texts(pack: *const Pack) Fault!void {
    const parts = &pack.parts;
    const reads = pack.linked.documents.reads;
    for (parts.data_forms) |form| {
        if (!is_text(pack, form)) return error.InvalidDataText;
    }
    var next: u32 = 0;
    for (parts.data_texts, 0..) |text, index| {
        if (index > 0 and order_data(parts.data_texts[index - 1], text) != .lt) {
            return error.InvalidDataText;
        }
        if (text.data_file >= reads.len) return error.InvalidDataText;
        const read = &(reads[text.data_file] orelse return error.InvalidDataText);
        if (text.node >= read.document.nodes.len) return error.InvalidDataText;
        if (text.language >= parts.languages.len) return error.InvalidDataText;
        const forms: u32 = switch (read.document.node(text.node).tag) {
            .string, .string_escaped, .string_lines => 1,
            .array => pack.language_at(text.language).forms_count(),
            else => return error.InvalidDataText,
        };
        assert(forms > 0);
        if (text.forms.start != next or text.forms.count != forms) return error.InvalidDataText;
        if (!text.forms.fits(parts.data_forms.len)) return error.InvalidDataText;
        next += forms;
    }
    if (next != parts.data_forms.len) return error.InvalidDataText;
}

fn check_item_names(pack: *const Pack) Fault!void {
    const parts = &pack.parts;
    const declarations = pack.linked.tree.declarations;
    var least: u32 = 0;
    for (parts.item_names) |item| {
        if (item.declaration >= declarations.len) return error.InvalidItemName;
        if (item.declaration < least) return error.InvalidItemName;
        if (declarations[item.declaration].kind != .item) return error.InvalidItemName;
        if (item.language >= parts.languages.len) return error.InvalidItemName;
        if (!is_text(pack, item.name)) return error.InvalidItemName;
        least = item.declaration + 1;
    }
    assert(least <= declarations.len);
}
