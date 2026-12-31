//! A unit as bytes, after inkz `src/core/program_image.zig`: what the Godot importer stores
//! per file. A unit holds only indices into its own sections, so its sections are the whole
//! unit, and loading is copying and checking, without parsing.
//!
//! Layout, all little-endian:
//! - the header: `magic`, `format_version`, an endianness word, the unit's scalars and
//!   `sections_count`;
//! - the section table: for each section, its element size in bytes and its element count;
//! - the sections, in table order, each padded with zeros to a multiple of 8 bytes: the
//!   strings, positions, diagnostics, declarations and references (`Section`), then the
//!   structure tables in `unit_tables.Table` order.
//!
//! A reader takes only its own `format_version`: a unit is rebuilt from its file, never
//! converted. `load` trusts nothing and names what is wrong (`Fault`); `load_trusted` is for
//! images this build wrote itself.

const std = @import("std");
const assert = std.debug.assert;
const builtin = @import("builtin");
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_strings = @import("unit_strings.zig");
const unit_tables = @import("unit_tables.zig");
const unit_image_tables = @import("unit_image_tables.zig");
const Unit = unit_module.Unit;
const Position = unit_module.Position;
const UnitLengths = unit_module.UnitLengths;
const Buffers = unit_module.Buffers;

pub const magic = "KREATEUN";
/// Goes up with every change to the header, a section or a record. 1: strings, positions.
/// 2: diagnostics. 3: declarations. 4: the name diagnostics' codes. 5: references. 6: the
/// built-in diagnostics' codes. 7: the self-name diagnostics' codes. 8: placement. 9: limits.
/// 10: the structure tables, with variables, enums and items. 11: functions, arms, routines.
/// 12: cues, options, asks, offers, conditions. 13: areas, characters, actors, answers, story
/// tags. 14: code; true and false are literals. 15: messages, their pieces and notes.
/// 16: rows. 17: story notes. 18: a function's `inputs` flag, the `branch_use` form, and the
/// details of an item argument and a typed parameter. 19: variation sites, a piece's site and
/// `vary`. 20: an unnamed option's title source, a variation site's holder. 22: a message's
/// owner. 23: a parameter's range.
pub const format_version: u32 = 23;
const endianness_word: u32 = 0x0102_0304;
/// Where each section starts in an image, and so where an image to view must start.
pub const section_alignment = 8;

pub const Fault = unit_image_tables.Fault || error{
    /// Not a unit image: too short for a header, or another magic.
    NotAUnitImage,
    UnsupportedFormatVersion,
    UnsupportedEndianness,
    /// A section count or element size differs from this build's.
    SectionLayoutMismatch,
    /// The image is shorter than its sections say, or longer.
    ImageTruncated,
    /// Padding isn't zero: an image has one form only, so writing a loaded unit gives its
    /// image back.
    InvalidPadding,
    /// A source size over the file limit, or a section longer than such a source can need.
    InvalidSize,
    /// String ends out of order or past the bytes, bytes that aren't UTF-8, or a duplicate.
    InvalidStrings,
    /// The path is no string of the table, empty, or too long.
    InvalidPath,
    /// A position that can't stand in a source of the unit's size.
    InvalidPosition,
    /// An unknown code, a position or message out of range, diagnostics out of source
    /// order, or a dropped count without a full section.
    InvalidDiagnostic,
    /// An unknown kind, a name or position out of range, or a scope that isn't before it or
    /// can't hold its kind.
    InvalidDeclaration,
    /// An unknown form, a path out of order or out of range, a scope that is no lookup scope,
    /// a detail its form doesn't allow, or a position out of range.
    InvalidReference,
};

const Header = extern struct {
    magic: [8]u8,
    format_version: u32,
    endianness: u32,
    source_hash: u64,
    source_bytes: u32,
    path: u32,
    sections_count: u32,
    diagnostics_dropped: u32,
};

const SectionEntry = extern struct { element_bytes: u32, count: u32 };

