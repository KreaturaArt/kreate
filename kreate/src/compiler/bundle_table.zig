//! A bundle's header and its table of entries (docs/bundle_format.md, format version 1): the
//! records as the file has them, what `bundle.write` writes before the entries, and the
//! checks that a load makes before it reads one.
//!
//! The table is checked for both kinds of bundle, a story's and a mod's.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const image_layout = @import("image_layout.zig");
const unit_tables = @import("unit_tables.zig");

const limits = core.limits;
const Code = core.languages.Code;
const Range = unit_tables.Range;
const padding_of = image_layout.padding_of;

pub const magic = "KREATEBN";
/// Goes up with every change to the header, an entry or what a bundle holds. An image that
/// changes has a version of its own. 1: the first.
pub const format_version: u32 = 1;
pub const entries_max = limits.bundle_entries_max;
/// A pack for each language but the source, in a story's bundle and in a mod's.
pub const packs_max = limits.languages_max - 1;

/// The header's and the table's faults, in the order they are checked.
pub const Fault = error{
    /// Not a bundle: too short for a header, or another magic.
    NotABundle,
    UnsupportedEndianness,
    UnsupportedFormatVersion,
    /// A mod's bundle where a story's is asked for, or the other way round.
    WrongBundleKind,
    /// The file is shorter than its header says, or longer.
    BundleTruncated,
    /// The hash isn't that of the bytes after the header.
    BundleDamaged,
    /// An entry of an unknown kind or coding, or one that this kind of bundle hasn't there; a
    /// language unknown, there twice, or not the story's next; a name of what has none, out of
    /// order or out of range; a place that isn't right after the entry before; a size past its
    /// limit; or too few or too many entries.
    InvalidEntry,
    /// Padding isn't zero: a bundle has one form only.
    InvalidPadding,
};

/// Where a fault is.
pub const Diagnostic = struct {
    /// The entry's place in the table: the fault is the image's own, or the table's of this
    /// entry. Null for the bundle as a whole.
    entry: ?u32 = null,
};

pub const Kind = enum(u32) { story = 0, mod = 1 };

pub const EntryKind = enum(u32) {
    linked_story = 0,
    language_pack = 1,
    tool_file = 2,
    data_pack = 3,
};

pub const Coding = enum(u32) { stored = 0, deflate = 1 };

/// The most bytes that one byte of raw deflate unpacks to: 4 matches, each of 2 bits and 258
/// bytes long. So a small bundle can't ask for much memory.
pub const deflate_ratio_max = 4 * 258;

pub const Header = extern struct {
    magic: [8]u8,
    format_version: u32,
    endianness: u32,
    kind: u32,
    entries_count: u32,
    bundle_bytes: u64,
    /// Wyhash, seed 0, over every byte after the header.
    hash: u64,
};

pub const Entry = extern struct {
    kind: u32,
    coding: u32,
    /// Zeros for what has no language.
    language: Code,
    /// A tool file's path, in the names.
    name: Range,
    /// From the start of the file.
    offset: u32,
    stored_bytes: u32,
    /// Once unpacked.
    bytes: u32,

    pub const no_language: Code = .{ .bytes = @splat(0) };

    pub fn kind_of(entry: *const Entry) EntryKind {
        assert(entry.kind <= @backingInt(EntryKind.data_pack));
        return @fromBackingInt(entry.kind);
    }

    pub fn is_deflated(entry: *const Entry) bool {
        assert(entry.coding <= @backingInt(Coding.deflate));
        return entry.coding == @backingInt(Coding.deflate);
    }
};

/// The records' fields, in order: changing one changes the format, and `format_version`.
const record_layouts = .{
    .{ Header, 40, .{
        .{ "magic", 0 },          .{ "format_version", 8 }, .{ "endianness", 12 }, .{ "kind", 16 },
        .{ "entries_count", 20 }, .{ "bundle_bytes", 24 },  .{ "hash", 32 },
    } },
    .{ Entry, 40, .{
        .{ "kind", 0 },    .{ "coding", 4 },        .{ "language", 8 }, .{ "name", 20 },
        .{ "offset", 28 }, .{ "stored_bytes", 32 }, .{ "bytes", 36 },
    } },
};

