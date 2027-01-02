//! The linked story as bytes (spec §11.3, §11.4): what `kreate build` writes and `addStory`
//! embeds, after the unit image (unit_image.zig). The image holds the story whole, with no
//! slice of the files it was linked from: its files' and folders' paths are bytes of its own,
//! and each data file is its schema's and document's bytes, read again on load as the link
//! read them (maintainer, 2026-12-28).
//!
//! Layout, all little-endian:
//! - the header: `magic`, `format_version`, an endianness word and `sections_count`;
//! - the section table: for each section, its element size in bytes and its element count;
//! - the sections, in table order, each padded with zeros to a multiple of 8 bytes: the
//!   story's own (`Section`), then the structure tables in `unit_tables.Table` order.
//!
//! A reader takes only its own `format_version`: a story is linked again from its files,
//! never converted. `load` trusts nothing (linked_image_checks.zig); `load_trusted` is for
//! images this build wrote itself: it checks the header and the layout, and trusts the rest,
//! but safe builds check it all and panic on a bad one.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const image_layout = @import("image_layout.zig");
const kreate_data = @import("kreate_data");
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_image_tables = @import("unit_image_tables.zig");
const linked_image_checks = @import("linked_image_checks.zig");
const memory_carver = @import("memory_carver.zig");
const story_tree = @import("story_tree.zig");
const story_paths = @import("story_paths.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_documents = @import("story_documents.zig");
const story_linked = @import("story_linked.zig");
const story_state_keys = @import("story_state_keys.zig");

const Carver = memory_carver.Carver;
const Linked = story_linked.Linked;
const LinkedFile = story_linked.LinkedFile;
const Path = story_linked.Path;
const StringId = unit_module.StringId;
const Range = unit_tables.Range;
const Tree = story_tree.Tree;
const Target = core.code.Target;
const KeyedMap = story_documents.KeyedMap;
const ParameterType = story_linked.ParameterType;
const Read = story_data.Read;
const none = story_tree.none;

pub const magic = "KREATEST";
/// Goes up with every change to the header, a section or a record. 1: the first. 2: the
/// name tables at their entries' size (`story_tree.compact`). 3: each variable's kind.
/// 4: each function's kind. 5: variation sites, a message piece's site, and `vary`.
/// 6: an unnamed option's title source, a variation site's holder (unit format 20). 7: the
/// state's order. 8: the start area. 9: a parameter's type may be `int`, `float`, `bool`
/// or `text`. 10: the tag schema.
/// 11: the languages. 12: a message's owner (unit format 22).
/// 13: the line IDs. 14: a parameter's range (unit format 23).
/// 15: a marker's range.
pub const format_version: u32 = 15;
pub const section_alignment = image_layout.section_alignment;

/// `load`'s faults, in the order it checks: the image's form, then each section's records,
/// then the story they make, its structure tables last (unit_image_tables.zig).
pub const Fault = unit_image_tables.Fault || error{
    /// Not a linked story's image: too short for a header, or another magic.
    NotALinkedImage,
    UnsupportedFormatVersion,
    UnsupportedEndianness,
    /// A section count or element size differs from this build's.
    SectionLayoutMismatch,
    /// The image is shorter than its sections say, or longer.
    ImageTruncated,
    /// Padding isn't zero: an image has one form only.
    InvalidPadding,
    /// A count past its limit (spec §13.1), or one that differs from the count it must
    /// match: a target for each reference, a kind for each variable and function, at least
    /// one string, file and folder.
    InvalidCount,
    /// String 0 isn't empty, the ends decrease or miss the bytes' end, the bytes aren't
    /// UTF-8, a string is there twice, or the slots aren't the ones the strings fill.
    InvalidStrings,
    /// A path that isn't the next bytes of the paths', an unknown kind, or no folder.
    InvalidFile,
    /// A name out of range, a parent that isn't before it, a path that isn't the next bytes,
    /// or a root that isn't the first folder.
    InvalidFolder,
    /// An unknown kind or origin, a name, folder, file or unit out of range, a scope that
    /// isn't before it or that it can't stand in, or a unit of another file.
    InvalidDeclaration,
    /// A data file's name, folder or files out of range or of another kind, a read flag
    /// that isn't 0 or 1, bytes outside the data bytes or for a file that didn't read; or a
    /// schema, the tag schema too, or a document that doesn't read.
    InvalidData,
    /// A name table that isn't a power of two of slots at most half full, a slot whose
    /// namespace, name or target is out of range, a lookup that doesn't find its slot, or
    /// an empty slot that isn't whole.
    InvalidSlot,
    /// A unit of a file that isn't a script, or positions or references that don't follow
    /// the unit's before.
    InvalidUnit,
    /// A position that no source has: a line or column of 0, or past its offset.
    InvalidPosition,
    /// A reference as a unit's load refuses it (unit_image.zig), with the story's indices.
    InvalidReference,
    /// An unknown kind, a record or declaration the story hasn't, or a kind its reference's
    /// form doesn't name.
    InvalidTarget,
    /// A start of an unknown kind or out of range, steps outside the steps or not strings,
    /// an unknown marker, or an end that isn't a type of a data file that read, its node and
    /// marker name inside that file's.
    InvalidPath,
    /// A variable's or function's kind that isn't one (`story_linked.VariableKind`).
    InvalidVariableKind,
    /// A parameter's type that isn't one, of an enum that isn't one, or of a declaration that
    /// isn't a parameter.
    InvalidParameterType,
    /// A map of a declaration that isn't an enum, an enum mapped twice, or a data file that
    /// didn't read or a type its schema hasn't.
    InvalidKeyedMap,
    /// A state entry of no kind, of a record past its table, or twice; or not every one.
    InvalidStateOrder,
    /// A code that isn't a language kreate has the data of, or is there twice.
    InvalidLanguage,
    /// A number that is no line ID's, or an ID that two messages have.
    InvalidLineId,
};

/// A file: its path, a range of `path_bytes`, its kind and its folder.
pub const ImageFile = extern struct { path: Range, kind: u32, folder: u32 };

pub const ImageFolder = extern struct { name: StringId, parent: u32, path: Range };

pub const ImageDeclaration = extern struct {
    kind: u32,
    name: StringId,
    scope: u32,
    folder: u32,
    file: u32,
    unit: u32,
    line: u32,
    column: u32,
    origin: u32,
};

/// A data file, with its schema's and its document's bytes: ranges of `data_bytes`, empty
/// for a file that didn't read.
pub const ImageDataFile = extern struct {
    name: StringId,
    folder: u32,
    document: u32,
    schema: u32,
    read: u32,
    schema_bytes: Range,
    document_bytes: Range,
};

pub const ImageSlot = extern struct { namespace: u32, name: StringId, kind: u32, index: u32 };

/// A path, its end's marker name a range of `data_bytes`: a slice of its schema.
pub const ImagePath = extern struct {
    start: u32,
    steps: Range,
    data_file: u32,
    type: u32,
    node: u32,
    marker_kind: u32,
    marker_limit: u32,
    marker_name: Range,
    marker_start: u32,
    marker_range: core.WholeRange,

    /// `path`, whose marker's name is a slice of `data_bytes`.
    pub fn of(path: *const Path, data_bytes: []const u8) ImagePath {
        const marker = path.end.marker;
        assert(path.start.kind != .path);
        return .{
            .start = @bitCast(path.start),
            .steps = path.steps,
            .data_file = path.end.data_file,
            .type = path.end.type,
            .node = path.end.node,
            .marker_kind = @backingInt(marker.kind),
            .marker_limit = marker.limit,
            .marker_name = range_in(data_bytes, marker.name),
            .marker_start = marker.start,
            .marker_range = marker.range,
        };
    }

    /// The path of a record that `linked_image_checks.path_fits`.
    pub fn path_of(record: *const ImagePath, data_bytes: []const u8) Path {
        assert(record.marker_name.fits(data_bytes.len));
        return .{
            .start = @bitCast(record.start),
            .steps = record.steps,
            .end = .{
                .data_file = record.data_file,
                .type = record.type,
                .node = record.node,
                .marker = .{
                    .kind = @fromBackingInt(@intCast(record.marker_kind)),
                    .limit = record.marker_limit,
                    .name = data_bytes[record.marker_name.start..][0..record.marker_name.count],
                    .start = record.marker_start,
                    .range = record.marker_range,
                },
            },
        };
    }
};

/// The story's own sections, in image order; the structure tables follow.
pub const Section = enum {
    string_bytes,
    string_ends,
    string_slots,
    path_bytes,
    files,
    folders,
    declarations,
    data_files,
    slots,
    units,
    positions,
    references,
    reference_names,
    targets,
    paths,
    path_steps,
    data_bytes,
    keyed_maps,
    variable_kinds,
    function_kinds,
    parameter_types,
    state_order,
    start_area,
    tag_schema,
    languages,
    line_ids,

    fn Element(comptime section: Section) type {
        return switch (section) {
            .string_bytes, .path_bytes, .data_bytes, .variable_kinds, .function_kinds => u8,
            .string_ends, .string_slots, .targets, .start_area, .line_ids => u32,
            .files => ImageFile,
            .folders => ImageFolder,
            .declarations => ImageDeclaration,
            .data_files => ImageDataFile,
            .slots => ImageSlot,
            .units => story_linked.LinkedUnit,
            .positions => unit_module.Position,
            .references => unit_module.Reference,
            .reference_names, .path_steps => StringId,
            .paths => ImagePath,
            .keyed_maps => KeyedMap,
            .parameter_types => ParameterType,
            .state_order => story_state_keys.Entry,
            .tag_schema => Range,
            .languages => core.languages.Code,
        };
    }
};

pub const base_sections_count = @typeInfo(Section).@"enum".field_names.len;
pub const sections_count = base_sections_count + unit_tables.tables.len;

const element_sizes: [sections_count]u32 = sizes: {
    var sizes: [sections_count]u32 = undefined;
    for (std.enums.values(Section), 0..) |section, index| sizes[index] = @sizeOf(section.Element());
    for (unit_tables.tables, base_sections_count..) |table, index| {
        sizes[index] = @sizeOf(table.Element());
    }
    break :sizes sizes;
};

const Sections = image_layout.LayoutOf(.{
    .magic = magic,
    .version = format_version,
    .element_sizes = &element_sizes,
});

comptime {
    assert(@sizeOf(Target) == 4);
    // Records are written as bytes: no padding, and a fixed field order.
    for (std.enums.values(Section)) |section| {
        const Element = section.Element();
        assert(std.meta.hasUniqueRepresentation(Element));
        switch (@typeInfo(Element)) {
            .int, .@"enum" => {},
            .@"struct" => |info| assert(info.layout == .@"extern"),
            else => unreachable,
        }
    }
}

/// The story's own records' fields, in order, with their byte offsets. Changing one changes
/// the format, and `format_version`. The unit's records are pinned by unit_image.zig.
const record_layouts = .{
    .{ ImageFile, 16, .{ .{ "path", 0 }, .{ "kind", 8 }, .{ "folder", 12 } } },
    .{ ImageFolder, 16, .{ .{ "name", 0 }, .{ "parent", 4 }, .{ "path", 8 } } },
    .{ ImageDeclaration, 36, .{
        .{ "kind", 0 },    .{ "name", 4 },    .{ "scope", 8 },
        .{ "folder", 12 }, .{ "file", 16 },   .{ "unit", 20 },
        .{ "line", 24 },   .{ "column", 28 }, .{ "origin", 32 },
    } },
    .{ ImageDataFile, 36, .{
        .{ "name", 0 },  .{ "folder", 4 },        .{ "document", 8 },        .{ "schema", 12 },
        .{ "read", 16 }, .{ "schema_bytes", 20 }, .{ "document_bytes", 28 },
    } },
    .{ ImageSlot, 16, .{ .{ "namespace", 0 }, .{ "name", 4 }, .{ "kind", 8 }, .{ "index", 12 } } },
    .{ ImagePath, 52, .{
        .{ "start", 0 },         .{ "steps", 4 },        .{ "data_file", 12 },
        .{ "type", 16 },         .{ "node", 20 },        .{ "marker_kind", 24 },
        .{ "marker_limit", 28 }, .{ "marker_name", 32 }, .{ "marker_start", 40 },
        .{ "marker_range", 44 },
    } },
    .{ story_linked.LinkedUnit, 20, .{
        .{ "file", 0 },
        .{ "positions", 4 },
        .{ "references", 12 },
    } },
    .{ ParameterType, 16, .{ .{ "kind", 0 }, .{ "enum_declaration", 4 }, .{ "range", 8 } } },
    .{ KeyedMap, 12, .{ .{ "enum_declaration", 0 }, .{ "data_file", 4 }, .{ "entry_type", 8 } } },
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

/// How many elements each section has for `linked`.
fn counts_of(linked: *const Linked) [sections_count]u32 {
    var counts: [sections_count]u32 = undefined;
    const tree = &linked.tree;
    var path_bytes: u32 = 0;
    for (linked.files) |file| path_bytes += @intCast(file.path.len);
    for (tree.folders) |folder| path_bytes += @intCast(folder.path.len);
    inline for (comptime std.enums.values(Section), 0..) |section, index| {
        counts[index] = switch (section) {
            .string_bytes => @intCast(linked.strings.bytes.len),
            .string_ends => @intCast(linked.strings.ends.len),
            .string_slots => @intCast(tree.string_slots.len),
            .path_bytes => path_bytes,
            .files => @intCast(linked.files.len),
            .folders => @intCast(tree.folders.len),
            .declarations => @intCast(tree.declarations.len),
            .data_files => @intCast(tree.data_files.len),
            .slots => @intCast(tree.slots.len),
            .units => @intCast(linked.units.len),
            .positions => @intCast(linked.positions.len),
            .references => @intCast(linked.references.len),
            .reference_names => @intCast(linked.reference_names.len),
            .targets => @intCast(linked.targets.len),
            .paths => @intCast(linked.paths.len),
            .path_steps => @intCast(linked.path_steps.len),
            .data_bytes => @intCast(linked.documents.bytes.len),
            .keyed_maps => @intCast(linked.documents.keyed_maps.len),
            .variable_kinds => @intCast(linked.variable_kinds.len),
            .function_kinds => @intCast(linked.function_kinds.len),
            .parameter_types => @intCast(linked.parameter_types.len),
            .state_order => @intCast(linked.state_order.len),
            .start_area => @intCast(linked.start_area.len),
            .tag_schema => @intFromBool(linked.documents.tag_schema != null),
            .languages => @intCast(linked.languages.len),
            .line_ids => @intCast(linked.line_ids.len),
        };
    }
    inline for (unit_tables.tables, base_sections_count..) |table, index| {
        counts[index] = @intCast(@field(linked.tables, @tagName(table)).len);
    }
    return counts;
}

/// The image's size in bytes, as `write` writes it.
pub fn image_bytes(linked: *const Linked) u64 {
    const counts = counts_of(linked);
    return Sections.bytes_of(&counts);
}

/// Writes `linked` as an image. The same story always gives the same bytes.
pub fn write(linked: *const Linked, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(linked.targets.len == linked.references.len);
    const counts = counts_of(linked);
    try Sections.write_head(&counts, writer);
    inline for (comptime std.enums.values(Section), 0..) |section, position| {
        try write_section(linked, section, writer);
        try Sections.write_padding(&counts, position, writer);
    }
    inline for (unit_tables.tables, base_sections_count..) |table, position| {
        try writer.writeAll(std.mem.sliceAsBytes(@field(linked.tables, @tagName(table))));
        try Sections.write_padding(&counts, position, writer);
    }
}

/// What tells a linked story from any other: Wyhash, seed 0, over its image.
pub fn hash_of(linked: *const Linked) u64 {
    var buffer: [4096]u8 = undefined;
    var hashing: std.Io.Writer.Hashing(std.hash.Wyhash) =
        .initHasher(.init(0), &buffer);
    // Hashing never fails.
    write(linked, &hashing.writer) catch unreachable;
    hashing.writer.flush() catch unreachable;
    return hashing.hasher.final();
}

fn write_section(
    linked: *const Linked,
    comptime section: Section,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    const tree = &linked.tree;
    const bytes: []const u8 = switch (section) {
        .string_bytes => linked.strings.bytes,
        .string_ends => std.mem.sliceAsBytes(linked.strings.ends),
        .string_slots => std.mem.sliceAsBytes(tree.string_slots),
        .units => std.mem.sliceAsBytes(linked.units),
        .positions => std.mem.sliceAsBytes(linked.positions),
        .references => std.mem.sliceAsBytes(linked.references),
        .reference_names => std.mem.sliceAsBytes(linked.reference_names),
        .targets => std.mem.sliceAsBytes(linked.targets),
        .path_steps => std.mem.sliceAsBytes(linked.path_steps),
        .data_bytes => linked.documents.bytes,
        .keyed_maps => std.mem.sliceAsBytes(linked.documents.keyed_maps),
        .variable_kinds => std.mem.sliceAsBytes(linked.variable_kinds),
        .function_kinds => std.mem.sliceAsBytes(linked.function_kinds),
        .parameter_types => std.mem.sliceAsBytes(linked.parameter_types),
        .state_order => std.mem.sliceAsBytes(linked.state_order),
        .start_area => std.mem.sliceAsBytes(linked.start_area),
        .languages => std.mem.sliceAsBytes(linked.languages),
        .line_ids => std.mem.sliceAsBytes(linked.line_ids),
        .path_bytes => {
            for (linked.files) |file| try writer.writeAll(file.path);
            for (tree.folders) |folder| try writer.writeAll(folder.path);
            return;
        },
        .tag_schema => {
            const schema = linked.documents.tag_schema orelse return;
            const range = range_in(linked.documents.bytes, schema.source);
            return writer.writeAll(std.mem.asBytes(&range));
        },
        .files, .folders => return write_places(linked, section, writer),
        .declarations => return write_declarations(tree, writer),
        .data_files => return write_data_files(linked, writer),
        .slots => {
            for (tree.slots) |slot| {
                const record: ImageSlot = .{
                    .namespace = slot.namespace,
                    .name = slot.name,
                    .kind = @backingInt(slot.target.kind),
                    .index = slot.target.index,
                };
                try writer.writeAll(std.mem.asBytes(&record));
            }
            return;
        },
        .paths => return write_paths(linked, writer),
    };
    try writer.writeAll(bytes);
}

/// The files and the folders, their paths in `path_bytes`: the files' first, then the
/// folders'.
fn write_places(
    linked: *const Linked,
    comptime section: Section,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    const tree = &linked.tree;
    var at: u32 = 0;
    for (linked.files, 0..) |file, index| {
        const path: Range = .{ .start = at, .count = @intCast(file.path.len) };
        at += path.count;
        if (section != .files) continue;
        const record: ImageFile = .{
            .path = path,
            .kind = @backingInt(file.kind),
            .folder = tree.file_folders[index],
        };
        try writer.writeAll(std.mem.asBytes(&record));
    }
    if (section != .folders) return;
    for (tree.folders) |folder| {
        const path: Range = .{ .start = at, .count = @intCast(folder.path.len) };
        at += path.count;
        const record: ImageFolder = .{ .name = folder.name, .parent = folder.parent, .path = path };
        try writer.writeAll(std.mem.asBytes(&record));
    }
}

fn write_declarations(tree: *const Tree, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (tree.declarations) |declaration| {
        const record: ImageDeclaration = .{
            .kind = @backingInt(declaration.kind),
            .name = declaration.name,
            .scope = declaration.scope,
            .folder = declaration.folder,
            .file = declaration.file,
            .unit = declaration.unit,
            .line = declaration.place.line,
            .column = declaration.place.column,
            .origin = @backingInt(declaration.origin),
        };
        try writer.writeAll(std.mem.asBytes(&record));
    }
}

/// Where `slice`, a piece of the data bytes, stands in them.
fn range_in(data_bytes: []const u8, slice: []const u8) Range {
    if (slice.len == 0) return .empty;
    const start = @intFromPtr(slice.ptr) - @intFromPtr(data_bytes.ptr);
    assert(@intFromPtr(slice.ptr) >= @intFromPtr(data_bytes.ptr));
    assert(start + slice.len <= data_bytes.len);
    return .{ .start = @intCast(start), .count = @intCast(slice.len) };
}

fn write_data_files(linked: *const Linked, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const documents = &linked.documents;
    for (linked.tree.data_files, documents.reads) |data_file, slot| {
        var record: ImageDataFile = .{
            .name = data_file.name,
            .folder = data_file.folder,
            .document = data_file.document,
            .schema = data_file.schema,
            .read = @intFromBool(data_file.read),
            .schema_bytes = .empty,
            .document_bytes = .empty,
        };
        if (slot) |read| {
            record.schema_bytes = range_in(documents.bytes, read.schema.source);
            record.document_bytes = range_in(documents.bytes, read.document.source);
        }
        try writer.writeAll(std.mem.asBytes(&record));
    }
}

fn write_paths(linked: *const Linked, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (linked.paths) |*path| {
        const record: ImagePath = .of(path, linked.documents.bytes);
        try writer.writeAll(std.mem.asBytes(&record));
    }
}

/// The image's sections, found by what they hold.
const Layout = struct {
    sections: Sections,

    fn of(bytes: []const u8) Fault!Layout {
        const sections = Sections.read(bytes) catch |fault| return switch (fault) {
            error.WrongMagic => error.NotALinkedImage,
            else => |other| other,
        };
        return .{ .sections = sections };
    }

    fn count(layout: *const Layout, comptime section: Section) u32 {
        return layout.sections.count_at(@backingInt(section));
    }

    fn table_count(layout: *const Layout, comptime table: unit_tables.Table) u32 {
        comptime assert(base_sections_count + @backingInt(table) < sections_count);
        return layout.sections.count_at(base_sections_count + @backingInt(table));
    }

    fn copy(layout: *const Layout, comptime section: Section, items: []section.Element()) void {
        assert(items.len == layout.count(section));
        layout.sections.copy_at(@backingInt(section), section.Element(), items);
    }
};

/// The buffers a load fills: each section's copy, and what the records become.
const LoadBuffers = struct {
    sections: [base_sections_count][]align(memory_carver.alignment_max) u8,
    tables: unit_tables.Buffers,
    files: []LinkedFile,
    file_folders: []u32,
    folders: []story_tree.Folder,
    declarations: []story_tree.Declaration,
    data_files: []story_tree.DataFile,
    slots: []story_tree.Slot,
    paths: []Path,
    reads: []?Read,
    /// `load`'s: the string slots filled again, and the declarations as a unit's.
    string_slots_rebuilt: []u32,
    unit_declarations: []unit_module.Declaration,
    /// Each data file's, as long as its longer file.
    data: []story_data.Buffers,
    /// The tag schema's, if the story has one.
    tag_schema: ?kreate_data.schema.Buffers,
    /// `load`'s: a bit per state entry, set once its entry is seen.
    state_seen: []u64,
    /// `load`'s: the line IDs sorted, to find one that is there twice.
    line_ids_sorted: []u32,

    fn carve(
        carver: *Carver,
        layout: *const Layout,
        data_files: []const ImageDataFile,
    ) LoadBuffers {
        var buffers: LoadBuffers = undefined;
        for (&buffers.sections, 0..) |*section, position| {
            section.* = carver.take_aligned_bytes(layout.sections.length_at(position));
        }
        var lengths: unit_tables.Lengths = .initFill(0);
        for (unit_tables.tables, base_sections_count..) |table, position| {
            lengths.set(table, layout.sections.count_at(position));
        }
        buffers.tables = unit_tables.carve(carver, lengths);
        buffers.files = carver.take(LinkedFile, layout.count(.files));
        buffers.file_folders = carver.take(u32, layout.count(.files));
        buffers.folders = carver.take(story_tree.Folder, layout.count(.folders));
        buffers.declarations = carver.take(story_tree.Declaration, layout.count(.declarations));
        buffers.data_files = carver.take(story_tree.DataFile, layout.count(.data_files));
        buffers.slots = carver.take(story_tree.Slot, layout.count(.slots));
        buffers.paths = carver.take(Path, layout.count(.paths));
        buffers.reads = carver.take(?Read, layout.count(.data_files));
        buffers.string_slots_rebuilt = carver.take(u32, layout.count(.string_slots));
        buffers.unit_declarations =
            carver.take(unit_module.Declaration, layout.count(.declarations));
        buffers.data = carver.take(story_data.Buffers, layout.count(.data_files));
        buffers.state_seen = carver.take(u64, layout.count(.state_order) / 64 + 1);
        buffers.line_ids_sorted = carver.take(u32, layout.count(.line_ids));
        for (data_files, 0..) |data_file, index| {
            const bytes = @max(data_file.schema_bytes.count, data_file.document_bytes.count);
            const file_buffers: story_data.Buffers = .carve(carver, bytes);
            if (!carver.counting) buffers.data[index] = file_buffers;
        }
        buffers.tag_schema = if (image_tag_schema(layout)) |range|
            story_data.carve_schema(carver, range.count)
        else
            null;
        return buffers;
    }
};

/// The data files' records, read before the load carves, as their sizes size its buffers.
fn image_data_files(layout: *const Layout, records: []ImageDataFile) []ImageDataFile {
    const count = layout.count(.data_files);
    assert(count <= records.len);
    layout.copy(.data_files, records[0..count]);
    return records[0..count];
}

/// The tag schema's bytes, a range of the data bytes, if the story has one.
fn image_tag_schema(layout: *const Layout) ?Range {
    const count = layout.count(.tag_schema);
    assert(count <= 1);
    var range: [1]Range = undefined;
    layout.copy(.tag_schema, range[0..count]);
    return if (count == 1) range[0] else null;
}

/// The bytes of memory `load` and `load_trusted` need for the image `bytes`, once its form,
/// its counts and its data files' sizes are checked: each section's copy, and the buffers
/// that read its data files, each as long as the file it reads.
pub fn load_memory_bytes(bytes: []const u8) Fault!u64 {
    const layout = try Layout.of(bytes);
    return memory_bytes_of(&layout);
}

/// What a load of an image takes, and what a load of its story's packs does.
pub const Needs = struct { memory_bytes: u64, packed_counts: PackedCounts };

/// As `load_memory_bytes`, for an image of `bytes` bytes that `reader` unpacks: it reads as far
/// as it needs to.
pub fn load_needs(
    reader: *std.Io.Reader,
    bytes: u64,
) (Fault || std.Io.Reader.Error)!Needs {
    var data_files: [core.limits.data_files_per_story_max]ImageDataFile = undefined;
    var tag_schema: [1]Range = undefined;
    const sections = Sections.outline(reader, bytes, &.{
        .{
            .position = @backingInt(Section.data_files),
            .buffer = std.mem.sliceAsBytes(&data_files),
        },
        .{
            .position = @backingInt(Section.tag_schema),
            .buffer = std.mem.sliceAsBytes(&tag_schema),
        },
    }) catch |fault| return switch (fault) {
        error.WrongMagic => error.NotALinkedImage,
        else => |other| other,
    };
    const layout: Layout = .{ .sections = sections };
    return .{
        .memory_bytes = try memory_bytes_of(&layout),
        .packed_counts = .of_layout(&layout),
    };
}

fn memory_bytes_of(layout: *const Layout) Fault!u64 {
    try check_counts(layout);
    var records: [core.limits.data_files_per_story_max]ImageDataFile = undefined;
    const data_files = image_data_files(layout, &records);
    const data_bytes = layout.count(.data_bytes);
    for (data_files) |data_file| {
        const ranges = [2]Range{ data_file.schema_bytes, data_file.document_bytes };
        for (ranges) |range| try check_data_range(range, data_bytes);
    }
    if (image_tag_schema(layout)) |range| try check_data_range(range, data_bytes);
    var carver: Carver = .counting_only;
    _ = LoadBuffers.carve(&carver, layout, data_files);
    assert(carver.used > 0);
    return carver.used;
}

/// What sizes the load of a language pack (pack_image.zig) of a story: the counts of what the
/// pack adds to. A bundle sizes its memory with them before its story is loaded.
pub const PackedCounts = struct {
    string_bytes: u32,
    strings: u32,
    messages: u32,
    pieces: u32,
    code: u32,
    paths: u32,
    path_steps: u32,
    data_files: u32,
    declarations: u32,

    pub fn of(linked: *const Linked) PackedCounts {
        const tables = &linked.tables;
        assert(tables.code_opcodes.len == tables.code_operands.len);
        assert(linked.documents.reads.len == linked.tree.data_files.len);
        return .{
            .string_bytes = @intCast(linked.strings.bytes.len),
            .strings = @intCast(linked.strings.ends.len),
            .messages = @intCast(tables.messages.len),
            .pieces = @intCast(tables.message_pieces.len),
            .code = @intCast(tables.code_opcodes.len),
            .paths = @intCast(linked.paths.len),
            .path_steps = @intCast(linked.path_steps.len),
            .data_files = @intCast(linked.documents.reads.len),
            .declarations = @intCast(linked.declarations.len),
        };
    }

    /// Those of the story whose image is `bytes`, once its form and its counts are checked.
    pub fn of_image(bytes: []const u8) Fault!PackedCounts {
        const layout = try Layout.of(bytes);
        try check_counts(&layout);
        return of_layout(&layout);
    }

    /// Those of an image whose counts are checked.
    fn of_layout(layout: *const Layout) PackedCounts {
        assert(layout.count(.targets) == layout.count(.references));
        return .{
            .string_bytes = layout.count(.string_bytes),
            .strings = layout.count(.string_ends),
            .messages = layout.table_count(.messages),
            .pieces = layout.table_count(.message_pieces),
            .code = layout.table_count(.code_opcodes),
            .paths = layout.count(.paths),
            .path_steps = layout.count(.path_steps),
            .data_files = layout.count(.data_files),
            .declarations = layout.count(.declarations),
        };
    }
};

fn check_data_range(range: Range, data_bytes: u32) Fault!void {
    if (!range.fits(data_bytes)) return error.InvalidData;
    if (range.count > core.limits.data_file_bytes_max) return error.InvalidData;
}

fn check_counts(layout: *const Layout) Fault!void {
    return linked_image_checks.check_counts(.{
        .string_ends = layout.count(.string_ends),
        .files = layout.count(.files),
        .folders = layout.count(.folders),
        .units = layout.count(.units),
        .data_files = layout.count(.data_files),
        .keyed_maps = layout.count(.keyed_maps),
        .references = layout.count(.references),
        .reference_names = layout.count(.reference_names),
        .targets = layout.count(.targets),
        .paths = layout.count(.paths),
        .path_steps = layout.count(.path_steps),
        .data_bytes = layout.count(.data_bytes),
        .variable_kinds = layout.count(.variable_kinds),
        .function_kinds = layout.count(.function_kinds),
        .declarations = layout.count(.declarations),
        .parameter_types = layout.count(.parameter_types),
        .start_area = layout.count(.start_area),
        .tag_schema = layout.count(.tag_schema),
        .languages = layout.count(.languages),
        .line_ids = layout.count(.line_ids),
        .messages = layout.table_count(.messages),
        .functions = layout.table_count(.functions),
        .variables = layout.table_count(.variables),
        .areas = layout.table_count(.areas),
        .enums = layout.table_count(.enums),
        .characters = layout.table_count(.characters),
        .actors = layout.table_count(.actors),
    });
}

/// Loads a linked story from an image read from anywhere, into `memory`,
/// `load_memory_bytes(bytes)` long. Everything is checked (linked_image_checks.zig): an
/// image that isn't a linked story is a named fault.
pub fn load(bytes: []const u8, memory: []align(memory_carver.alignment_max) u8) Fault!Linked {
    return load_as(bytes, memory, .checked);
}

/// Loads a linked story from an image this build wrote, into `memory`,
/// `load_memory_bytes(bytes)` long: the header and the layout are checked, the rest is
/// trusted, but for the data, which is read again. Safe builds check it as `load` does, and
/// panic on a bad one.
pub fn load_trusted(
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
) Fault!Linked {
    return load_as(bytes, memory, .trusted);
}

const Trust = enum { checked, trusted };

fn load_as(
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
    comptime trust: Trust,
) Fault!Linked {
    const layout = try Layout.of(bytes);
    assert(memory.len >= try load_memory_bytes(bytes));
    var records: [core.limits.data_files_per_story_max]ImageDataFile = undefined;
    const data_files = image_data_files(&layout, &records);
    var carver: Carver = .init(memory);
    const buffers: LoadBuffers = .carve(&carver, &layout, data_files);
    for (buffers.sections, 0..) |section, position| {
        @memcpy(section, layout.sections.sections[position]);
    }
    var tables: unit_tables.Tables = undefined;
    inline for (unit_tables.tables, base_sections_count..) |table, position| {
        const buffer = @field(buffers.tables, @tagName(table));
        layout.sections.copy_at(position, table.Element(), buffer);
        @field(tables, @tagName(table)) = buffer;
    }
    const checks = trust == .checked or std.debug.runtime_safety;
    if (checks) try expect(trust, linked_image_checks.check_records(&records_of(&buffers)));
    var linked = story_from(&buffers, tables);
    try read_data(&linked, &buffers, data_files);
    if (image_tag_schema(&layout)) |range| {
        const schema_bytes = linked.documents.bytes[range.start..][0..range.count];
        const schema = story_documents.parse_tag_schema(schema_bytes, buffers.tag_schema.?);
        linked.documents.tag_schema = schema catch return error.InvalidData;
    }
    if (checks) {
        const story = linked_image_checks.check_story(&linked, buffers.unit_declarations);
        try expect(trust, story);
        try expect(trust, linked_image_checks.check_state_order(&linked, buffers.state_seen));
        try expect(trust, linked_image_checks.check_start_area(&linked));
        try expect(trust, linked_image_checks.check_languages(&linked));
        const line_ids = linked_image_checks.check_line_ids(&linked, buffers.line_ids_sorted);
        try expect(trust, line_ids);
    }
    return linked;
}

/// A check's fault: `load`'s to return, a trusted load's to panic on.
fn expect(comptime trust: Trust, result: Fault!void) Fault!void {
    result catch |fault| {
        if (trust == .trusted) @panic("a trusted linked image is bad");
        return fault;
    };
}

fn records_of(buffers: *const LoadBuffers) linked_image_checks.Records {
    return .{
        .strings = .{
            .bytes = elements(buffers, .string_bytes),
            .ends = elements(buffers, .string_ends),
        },
        .string_slots = elements(buffers, .string_slots),
        .string_slots_rebuilt = buffers.string_slots_rebuilt,
        .path_bytes_count = @intCast(elements(buffers, .path_bytes).len),
        .files = elements(buffers, .files),
        .folders = elements(buffers, .folders),
        .declarations = elements(buffers, .declarations),
        .data_files = elements(buffers, .data_files),
        .slots = elements(buffers, .slots),
        .units = elements(buffers, .units),
        .positions = elements(buffers, .positions),
        .references_count = @intCast(elements(buffers, .references).len),
        .targets = elements(buffers, .targets),
        .paths = elements(buffers, .paths),
        .path_steps = elements(buffers, .path_steps),
        .data_bytes_count = @intCast(elements(buffers, .data_bytes).len),
        .variable_kinds = elements(buffers, .variable_kinds),
        .function_kinds = elements(buffers, .function_kinds),
        .parameter_types = elements(buffers, .parameter_types),
    };
}

/// A section's copy, as its elements.
fn elements(buffers: *const LoadBuffers, comptime section: Section) []section.Element() {
    const Element = section.Element();
    const bytes = buffers.sections[@backingInt(section)];
    return @alignCast(std.mem.bytesAsSlice(Element, bytes));
}

/// The story the copied sections hold, its records made the linked story's own again. A
/// loaded tree has no unit maps: they served the link only.
fn story_from(buffers: *const LoadBuffers, tables: unit_tables.Tables) Linked {
    const path_bytes = elements(buffers, .path_bytes);
    for (elements(buffers, .files), buffers.files, buffers.file_folders) |record, *file, *folder| {
        file.* = .{
            .path = path_bytes[record.path.start..][0..record.path.count],
            .kind = @fromBackingInt(@intCast(record.kind)),
        };
        folder.* = record.folder;
    }
    for (elements(buffers, .folders), buffers.folders) |record, *folder| {
        folder.* = .{
            .name = record.name,
            .parent = record.parent,
            .path = path_bytes[record.path.start..][0..record.path.count],
        };
    }
    for (elements(buffers, .declarations), buffers.declarations) |record, *declaration| {
        declaration.* = .{
            .kind = @fromBackingInt(@intCast(record.kind)),
            .name = record.name,
            .scope = record.scope,
            .folder = record.folder,
            .file = record.file,
            .unit = record.unit,
            .place = .{ .line = record.line, .column = record.column },
            .origin = @fromBackingInt(@intCast(record.origin)),
        };
    }
    for (elements(buffers, .data_files), buffers.data_files) |record, *data_file| {
        data_file.* = .{
            .name = record.name,
            .folder = record.folder,
            .document = record.document,
            .schema = record.schema,
            .read = record.read != 0,
        };
    }
    for (elements(buffers, .slots), buffers.slots) |record, *slot| {
        slot.* = .{
            .namespace = record.namespace,
            .name = record.name,
            .target = .{ .kind = @fromBackingInt(@intCast(record.kind)), .index = record.index },
        };
    }
    add_paths(buffers);
    return linked_of(buffers, tables);
}

fn add_paths(buffers: *const LoadBuffers) void {
    const data_bytes = elements(buffers, .data_bytes);
    for (elements(buffers, .paths), buffers.paths) |*record, *path| {
        path.* = record.path_of(data_bytes);
    }
}

fn linked_of(buffers: *const LoadBuffers, tables: unit_tables.Tables) Linked {
    const strings: unit_module.Strings = .{
        .bytes = elements(buffers, .string_bytes),
        .ends = elements(buffers, .string_ends),
    };
    const tree: Tree = .{
        .strings = strings,
        .string_slots = elements(buffers, .string_slots),
        .string_map = &.{},
        .unit_string_starts = &.{},
        .folders = buffers.folders,
        .file_folders = buffers.file_folders,
        .declarations = buffers.declarations,
        .unit_declaration_starts = &.{},
        .data_files = buffers.data_files,
        .slots = buffers.slots,
        .failed = false,
    };
    const target_bytes = buffers.sections[@backingInt(Section.targets)];
    const targets: []const Target = @alignCast(std.mem.bytesAsSlice(Target, target_bytes));
    // The records' check found every kind one of `VariableKind`'s.
    const kind_bytes = buffers.sections[@backingInt(Section.variable_kinds)];
    const kinds = std.mem.bytesAsSlice(story_linked.VariableKind, kind_bytes);
    const function_kind_bytes = buffers.sections[@backingInt(Section.function_kinds)];
    const function_kinds = std.mem.bytesAsSlice(story_linked.VariableKind, function_kind_bytes);
    return .{
        .tree = tree,
        .files = buffers.files,
        .strings = strings,
        .declarations = buffers.declarations,
        .units = elements(buffers, .units),
        .positions = elements(buffers, .positions),
        .references = elements(buffers, .references),
        .reference_names = elements(buffers, .reference_names),
        .tables = tables,
        .targets = targets,
        .paths = buffers.paths,
        .path_steps = elements(buffers, .path_steps),
        .variable_kinds = kinds,
        .function_kinds = function_kinds,
        .parameter_types = elements(buffers, .parameter_types),
        .state_order = elements(buffers, .state_order),
        .start_area = elements(buffers, .start_area),
        .languages = elements(buffers, .languages),
        .line_ids = elements(buffers, .line_ids),
        .documents = .{
            .reads = buffers.reads,
            .keyed_maps = elements(buffers, .keyed_maps),
            .bytes = elements(buffers, .data_bytes),
        },
    };
}

/// Reads each data file again from its bytes in the image, as the link read it.
fn read_data(
    linked: *const Linked,
    buffers: *const LoadBuffers,
    records: []const ImageDataFile,
) Fault!void {
    const data_bytes = linked.documents.bytes;
    assert(records.len == buffers.reads.len);
    for (records, buffers.reads, buffers.data) |record, *slot, file_buffers| {
        slot.* = null;
        if (record.read == 0) continue;
        if (record.schema >= linked.files.len or record.document >= linked.files.len) {
            return error.InvalidData;
        }
        const schema = record.schema_bytes;
        const document = record.document_bytes;
        if (!schema.fits(data_bytes.len) or !document.fits(data_bytes.len)) {
            return error.InvalidData;
        }
        const copied: [2]story_files.File = .{
            .{
                .path = linked.files[record.schema].path,
                .kind = .schema,
                .bytes = data_bytes[schema.start..][0..schema.count],
            },
            .{
                .path = linked.files[record.document].path,
                .kind = .document,
                .bytes = data_bytes[document.start..][0..document.count],
            },
        };
        const local: story_tree.DataFile = .{
            .name = record.name,
            .folder = record.folder,
            .document = 1,
            .schema = 0,
            .read = true,
        };
        var diagnostic: kreate_data.Diagnostic = .{};
        var failed: u32 = none;
        slot.* = story_data.read_file(&copied, local, file_buffers, &diagnostic, &failed) catch
            return error.InvalidData;
    }
}