/// Every section, in image order.
const Section = enum {
    string_bytes,
    string_ends,
    positions,
    diagnostics,
    declarations,
    references,
    reference_names,

    fn Element(comptime section: Section) type {
        return switch (section) {
            .string_bytes => u8,
            .string_ends => u32,
            .positions => Position,
            .diagnostics => unit_module.Diagnostic,
            .declarations => unit_module.Declaration,
            .references => unit_module.Reference,
            .reference_names => unit_module.StringId,
        };
    }
};

const base_sections_count = @typeInfo(Section).@"enum".field_names.len;
const sections_count = base_sections_count + unit_tables.tables.len;

/// Each section's element type, in image order.
const element_types: [sections_count]type = types: {
    var types: [sections_count]type = undefined;
    for (std.enums.values(Section), 0..) |section, index| types[index] = section.Element();
    for (unit_tables.tables, base_sections_count..) |table, index| {
        types[index] = table.Element();
    }
    break :types types;
};

const element_sizes: [sections_count]u32 = sizes: {
    var sizes: [sections_count]u32 = undefined;
    for (element_types, &sizes) |Element, *size| size.* = @sizeOf(Element);
    break :sizes sizes;
};

comptime {
    assert(@sizeOf(Header) == 40);
    assert(@offsetOf(Header, "source_hash") == 16);
    assert(@sizeOf(SectionEntry) == 8);
    // Elements are copied as bytes, so they must have no padding, and a record's field order
    // must be fixed: an auto-layout struct may be reordered by any build.
    for (element_types) |Element| {
        assert(std.meta.hasUniqueRepresentation(Element));
        switch (@typeInfo(Element)) {
            .int, .@"enum" => {},
            .@"struct" => |info| assert(info.layout == .@"extern"),
            else => unreachable,
        }
    }
}

/// Each record's fields, in order, with their byte offsets. Changing one changes the format,
/// and `format_version`.
const record_layouts = .{
    .{ Position, 12, .{ .{ "offset", 0 }, .{ "line", 4 }, .{ "column", 8 } } },
    .{ unit_module.Diagnostic, 12, .{ .{ "code", 0 }, .{ "position", 4 }, .{ "message", 8 } } },
    .{ unit_module.Declaration, 28, .{
        .{ "kind", 0 },
        .{ "name", 4 },
        .{ "scope", 8 },
        .{ "position", 12 },
        .{ "parameter_word", 16 },
        .{ "range", 20 },
    } },
    .{ unit_module.Reference, 24, .{
        .{ "form", 0 },
        .{ "names_start", 4 },
        .{ "names_count", 8 },
        .{ "scope", 12 },
        .{ "detail", 16 },
        .{ "position", 20 },
    } },
    .{ unit_tables.Range, 8, .{ .{ "start", 0 }, .{ "count", 4 } } },
    .{ unit_tables.CodeRange, 8, .{ .{ "start", 0 }, .{ "count", 4 } } },
    .{ unit_tables.Variable, 12, .{ .{ "declaration", 0 }, .{ "value", 4 } } },
    .{ unit_tables.Enum, 12, .{ .{ "declaration", 0 }, .{ "items", 4 } } },
    .{ unit_tables.Item, 8, .{ .{ "declaration", 0 }, .{ "value", 4 } } },
    .{ unit_tables.Function, 28, .{
        .{ "declaration", 0 },
        .{ "flags", 4 },
        .{ "parameters_count", 8 },
        .{ "value", 12 },
        .{ "arms", 20 },
    } },
    .{ unit_tables.Arm, 20, .{ .{ "position", 0 }, .{ "condition", 4 }, .{ "value", 12 } } },
    .{ unit_tables.Cue, 32, .{
        .{ "declaration", 0 },
        .{ "flags", 4 },
        .{ "conditions", 8 },
        .{ "rows", 16 },
        .{ "offers", 24 },
    } },
    .{ unit_tables.Option, 44, .{
        .{ "declaration", 0 },
        .{ "position", 4 },
        .{ "flags", 8 },
        .{ "title", 12 },
        .{ "title_source", 16 },
        .{ "conditions", 20 },
        .{ "refusal", 28 },
        .{ "rows", 36 },
    } },
    .{ unit_tables.Ask, 12, .{ .{ "position", 0 }, .{ "offers", 4 } } },
    .{ unit_tables.Offer, 8, .{ .{ "kind", 0 }, .{ "index", 4 } } },
    .{ unit_tables.Condition, 16, .{ .{ "position", 0 }, .{ "kind", 4 }, .{ "code", 8 } } },
    .{ unit_tables.Area, 24, .{
        .{ "declaration", 0 },
        .{ "flags", 4 },
        .{ "variables", 8 },
        .{ "cues", 16 },
    } },
    .{ unit_tables.Character, 36, .{
        .{ "declaration", 0 },
        .{ "name", 4 },
        .{ "actor", 8 },
        .{ "variables", 12 },
        .{ "answers", 20 },
        .{ "cues", 28 },
    } },
    .{ unit_tables.Actor, 12, .{ .{ "declaration", 0 }, .{ "handle", 4 }, .{ "character", 8 } } },
    .{ unit_tables.Answer, 24, .{
        .{ "declaration", 0 },
        .{ "event", 4 },
        .{ "key", 8 },
        .{ "key_item", 12 },
        .{ "areas", 16 },
    } },
    .{ unit_tables.StoryTag, 8, .{ .{ "position", 0 }, .{ "message", 4 } } },
    .{ unit_tables.StoryNote, 8, .{ .{ "position", 0 }, .{ "text", 4 } } },
    .{ unit_tables.Message, 44, .{
        .{ "kind", 0 },
        .{ "position", 4 },
        .{ "speaker", 8 },
        .{ "tone", 12 },
        .{ "pieces", 16 },
        .{ "tags", 24 },
        .{ "notes", 32 },
        .{ "owner", 40 },
    } },
    .{ unit_tables.MessagePiece, 24, .{
        .{ "kind", 0 },
        .{ "text", 4 },
        .{ "code", 8 },
        .{ "builtin", 16 },
        .{ "site", 20 },
    } },
    .{ unit_tables.VariationSite, 12, .{
        .{ "builtin", 0 },
        .{ "choices", 4 },
        .{ "holder", 8 },
    } },
    .{ unit_tables.Routine, 20, .{
        .{ "declaration", 0 },
        .{ "flags", 4 },
        .{ "parameters_count", 8 },
        .{ "body", 12 },
    } },
};

