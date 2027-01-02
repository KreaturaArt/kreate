//! A data pack (spec §3.6.9, docs/data_pack_format.md): the translations, in one language, of
//! the texts that a mod's data files have of their own. `kreate build --mod` writes it, and a
//! host loads it beside the files that it puts in the place of the story's with `set_data`.
//!
//! It names a data file by its path in the story and a hash of its bytes, and a text by the
//! node of its value, so it belongs to those files and to no build of the story: a mod goes on
//! when the game is updated. `load` trusts nothing, as mods come from anywhere, and what a text
//! is in its file is checked when the pack is given to the story (`check_file`).

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const image_layout = @import("image_layout.zig");
const memory_carver = @import("memory_carver.zig");
const story_data = @import("story_data.zig");
const unit_tables = @import("unit_tables.zig");

const limits = core.limits;
const Carver = memory_carver.Carver;
const Code = core.languages.Code;
const Language = core.languages.Language;
const Range = unit_tables.Range;

pub const magic = "KREATEDP";
/// Goes up with every change to the header, a section or a record. 1: the first.
pub const format_version: u32 = 1;

pub const Fault = error{
    /// Too short for a header, or another magic.
    NotADataPack,
    UnsupportedFormatVersion,
    UnsupportedEndianness,
    SectionLayoutMismatch,
    ImageTruncated,
    InvalidPadding,
    /// Not one language, or more files or strings than a mod holds.
    InvalidCount,
    /// Of a language kreate doesn't have.
    InvalidLanguage,
    /// A string that is empty, longer than a text value or not UTF-8, or bytes in none.
    InvalidStrings,
    /// A text of a file the pack hasn't, with the wrong number of forms, or out of order.
    InvalidDataText,
};

/// What `check_file` finds.
pub const FileFault = error{
    /// The pack is of other files, or of other bytes of this one.
    PackOfAnotherFile,
    /// A text at what is none in the file.
    InvalidDataText,
};

/// The translation of the text at `node` of the pack's file `file`: its forms, one for a text
/// or a text template and the language's for a plural, are the strings of `forms`.
pub const Text = extern struct { file: u32, node: u32, forms: Range };

