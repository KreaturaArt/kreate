//! A story imported (spec §13.2): its files (story_files.zig) and each script's unit (M2), the
//! first step of a link. A unit with diagnostics gives the story its diagnostics, in file
//! order, and keeps nothing else, as such a story doesn't link. A unit without keeps its image
//! (unit_image.zig), which the link views in place.
//!
//! The caller gives one block of memory of `memory_bytes(entries)` bytes, sized from the
//! files' sizes, and nothing is allocated. The entries' paths and bytes must outlive the
//! import.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_build = @import("unit_build.zig");
const unit_image = @import("unit_image.zig");
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_diagnostics = @import("story_diagnostics.zig");

const Carver = memory_carver.Carver;
const Entry = story_files.Entry;
const File = story_files.File;
const Sink = story_diagnostics.Sink;
const Unit = unit_module.Unit;

comptime {
    assert(memory_carver.alignment_max == unit_image.section_alignment);
}

/// A unit's image in `Imported.images`.
pub const UnitImage = struct {
    /// Its script, in `Imported.listing.files`.
    file: u32,
    start: u64,
    end: u64,
};

pub const Imported = struct {
    listing: story_files.Listing,
    /// The units without diagnostics, in file order.
    units: []const UnitImage,
    images: []align(unit_image.section_alignment) const u8,
    sink: Sink,

    /// Whether the story can't link: a rule of its layout or a unit failed.
    pub fn failed(imported: *const Imported) bool {
        assert(imported.units.len <= imported.listing.files.len);
        return imported.listing.failed or imported.sink.total() > 0;
    }

    /// The unit at `index` in `units`, its slices into `images`.
    pub fn unit(imported: *const Imported, index: u32) Unit {
        const image = imported.units[index];
        assert(image.start % unit_image.section_alignment == 0);
        const bytes: []align(unit_image.section_alignment) const u8 =
            @alignCast(imported.images[@intCast(image.start)..@intCast(image.end)]);
        return unit_image.view_trusted(bytes) catch unreachable;
    }
};

/// How long each buffer of an import is, from its entries' sizes. A file too long for a
/// story builds no unit, so it needs none.
const Lengths = struct {
    entries: u32,
    scripts: u32,
    script_bytes_max: u32,
    image_bytes: u64,

    fn of(entries: []const Entry) Lengths {
        var lengths: Lengths = .{
            .entries = @intCast(entries.len),
            .scripts = 0,
            .script_bytes_max = 0,
            .image_bytes = 0,
        };
        for (entries) |entry| {
            if (story_files.kind_of(entry.path) != .script) continue;
            if (entry.bytes.len > limits.file_bytes_max) continue;
            const bytes: u32 = @intCast(entry.bytes.len);
            lengths.scripts += 1;
            lengths.script_bytes_max = @max(lengths.script_bytes_max, bytes);
            lengths.image_bytes += unit_image.image_bytes_max(bytes);
        }
        assert(lengths.scripts <= lengths.entries);
        return lengths;
    }
};

const Buffers = struct {
    files: []File,
    units: []UnitImage,
    diagnostics: story_diagnostics.Buffers,
    images: []align(unit_image.section_alignment) u8,

    /// Cuts each buffer, then the longest script's build buffers, which every script's
    /// build cuts again from `build`, after the others.
    fn carve(carver: *Carver, lengths: Lengths) Buffers {
        const buffers: Buffers = .{
            .files = carver.take(File, lengths.entries),
            .units = carver.take(UnitImage, lengths.scripts),
            .diagnostics = .carve(carver),
            .images = carver.take_aligned_bytes(lengths.image_bytes),
        };
        assert(carver.counting or buffers.images.len == lengths.image_bytes);
        assert(carver.counting or buffers.files.len == lengths.entries);
        return buffers;
    }
};

/// The bytes of memory `import` needs for `entries`.
pub fn memory_bytes(entries: []const Entry) u64 {
    const lengths: Lengths = .of(entries);
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, lengths);
    _ = unit_build.Buffers.carve(&carver, .of(lengths.script_bytes_max));
    assert(carver.used >= lengths.image_bytes);
    return carver.used;
}