comptime {
    @setEvalBranchQuota(4000);
    for (record_layouts) |record| {
        const Record = record[0];
        assert(@sizeOf(Record) == record[1]);
        assert(std.meta.fieldNames(Record).len == record[2].len);
        for (record[2], std.meta.fieldNames(Record)) |field, name| {
            assert(std.mem.eql(u8, field[0], name));
            assert(@offsetOf(Record, field[0]) == field[1]);
        }
    }
}

/// Each section's bytes, in image order.
fn sections_bytes(unit: *const Unit) [sections_count][]const u8 {
    var result: [sections_count][]const u8 = undefined;
    inline for (comptime std.enums.values(Section), 0..) |section, index| {
        const items: []const section.Element() = switch (section) {
            .string_bytes => unit.strings.bytes,
            .string_ends => unit.strings.ends,
            .positions => unit.positions,
            .diagnostics => unit.diagnostics,
            .declarations => unit.declarations,
            .references => unit.references,
            .reference_names => unit.reference_names,
        };
        result[index] = std.mem.sliceAsBytes(items);
    }
    inline for (unit_tables.tables, base_sections_count..) |table, index| {
        result[index] = std.mem.sliceAsBytes(@field(unit.tables, @tagName(table)));
    }
    return result;
}

fn padding_of(length: usize) usize {
    return std.mem.alignForward(usize, length, section_alignment) - length;
}