comptime {
    for (record_layouts) |record| {
        const Record = record[0];
        assert(std.meta.hasUniqueRepresentation(Record));
        assert(@sizeOf(Record) == record[1]);
        assert(@sizeOf(Record) % image_layout.section_alignment == 0);
        assert(std.meta.fieldNames(Record).len == record[2].len);
        for (record[2], std.meta.fieldNames(Record)) |field, name| {
            assert(std.mem.eql(u8, field[0], name));
            assert(@offsetOf(Record, name) == field[1]);
        }
    }
}

/// Where the names start in a bundle of `count` entries.
pub fn names_start(count: u32) u32 {
    assert(count > 0 and count <= entries_max);
    return @sizeOf(Header) + count * @sizeOf(Entry);
}

/// A bundle's entries, checked, and its bytes.
pub const Table = struct {
    bytes: []const u8,
    count: u32,
    records: [entries_max]Entry,

    pub fn entries(table: *const Table) []const Entry {
        assert(table.count > 0);
        return table.records[0..table.count];
    }

    /// How many entries are of `kind`.
    pub fn count_of(table: *const Table, kind: EntryKind) u32 {
        var count: u32 = 0;
        for (table.entries()) |*entry| count += @intFromBool(entry.kind_of() == kind);
        assert(count <= table.count);
        return count;
    }

    /// A tool file's path.
    pub fn name_of(table: *const Table, entry: *const Entry) []const u8 {
        assert(entry.kind_of() == .tool_file);
        const start = names_start(table.count) + entry.name.start;
        return table.bytes[start..][0..entry.name.count];
    }

    /// An entry's bytes as the file has them.
    pub fn stored_of(table: *const Table, entry: *const Entry) []const u8 {
        assert(entry.offset >= names_start(table.count));
        return table.bytes[entry.offset..][0..entry.stored_bytes];
    }
};

/// The table of the bundle `bytes`, which is one of `kind`. Nothing is trusted. A fault of an
/// entry names it in `diagnostic`.
pub fn read(bytes: []const u8, kind: Kind, diagnostic: *Diagnostic) Fault!Table {
    diagnostic.entry = null;
    const header = try read_header(bytes, kind);
    const count = header.entries_count;
    if (count == 0 or count > entries_max) return error.InvalidEntry;
    if (bytes.len < names_start(count)) return error.InvalidEntry;
    var table: Table = .{ .bytes = bytes, .count = count, .records = undefined };
    const records = table.records[0..count];
    @memcpy(std.mem.sliceAsBytes(records), bytes[@sizeOf(Header)..names_start(count)]);
    const names_bytes = try check_entries(&table, kind, diagnostic);
    try check_payload(&table, names_bytes, diagnostic);
    assert(diagnostic.entry == null);
    return table;
}

fn read_header(bytes: []const u8, kind: Kind) Fault!Header {
    if (bytes.len < @sizeOf(Header)) return error.NotABundle;
    var header: Header = undefined;
    @memcpy(std.mem.asBytes(&header), bytes[0..@sizeOf(Header)]);
    if (!std.mem.eql(u8, &header.magic, magic)) return error.NotABundle;
    if (header.endianness != image_layout.endianness_word) return error.UnsupportedEndianness;
    if (header.format_version != format_version) return error.UnsupportedFormatVersion;
    if (header.kind != @backingInt(kind)) return error.WrongBundleKind;
    if (header.bundle_bytes != bytes.len) return error.BundleTruncated;
    const hash = std.hash.Wyhash.hash(0, bytes[@sizeOf(Header)..]);
    if (header.hash != hash) return error.BundleDamaged;
    return header;
}