/// The story of `entries`, imported into `memory`, which is `memory_bytes(entries)` long.
pub fn import(entries: []const Entry, memory: []align(memory_carver.alignment_max) u8) Imported {
    assert(memory.len >= memory_bytes(entries));
    const lengths: Lengths = .of(entries);
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, lengths);
    const build_memory = carver.rest();
    var imported: Imported = .{
        .listing = undefined,
        .units = &.{},
        .images = buffers.images,
        .sink = .init(buffers.diagnostics),
    };
    imported.listing = story_files.list(entries, buffers.files, &imported.sink);
    var images_used: u64 = 0;
    var units_count: u32 = 0;
    for (imported.listing.files, 0..) |file, index| {
        if (file.kind != .script) continue;
        if (file.bytes.len > limits.file_bytes_max) continue;
        if (file.path.len > unit_module.path_bytes_max) continue;
        var build_carver = build_memory;
        const unit_lengths: unit_build.Lengths = .of(@intCast(file.bytes.len));
        const unit_buffers: unit_build.Buffers = .carve(&build_carver, unit_lengths);
        const image = add_unit(&imported.sink, imported.listing.shape, file, unit_buffers, .{
            .bytes = buffers.images,
            .used = images_used,
        }) orelse continue;
        buffers.units[units_count] = .{
            .file = @intCast(index),
            .start = image.start,
            .end = image.end,
        };
        units_count += 1;
        images_used = image.end;
    }
    imported.units = buffers.units[0..units_count];
    assert(images_used <= buffers.images.len);
    return imported;
}

const Images = struct {
    bytes: []align(unit_image.section_alignment) u8,
    used: u64,
};

/// Builds `file`'s unit and writes its image after the `images` used, or gives its
/// diagnostics to `sink` and null.
fn add_unit(
    sink: *Sink,
    shape: story_files.Shape,
    file: File,
    buffers: unit_build.Buffers,
    images: Images,
) ?struct { start: u64, end: u64 } {
    assert(file.kind == .script);
    assert(images.used % unit_image.section_alignment == 0);
    const unit = unit_build.build(file.path, file.bytes, buffers) catch |failure| {
        sink.add(file.path, .too_dense, null, too_dense_message(failure));
        return null;
    };
    if (unit.diagnostics.len > 0) {
        add_diagnostics(sink, &unit);
        return null;
    }
    if (shape == .folder and check_story_tags(sink, file, &unit)) return null;
    var writer: std.Io.Writer = .fixed(images.bytes[@intCast(images.used)..]);
    unit_image.write(&unit, &writer) catch {
        const message = "too dense to read: its unit is longer than a file of its size may";
        sink.add(file.path, .too_dense, null, message);
        return null;
    };
    const end = images.used + writer.buffered().len;
    assert(end - images.used == unit_image.image_bytes(&unit));
    return .{ .start = images.used, .end = end };
}

fn too_dense_message(failure: unit_module.Error) []const u8 {
    const prefix = "too dense to read: its unit has more ";
    const suffix = " than a file of its size may";
    return switch (failure) {
        error.PathTooLong => unreachable,
        error.StringTableFull => prefix ++ "strings" ++ suffix,
        error.PositionBufferFull => prefix ++ "positions" ++ suffix,
        error.DeclarationBufferFull => prefix ++ "declarations" ++ suffix,
        error.ReferenceBufferFull => prefix ++ "references" ++ suffix,
        error.TableBufferFull => prefix ++ "records" ++ suffix,
    };
}

fn add_diagnostics(sink: *Sink, unit: *const Unit) void {
    assert(unit.diagnostics.len > 0);
    const path = unit.path_text();
    for (unit.diagnostics) |diagnostic| {
        const at = diagnostic.position;
        const place: ?story_diagnostics.Place = if (at.is_none()) null else place: {
            const position = unit.position(at);
            break :place .{ .line = position.line, .column = position.column };
        };
        const code: story_diagnostics.Code = .of_unit(diagnostic.code_of());
        sink.add(path, code, place, unit.strings.get(diagnostic.message));
    }
    sink.add_dropped(unit.diagnostics_dropped);
}

/// In a folder story, story tags and notes stand at the top of `story.krt` only (spec
/// §13.2.4.1): a unit can't tell whether a file at the root is a single-file story, so the
/// import says, at the first of them. Whether it said so.
fn check_story_tags(sink: *Sink, file: File, unit: *const Unit) bool {
    assert(file.kind == .script);
    const tags = unit.tables.story_tags;
    const notes = unit.tables.story_notes;
    if (tags.len == 0 and notes.len == 0) return false;
    // A unit in a subfolder says so itself (unit_placement.zig).
    if (story_files.depth_of(file.path) > 0) return false;
    if (std.mem.eql(u8, file.path, "story.krt") or std.mem.eql(u8, file.path, "story.kreate")) {
        return false;
    }
    var first: ?unit_module.Position = null;
    if (tags.len > 0) first = unit.position(tags[0].position);
    if (notes.len > 0) {
        const note = unit.position(notes[0].position);
        if (first == null or note.offset < first.?.offset) first = note;
    }
    const position = first.?;
    const message = "story tags and notes stand at the top of 'story.krt' only";
    sink.add(file.path, .placement, .{ .line = position.line, .column = position.column }, message);
    return true;
}