/// Writes `unit` as an image. The same unit always gives the same bytes.
pub fn write(unit: *const Unit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    comptime assert(builtin.cpu.arch.endian() == .little);
    assert(unit.path.to_int() < unit.strings.count());
    const header: Header = .{
        .magic = magic.*,
        .format_version = format_version,
        .endianness = endianness_word,
        .source_hash = unit.source_hash,
        .source_bytes = unit.source_bytes,
        .path = unit.path.to_int(),
        .sections_count = sections_count,
        .diagnostics_dropped = unit.diagnostics_dropped,
    };
    try writer.writeAll(std.mem.asBytes(&header));
    const sections = sections_bytes(unit);
    for (sections, element_sizes) |bytes, element_bytes| {
        assert(bytes.len % element_bytes == 0);
        const entry: SectionEntry = .{
            .element_bytes = element_bytes,
            .count = @intCast(bytes.len / element_bytes),
        };
        try writer.writeAll(std.mem.asBytes(&entry));
    }
    const zeros: [section_alignment]u8 = @splat(0);
    for (sections) |bytes| {
        try writer.writeAll(bytes);
        try writer.writeAll(zeros[0..padding_of(bytes.len)]);
    }
}

/// The image's size in bytes, as `write` writes it.
pub fn image_bytes(unit: *const Unit) u64 {
    var total: u64 = @sizeOf(Header) + sections_count * @sizeOf(SectionEntry);
    for (sections_bytes(unit)) |bytes| total += bytes.len + padding_of(bytes.len);
    assert(total % section_alignment == 0);
    return total;
}

/// Where each section's bytes are in an image, once its header and table were checked.
const Layout = struct {
    header: Header,
    sections: [sections_count][]const u8,

    fn of(bytes: []const u8) Fault!Layout {
        var layout: Layout = .{ .header = try read_header(bytes), .sections = undefined };
        const table_end = @sizeOf(Header) + sections_count * @sizeOf(SectionEntry);
        if (bytes.len < table_end) return error.ImageTruncated;
        var at: u64 = table_end;
        for (element_sizes, 0..) |element_bytes, position| {
            var entry: SectionEntry = undefined;
            const entry_at = @sizeOf(Header) + position * @sizeOf(SectionEntry);
            @memcpy(std.mem.asBytes(&entry), bytes[entry_at..][0..@sizeOf(SectionEntry)]);
            if (entry.element_bytes != element_bytes) return error.SectionLayoutMismatch;
            const length = @as(u64, entry.count) * entry.element_bytes;
            if (at + length > bytes.len) return error.ImageTruncated;
            layout.sections[position] = bytes[@intCast(at)..][0..@intCast(length)];
            at += length;
            const padding = padding_of(@intCast(length));
            if (at + padding > bytes.len) return error.ImageTruncated;
            for (bytes[@intCast(at)..][0..padding]) |byte| {
                if (byte != 0) return error.InvalidPadding;
            }
            at += padding;
        }
        if (at != bytes.len) return error.ImageTruncated;
        return layout;
    }

    fn count(layout: *const Layout, comptime section: Section) u32 {
        return layout.count_at(@backingInt(section));
    }

    fn count_at(layout: *const Layout, position: u32) u32 {
        const bytes = layout.sections[position];
        assert(bytes.len % element_sizes[position] == 0);
        return @intCast(bytes.len / element_sizes[position]);
    }

    /// Copies a section into `items`, which must hold it: sections may sit at any alignment
    /// in the caller's bytes, so they are copied as bytes.
    fn copy(
        layout: *const Layout,
        comptime section: Section,
        items: []section.Element(),
    ) []section.Element() {
        return layout.copy_at(@backingInt(section), section.Element(), items);
    }

    fn copy_at(
        layout: *const Layout,
        comptime position: u32,
        comptime Element: type,
        items: []Element,
    ) []Element {
        comptime assert(element_types[position] == Element);
        const bytes = layout.sections[position];
        const length = layout.count_at(position);
        assert(length <= items.len);
        @memcpy(std.mem.sliceAsBytes(items[0..length]), bytes);
        return items[0..length];
    }

    /// A section's elements, in place: the image's start and each section are aligned.
    fn view(layout: *const Layout, comptime section: Section) []const section.Element() {
        return layout.view_at(@backingInt(section), section.Element());
    }

    fn view_at(
        layout: *const Layout,
        comptime position: u32,
        comptime Element: type,
    ) []const Element {
        comptime assert(element_types[position] == Element);
        comptime assert(@alignOf(Element) <= section_alignment);
        const bytes: []align(@alignOf(Element)) const u8 = @alignCast(layout.sections[position]);
        const result = std.mem.bytesAsSlice(Element, bytes);
        assert(result.len == layout.count_at(position));
        return result;
    }

    /// Copies the tables into `buffers`, each no longer than `lengths` allows.
    fn copy_tables(
        layout: *const Layout,
        buffers: *const unit_tables.Buffers,
        lengths: unit_tables.Lengths,
    ) Fault!unit_tables.Tables {
        var result: unit_tables.Tables = undefined;
        inline for (unit_tables.tables, base_sections_count..) |table, position| {
            if (layout.count_at(position) > lengths.get(table)) return error.InvalidSize;
            const buffer = @field(buffers, @tagName(table));
            @field(result, @tagName(table)) = layout.copy_at(position, table.Element(), buffer);
        }
        return result;
    }
};