/// What each entry is, its language, its name and its size. Gives the names' length.
fn check_entries(table: *const Table, kind: Kind, diagnostic: *Diagnostic) Fault!u32 {
    var names_bytes: u32 = 0;
    var packs: u32 = 0;
    for (table.entries(), 0..) |*entry, index| {
        diagnostic.entry = @intCast(index);
        if (!is_in_place(table, kind, @intCast(index))) return error.InvalidEntry;
        const entry_kind = entry.kind_of();
        switch (entry_kind) {
            .language_pack, .data_pack => {
                packs += 1;
                if (packs > packs_max) return error.InvalidEntry;
                if (!entry.language.is_valid()) return error.InvalidEntry;
                for (table.entries()[0..index]) |*before| {
                    if (std.meta.eql(before.language, entry.language)) return error.InvalidEntry;
                }
            },
            .linked_story, .tool_file => {
                const no_language = Entry.no_language;
                if (!std.meta.eql(entry.language, no_language)) return error.InvalidEntry;
            },
        }
        if (entry_kind == .tool_file) {
            try check_name(table, @intCast(index), names_bytes);
            names_bytes += entry.name.count;
        } else if (!std.meta.eql(entry.name, Range.empty)) return error.InvalidEntry;
        if (!has_coding(entry)) return error.InvalidEntry;
        if (entry.bytes > bytes_max_of(entry_kind)) return error.InvalidEntry;
    }
    diagnostic.entry = null;
    return names_bytes;
}

/// Whether the entry's coding is known and its two lengths may be that coding's: one that
/// deflate doesn't make smaller is stored.
fn has_coding(entry: *const Entry) bool {
    if (entry.coding == @backingInt(Coding.stored)) return entry.stored_bytes == entry.bytes;
    if (entry.coding != @backingInt(Coding.deflate)) return false;
    if (entry.stored_bytes >= entry.bytes) return false;
    return entry.bytes <= @as(u64, entry.stored_bytes) * deflate_ratio_max;
}

/// The longest that an entry of `kind` may be, unpacked.
pub fn bytes_max_of(kind: EntryKind) u32 {
    return switch (kind) {
        .linked_story, .language_pack, .data_pack => limits.bundle_entry_bytes_max,
        .tool_file => limits.data_file_bytes_max,
    };
}

/// Whether the entry at `index` is of a kind that a bundle of `kind` has there: a story's has
/// its linked story, its packs, then its tool files; a mod's has data packs alone.
fn is_in_place(table: *const Table, kind: Kind, index: u32) bool {
    assert(index < table.count);
    const own = table.records[index].kind;
    return switch (kind) {
        .mod => own == @backingInt(EntryKind.data_pack),
        .story => if (index == 0)
            own == @backingInt(EntryKind.linked_story)
        else if (own == @backingInt(EntryKind.language_pack))
            table.records[index - 1].kind != @backingInt(EntryKind.tool_file)
        else
            own == @backingInt(EntryKind.tool_file),
    };
}

/// The name of the tool file at `index` is the next of the names, and sorts after the one
/// before.
fn check_name(table: *const Table, index: u32, names_bytes: u32) Fault!void {
    const entry = &table.records[index];
    assert(index > 0);
    if (entry.name.count == 0 or entry.name.start != names_bytes) return error.InvalidEntry;
    if (!entry.name.fits(table.bytes.len - names_start(table.count))) return error.InvalidEntry;
    const before = &table.records[index - 1];
    if (before.kind_of() != .tool_file) return;
    const order = std.mem.order(u8, table.name_of(before), table.name_of(entry));
    if (order != .lt) return error.InvalidEntry;
}

/// The names, then the entries, cover the rest of the file, each after the one before.
fn check_payload(table: *const Table, names_bytes: u32, diagnostic: *Diagnostic) Fault!void {
    const bytes = table.bytes;
    var at = try skip_padding(bytes, names_start(table.count) + @as(u64, names_bytes));
    for (table.entries(), 0..) |*entry, index| {
        diagnostic.entry = @intCast(index);
        if (entry.offset != at) return error.InvalidEntry;
        const end = at + entry.stored_bytes;
        if (end > bytes.len or end > limits.bundle_bytes_max) return error.InvalidEntry;
        at = try skip_padding(bytes, end);
    }
    diagnostic.entry = null;
    if (at != bytes.len) return error.InvalidEntry;
}

/// Where what follows the padding after `end` starts.
fn skip_padding(bytes: []const u8, end: u64) Fault!u64 {
    assert(end <= bytes.len);
    const next = end + padding_of(end);
    if (next > bytes.len) return error.InvalidPadding;
    if (!std.mem.allEqual(u8, bytes[@intCast(end)..@intCast(next)], 0)) {
        return error.InvalidPadding;
    }
    return next;
}