/// A pack's sections.
pub const Parts = struct {
    /// One.
    languages: []const Code,
    /// The hash of each file's bytes (`hash_of`). Its path is the string of the same place.
    files: []const u64,
    /// Sorted by file, then node; their forms follow one another after the paths.
    texts: []const Text,
    string_bytes: []const u8,
    /// One past each string's last byte.
    string_ends: []const u32,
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

comptime {
    assert(std.meta.hasUniqueRepresentation(Text));
    assert(@sizeOf(Text) == 16 and @offsetOf(Text, "node") == 4 and @offsetOf(Text, "forms") == 8);
}

/// What names a file's bytes in a pack.
pub fn hash_of(bytes: []const u8) u64 {
    return std.hash.Wyhash.hash(0, bytes);
}

fn counts_of(parts: *const Parts) [names.len]u32 {
    var counts: [names.len]u32 = undefined;
    inline for (names, &counts) |name, *count| count.* = @intCast(@field(parts, name).len);
    return counts;
}

/// The size in bytes of what `write` writes.
pub fn image_bytes(parts: *const Parts) u64 {
    const counts = counts_of(parts);
    return Layout.bytes_of(&counts);
}

/// Writes `parts` as an image. The same parts always give the same bytes.
pub fn write(parts: *const Parts, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(parts.languages.len == 1 and parts.files.len > 0);
    assert(parts.string_ends.len >= parts.files.len);
    const counts = counts_of(parts);
    try Layout.write_head(&counts, writer);
    inline for (names, 0..) |name, position| {
        try writer.writeAll(std.mem.sliceAsBytes(@field(parts, name)));
        try Layout.write_padding(&counts, position, writer);
    }
}

/// A data pack, loaded: it borrows the memory it was loaded into.
pub const DataPack = struct {
    parts: Parts,

    pub fn code(pack: *const DataPack) []const u8 {
        assert(pack.parts.languages.len == 1);
        return pack.parts.languages[0].text();
    }

    pub fn language(pack: *const DataPack) Language {
        // The load checked it.
        return Language.find(pack.code()) catch unreachable;
    }

    fn string(pack: *const DataPack, place: u32) []const u8 {
        const ends = pack.parts.string_ends;
        assert(place < ends.len);
        const start = if (place == 0) 0 else ends[place - 1];
        return pack.parts.string_bytes[start..ends[place]];
    }

    /// The place among the pack's files of the one at `path` in the story, or null.
    fn find_file(pack: *const DataPack, path: []const u8) ?u32 {
        return for (0..pack.parts.files.len) |place| {
            if (std.mem.eql(u8, pack.string(@intCast(place)), path)) break @intCast(place);
        } else null;
    }

    /// The translation of the text at `node` of the file at `path`, or null.
    pub fn find(pack: *const DataPack, path: []const u8, node: u32) ?*const Text {
        const file = pack.find_file(path) orelse return null;
        const texts = pack.parts.texts;
        const wanted: Text = .{ .file = file, .node = node, .forms = .empty };
        const place = std.sort.binarySearch(Text, texts, wanted, order) orelse return null;
        assert(texts[place].file == file and texts[place].node == node);
        return &texts[place];
    }

    /// Form `form` of `text`.
    pub fn form_of(pack: *const DataPack, text: *const Text, form: u32) []const u8 {
        assert(form < text.forms.count);
        return pack.string(text.forms.start + form);
    }

    /// Whether the pack is of `read`, which stands at `path` in the story, and each of its
    /// texts of that file has as many forms as what stands there.
    pub fn check_file(
        pack: *const DataPack,
        path: []const u8,
        read: *const story_data.Read,
    ) FileFault!void {
        const file = pack.find_file(path) orelse return error.PackOfAnotherFile;
        const document = &read.document;
        if (pack.parts.files[file] != hash_of(document.source)) return error.PackOfAnotherFile;
        for (pack.parts.texts) |*text| {
            if (text.file != file) continue;
            if (text.node >= document.nodes.len) return error.InvalidDataText;
            const forms: u32 = switch (document.node(text.node).tag) {
                .string, .string_escaped, .string_lines => 1,
                .array => pack.language().forms_count(),
                else => return error.InvalidDataText,
            };
            if (text.forms.count != forms) return error.InvalidDataText;
        }
    }
};

fn order(left: Text, right: Text) std.math.Order {
    const by_file = std.math.order(left.file, right.file);
    return if (by_file == .eq) std.math.order(left.node, right.node) else by_file;
}

const Buffers = buffers: {
    var types: [names.len]type = undefined;
    for (names, &types) |name, *Field| Field.* = []ElementOf(name);
    break :buffers @Struct(.auto, null, names, &types, &@splat(.{}));
};

fn carve(carver: *Carver, layout: *const Layout) Buffers {
    var buffers: Buffers = undefined;
    inline for (names, 0..) |name, position| {
        @field(buffers, name) = carver.take(ElementOf(name), layout.count_at(position));
    }
    return buffers;
}

fn layout_of(bytes: []const u8) Fault!Layout {
    return Layout.read(bytes) catch |fault| switch (fault) {
        error.WrongMagic => error.NotADataPack,
        else => |other| other,
    };
}

/// The bytes of memory `load` needs for the pack `bytes`.
pub fn load_memory_bytes(bytes: []const u8) Fault!u64 {
    const layout = try layout_of(bytes);
    return memory_bytes_of(&layout);
}

/// As `load_memory_bytes`, for a pack of `bytes` bytes that `reader` unpacks: it reads as far as
/// the counts.
pub fn load_needs(reader: *std.Io.Reader, bytes: u64) (Fault || std.Io.Reader.Error)!u64 {
    const layout = Layout.outline(reader, bytes, &.{}) catch |fault| return switch (fault) {
        error.WrongMagic => error.NotADataPack,
        else => |other| other,
    };
    return memory_bytes_of(&layout);
}

fn memory_bytes_of(layout: *const Layout) u64 {
    var carver: Carver = .counting_only;
    _ = carve(&carver, layout);
    return carver.used;
}

/// Loads a data pack, read from anywhere, into `memory`, `load_memory_bytes(bytes)` long. What
/// isn't one is a named fault. The pack borrows `memory`, not `bytes`.
pub fn load(
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
) Fault!DataPack {
    const layout = try layout_of(bytes);
    assert(memory.len >= try load_memory_bytes(bytes));
    var carver: Carver = .init(memory);
    const buffers = carve(&carver, &layout);
    var parts: Parts = undefined;
    inline for (names, 0..) |name, position| {
        const buffer = @field(buffers, name);
        layout.copy_at(position, ElementOf(name), buffer);
        @field(parts, name) = buffer;
    }
    if (parts.languages.len != 1) return error.InvalidCount;
    if (parts.files.len == 0 or parts.files.len > limits.files_per_story_max) {
        return error.InvalidCount;
    }
    if (parts.string_ends.len < parts.files.len) return error.InvalidCount;
    if (!parts.languages[0].is_valid()) return error.InvalidLanguage;
    try check_strings(&parts);
    try check_texts(&parts);
    return .{ .parts = parts };
}

fn check_strings(parts: *const Parts) Fault!void {
    const bytes = parts.string_bytes;
    var start: u32 = 0;
    for (parts.string_ends) |end| {
        if (end <= start or end > bytes.len) return error.InvalidStrings;
        if (end - start > limits.text_value_bytes_max) return error.InvalidStrings;
        if (!std.unicode.utf8ValidateSlice(bytes[start..end])) return error.InvalidStrings;
        start = end;
    }
    if (start != bytes.len) return error.InvalidStrings;
}

fn check_texts(parts: *const Parts) Fault!void {
    // Found by `is_valid`.
    const language = Language.find(parts.languages[0].text()) catch unreachable;
    const forms_max = language.forms_count();
    var next: u32 = @intCast(parts.files.len);
    for (parts.texts, 0..) |text, index| {
        if (text.file >= parts.files.len) return error.InvalidDataText;
        if (index > 0 and order(parts.texts[index - 1], text) != .lt) return error.InvalidDataText;
        if (text.forms.count != 1 and text.forms.count != forms_max) return error.InvalidDataText;
        if (text.forms.start != next) return error.InvalidDataText;
        if (!text.forms.fits(parts.string_ends.len)) return error.InvalidDataText;
        next += text.forms.count;
    }
    if (next != parts.string_ends.len) return error.InvalidDataText;
}