fn read_header(bytes: []const u8) Fault!Header {
    if (bytes.len < @sizeOf(Header)) return error.NotAUnitImage;
    var header: Header = undefined;
    @memcpy(std.mem.asBytes(&header), bytes[0..@sizeOf(Header)]);
    if (!std.mem.eql(u8, &header.magic, magic)) return error.NotAUnitImage;
    if (header.endianness != endianness_word) return error.UnsupportedEndianness;
    if (header.format_version != format_version) return error.UnsupportedFormatVersion;
    if (header.sections_count != sections_count) return error.SectionLayoutMismatch;
    return header;
}

/// The most image bytes per source byte that a unit without diagnostics measured, rounded
/// up: `#a` repeated, each a story tag with its message, its piece and positions, at 33.3
/// (unit_buffers_test.zig).
pub const image_bytes_per_source_byte_densest = 34;

/// How long the image of a unit without diagnostics may be, for a source of `source_bytes`
/// bytes: twice the densest input measured, as `UnitLengths`, besides the header, the
/// section table, the path and the padding. Diagnostics' messages can make an image longer.
pub fn image_bytes_max(source_bytes: u32) u64 {
    assert(source_bytes <= limits.file_bytes_max);
    const fixed = @sizeOf(Header) + sections_count * (@sizeOf(SectionEntry) + section_alignment) +
        unit_module.path_bytes_max + UnitLengths.base;
    const bytes = fixed + 2 * image_bytes_per_source_byte_densest * @as(u64, source_bytes);
    const result = std.mem.alignForward(u64, bytes, section_alignment);
    assert(result >= bytes and result % section_alignment == 0);
    return result;
}

/// The size of the source an image was built from, so a caller sizes its buffers
/// (`UnitLengths.of`) before `load`.
pub fn source_bytes_of(bytes: []const u8) Fault!u32 {
    const header = try read_header(bytes);
    if (header.source_bytes > limits.file_bytes_max) return error.InvalidSize;
    return header.source_bytes;
}

/// Loads a unit from an image into `buffers`, which hold `UnitLengths.of` its source size.
/// Everything is checked; the unit's slices point into `buffers`.
pub fn load(bytes: []const u8, buffers: Buffers) Fault!Unit {
    const layout = try Layout.of(bytes);
    const unit = try copy_sections(&layout, buffers);
    try check_strings(unit.strings, buffers);
    try check_path(&unit);
    for (unit.positions) |position| {
        if (!position.fits(unit.source_bytes)) return error.InvalidPosition;
    }
    try check_diagnostics(&unit);
    try check_declarations(&unit);
    try check_references(&unit);
    try unit_image_tables.check(&unit);
    return unit;
}

/// Loads an image this build wrote itself: the header and section table are checked as
/// `load` checks them, the contents are trusted. Safe builds still check them and panic on
/// a bad one. Use `load` for anything read from outside the build.
pub fn load_trusted(bytes: []const u8, buffers: Buffers) Fault!Unit {
    const layout = try Layout.of(bytes);
    const unit = try copy_sections(&layout, buffers);
    if (std.debug.runtime_safety) {
        check_strings(unit.strings, buffers) catch @panic("a trusted unit image is bad");
        check_path(&unit) catch @panic("a trusted unit image is bad");
        check_diagnostics(&unit) catch @panic("a trusted unit image is bad");
        check_declarations(&unit) catch @panic("a trusted unit image is bad");
        check_references(&unit) catch @panic("a trusted unit image is bad");
        unit_image_tables.check(&unit) catch @panic("a trusted unit image is bad");
    }
    return unit;
}

/// A unit over an image this build wrote, without a copy: its slices point into `bytes`,
/// whose start the sections' alignment needs. Safe builds check it as `load_trusted` does,
/// but for the strings' uniqueness, which needs a table.
pub fn view_trusted(bytes: []align(section_alignment) const u8) Fault!Unit {
    const unit = try view_sections(bytes);
    if (std.debug.runtime_safety) {
        check_string_ends(unit.strings) catch @panic("a trusted unit image is bad");
        check_path(&unit) catch @panic("a trusted unit image is bad");
        check_diagnostics(&unit) catch @panic("a trusted unit image is bad");
        check_declarations(&unit) catch @panic("a trusted unit image is bad");
        check_references(&unit) catch @panic("a trusted unit image is bad");
        unit_image_tables.check(&unit) catch @panic("a trusted unit image is bad");
    }
    return unit;
}

/// A unit over an image that `view_trusted` has already viewed: a link views each unit many
/// times, and its contents are checked once.
pub fn view_again(bytes: []align(section_alignment) const u8) Unit {
    return view_sections(bytes) catch unreachable;
}

/// A unit over an image whose header and section table are checked, and nothing else.
fn view_sections(bytes: []align(section_alignment) const u8) Fault!Unit {
    const layout = try Layout.of(bytes);
    const header = layout.header;
    if (header.source_bytes > limits.file_bytes_max) return error.InvalidSize;
    var unit: Unit = .{
        .path = @fromBackingInt(header.path),
        .source_hash = header.source_hash,
        .source_bytes = header.source_bytes,
        .strings = .{
            .bytes = layout.view(.string_bytes),
            .ends = layout.view(.string_ends),
        },
        .positions = layout.view(.positions),
        .diagnostics = layout.view(.diagnostics),
        .diagnostics_dropped = header.diagnostics_dropped,
        .declarations = layout.view(.declarations),
        .references = layout.view(.references),
        .reference_names = layout.view(.reference_names),
        .tables = undefined,
    };
    inline for (unit_tables.tables, base_sections_count..) |table, position| {
        @field(unit.tables, @tagName(table)) = layout.view_at(position, table.Element());
    }
    assert(unit.strings.ends.len >= 1);
    return unit;
}

fn copy_sections(layout: *const Layout, buffers: Buffers) Fault!Unit {
    const header = layout.header;
    if (header.source_bytes > limits.file_bytes_max) return error.InvalidSize;
    const lengths: UnitLengths = .of(header.source_bytes);
    assert(buffers.fit(lengths));
    if (layout.count(.string_bytes) > lengths.string_bytes) return error.InvalidSize;
    if (layout.count(.string_ends) > lengths.strings) return error.InvalidSize;
    if (layout.count(.positions) > lengths.positions) return error.InvalidSize;
    if (layout.count(.diagnostics) > unit_module.diagnostics_max) return error.InvalidSize;
    if (layout.count(.declarations) > lengths.declarations) return error.InvalidSize;
    if (layout.count(.references) > lengths.references) return error.InvalidSize;
    if (layout.count(.reference_names) > lengths.reference_names) return error.InvalidSize;
    return .{
        // Any word: `check_path` refuses `none` and anything past the strings.
        .path = @fromBackingInt(header.path),
        .source_hash = header.source_hash,
        .source_bytes = header.source_bytes,
        .strings = .{
            .bytes = layout.copy(.string_bytes, buffers.string_bytes),
            .ends = layout.copy(.string_ends, buffers.string_ends),
        },
        .positions = layout.copy(.positions, buffers.positions),
        .diagnostics = layout.copy(.diagnostics, buffers.diagnostics),
        .diagnostics_dropped = header.diagnostics_dropped,
        .declarations = layout.copy(.declarations, buffers.declarations),
        .references = layout.copy(.references, buffers.references),
        .reference_names = layout.copy(.reference_names, buffers.reference_names),
        .tables = try layout.copy_tables(&buffers.tables, lengths.tables),
    };
}

/// String 0 is empty, ends never decrease, the last is the byte count, the bytes are UTF-8,
/// and no string is there twice.
fn check_strings(strings: unit_module.Strings, buffers: Buffers) Fault!void {
    try check_string_ends(strings);
    const ends = strings.ends;
    // The strings are already in `buffers`; the slots index them, at most half full.
    const table: unit_strings.Buffers = .{
        .bytes = buffers.string_bytes,
        .ends = buffers.string_ends[0..ends.len],
        .slots = buffers.string_slots[0..unit_strings.slots_for(@intCast(ends.len))],
    };
    _ = unit_strings.Builder.init_loaded(table, @intCast(ends.len)) catch {
        return error.InvalidStrings;
    };
}

/// String 0 is empty, ends never decrease, the last is the byte count, the bytes are UTF-8.
pub fn check_string_ends(strings: unit_module.Strings) Fault!void {
    const ends = strings.ends;
    if (ends.len == 0 or ends[0] != 0) return error.InvalidStrings;
    var previous: u32 = 0;
    for (ends) |end| {
        if (end < previous) return error.InvalidStrings;
        previous = end;
    }
    if (previous != strings.bytes.len) return error.InvalidStrings;
    if (!std.unicode.utf8ValidateSlice(strings.bytes)) return error.InvalidStrings;
}

fn check_path(unit: *const Unit) Fault!void {
    assert(unit.strings.ends.len >= 1);
    if (unit.path.is_none()) return error.InvalidPath;
    if (unit.path.to_int() >= unit.strings.count()) return error.InvalidPath;
    const path = unit.strings.get(unit.path);
    if (path.len == 0 or path.len > unit_module.path_bytes_max) return error.InvalidPath;
}

/// Each diagnostic has a known code, a position (or none) and a message in range, and they
/// are in source order, the whole file's first, as `Builder.add_diagnostic` keeps them.
/// Diagnostics are only dropped past a full section.
fn check_diagnostics(unit: *const Unit) Fault!void {
    const diagnostics = unit.diagnostics;
    assert(diagnostics.len <= unit_module.diagnostics_max);
    if (unit.diagnostics_dropped != 0 and diagnostics.len != unit_module.diagnostics_max) {
        return error.InvalidDiagnostic;
    }
    var previous: ?u32 = null;
    var previous_was_file = true;
    for (diagnostics) |diagnostic| {
        if (std.enums.fromInt(unit_module.DiagnosticCode, diagnostic.code) == null) {
            return error.InvalidDiagnostic;
        }
        if (diagnostic.message.is_none()) return error.InvalidDiagnostic;
        const message = diagnostic.message.to_int();
        if (message == 0 or message >= unit.strings.count()) return error.InvalidDiagnostic;
        const text = unit.strings.get(diagnostic.message);
        if (text.len > unit_module.message_bytes_max) return error.InvalidDiagnostic;
        if (diagnostic.position.is_none()) {
            if (!previous_was_file) return error.InvalidDiagnostic;
            continue;
        }
        if (diagnostic.position.to_int() >= unit.positions.len) return error.InvalidDiagnostic;
        const offset = unit.positions[diagnostic.position.to_int()].offset;
        if (previous != null and offset < previous.?) return error.InvalidDiagnostic;
        previous = offset;
        previous_was_file = false;
    }
}

/// Each declaration has a known kind, a name and a position in range, and stands in the
/// folder or in a declaration before it that can hold its kind.
fn check_declarations(unit: *const Unit) Fault!void {
    const declarations = unit.declarations;
    assert(declarations.len <= std.math.maxInt(u32));
    for (declarations, 0..) |declaration, index| {
        const kind = std.enums.fromInt(unit_module.DeclarationKind, declaration.kind) orelse {
            return error.InvalidDeclaration;
        };
        if (declaration.name.is_none()) return error.InvalidDeclaration;
        if (declaration.name.to_int() >= unit.strings.count()) return error.InvalidDeclaration;
        if (declaration.position.is_none()) return error.InvalidDeclaration;
        if (declaration.position.to_int() >= unit.positions.len) return error.InvalidDeclaration;
        const word = std.enums.fromInt(unit_module.ParameterWord, declaration.parameter_word) orelse
            return error.InvalidDeclaration;
        if (word != .none and kind != .parameter) return error.InvalidDeclaration;
        if (!declaration.range.is_valid()) return error.InvalidDeclaration;
        if (word != .int and !declaration.range.is_any()) return error.InvalidDeclaration;
        var scope_kind: ?unit_module.DeclarationKind = null;
        if (!declaration.scope.is_none()) {
            const scope = declaration.scope.to_int();
            if (scope >= index) return error.InvalidDeclaration;
            // Checked already: every declaration before this one has a known kind.
            scope_kind = declarations[scope].kind_of();
        }
        if (!kind.may_stand_in(scope_kind)) return error.InvalidDeclaration;
    }
}

/// Whether a typed parameter's detail is its parameter's declaration: or none, in a unit with
/// diagnostics, whose parameter may have none.
fn parameter_fits(unit: *const Unit, detail: u32) bool {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    const none = @backingInt(unit_module.DeclarationIndex.none);
    if (detail == none) return unit.diagnostics.len > 0;
    if (detail >= unit.declarations.len) return false;
    return unit.declarations[detail].kind == @backingInt(unit_module.DeclarationKind.parameter);
}

/// Each reference has a known form, a path of names in range that follows the one before it,
/// a lookup scope or none, a position in range, and a detail its form allows. The paths use
/// every name.
pub fn check_references(unit: *const Unit) Fault!void {
    const references = unit.references;
    assert(references.len <= std.math.maxInt(u32));
    var names_used: u32 = 0;
    // The call or use whose item arguments may follow, and the place of the last of them.
    var arguments_call: ?u32 = null;
    var arguments_place: u32 = 0;
    for (references, 0..) |reference, index| {
        const form = std.enums.fromInt(unit_module.ReferenceForm, reference.form) orelse {
            return error.InvalidReference;
        };
        if (reference.names_start != names_used or reference.names_count == 0) {
            return error.InvalidReference;
        }
        if (reference.names_count > unit.reference_names.len - names_used) {
            return error.InvalidReference;
        }
        names_used += reference.names_count;
        if (reference.position.is_none()) return error.InvalidReference;
        if (reference.position.to_int() >= unit.positions.len) return error.InvalidReference;
        if (!reference.scope.is_none()) {
            const scope = reference.scope.to_int();
            if (scope >= unit.declarations.len) return error.InvalidReference;
            const kind = unit.declarations[scope].kind_of();
            if (!unit_module.is_lookup_scope(kind)) return error.InvalidReference;
        }
        const detail_fits = switch (form) {
            .value => reference.detail <= 1,
            // An argument takes a byte of the source at least.
            .call, .use, .branch_use => reference.detail <= unit.source_bytes,
            .setting => reference.detail < index and
                references[reference.detail].form == @backingInt(unit_module.ReferenceForm.go),
            .item => reference.detail == 0 or if (arguments_call) |call|
                reference.detail > arguments_place and reference.detail <= references[call].detail
            else
                false,
            .parameter_type => parameter_fits(unit, reference.detail),
            else => reference.detail == 0,
        };
        if (!detail_fits) return error.InvalidReference;
        // A call's or use's item arguments follow it, in their order.
        switch (form) {
            .call, .use, .branch_use => {
                arguments_call = @intCast(index);
                arguments_place = 0;
            },
            .item => if (reference.detail > 0) {
                arguments_place = reference.detail;
            } else {
                arguments_call = null;
            },
            else => arguments_call = null,
        }
    }
    if (names_used != unit.reference_names.len) return error.InvalidReference;
    for (unit.reference_names) |name| {
        if (name.is_none() or name.to_int() >= unit.strings.count()) {
            return error.InvalidReference;
        }
    }
}
