//! A story imported (spec §13.2): its files (story_files.zig) and each script's unit (M2), the
//! first step of a link. A unit with diagnostics gives the story its diagnostics, in file
//! order, and keeps nothing else, as such a story doesn't link. A unit without keeps its image
//! (unit_image.zig), which the link views in place.
//!
//! The caller gives one block of memory of `memory_bytes(entries)` bytes, sized from the
//! files' sizes, and nothing is allocated. The entries' paths and bytes must outlive the
//! import.
//!
//! A tool that imports a story again and again (kreate's language server) keeps each script's
//! image (`import_script`) and imports the story from them (`import_kept`): only the scripts
//! that changed are read, and what comes of it is the same.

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

/// A script's image, aligned as `unit_image.view_trusted` wants it.
pub const Image = []align(unit_image.section_alignment) const u8;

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

/// The last unit of an import, when it isn't the story's (story_beside.zig): the place of the
/// story its names are looked up from, a declaration or `story_tree.none`, and its folder.
pub const Beside = struct { scope: u32, folder: u32 };

pub const Imported = struct {
    listing: story_files.Listing,
    /// The units without diagnostics, in file order.
    units: []const UnitImage,
    images: []align(unit_image.section_alignment) const u8,
    sink: Sink,
    beside: ?Beside = null,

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
        return unit_image.view_again(bytes);
    }
};

/// How long each buffer of an import is, from its entries' sizes and the images kept of them.
/// A file too long for a story builds no unit, so it needs none.
const Lengths = struct {
    entries: u32,
    scripts: u32,
    script_bytes_max: u32,
    image_bytes: u64,

    fn of(entries: []const Entry, kept: []const ?Image) Lengths {
        assert(kept.len == 0 or kept.len == entries.len);
        var lengths: Lengths = .{
            .entries = @intCast(entries.len),
            .scripts = 0,
            .script_bytes_max = 0,
            .image_bytes = 0,
        };
        for (entries, 0..) |entry, index| {
            if (story_files.kind_of(entry.path) != .script) continue;
            if (entry.bytes.len > limits.file_bytes_max) continue;
            const bytes: u32 = @intCast(entry.bytes.len);
            lengths.scripts += 1;
            if (kept.len > 0) if (kept[index]) |image| {
                assert(image.len % unit_image.section_alignment == 0);
                lengths.image_bytes += image.len;
                continue;
            };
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
    const lengths: Lengths = .of(entries, &.{});
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, lengths);
    _ = unit_build.Buffers.carve(&carver, .of(lengths.script_bytes_max));
    assert(carver.used >= lengths.image_bytes);
    return carver.used;
}

/// The bytes of memory `import_kept` needs beside those to build a script in.
pub fn memory_bytes_kept(entries: []const Entry, kept: []const ?Image) u64 {
    assert(kept.len == entries.len);
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, .of(entries, kept));
    return carver.used;
}

/// The bytes of memory it takes to build the unit of a script of `script_bytes`, or a shorter
/// one.
pub fn build_memory_bytes(script_bytes: u32) u64 {
    assert(script_bytes <= limits.file_bytes_max);
    var carver: Carver = .counting_only;
    _ = unit_build.Buffers.carve(&carver, .of(script_bytes));
    return carver.used;
}

/// The story of `entries`, imported into `memory`, which is `memory_bytes(entries)` long.
pub fn import(entries: []const Entry, memory: []align(memory_carver.alignment_max) u8) Imported {
    assert(memory.len >= memory_bytes(entries));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, .of(entries, &.{}));
    return import_into(entries, &.{}, buffers, carver.rest());
}

/// As `import`, but a script that has its image in `kept`, beside its entry, isn't built
/// again: the image is one that `import_script` gave for the same path, bytes and story
/// shape. The others are built in `build_memory`, `build_memory_bytes` long for the longest,
/// which nothing of the result lives in.
pub fn import_kept(
    entries: []const Entry,
    kept: []const ?Image,
    memory: []align(memory_carver.alignment_max) u8,
    build_memory: []align(memory_carver.alignment_max) u8,
) Imported {
    assert(memory.len >= memory_bytes_kept(entries, kept));
    const lengths: Lengths = .of(entries, kept);
    assert(build_memory.len >= build_memory_bytes(lengths.script_bytes_max));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, lengths);
    return import_into(entries, kept, buffers, .init(build_memory));
}

/// The unit's image of one script of a story, written to `image_memory`,
/// `unit_image.image_bytes_max` long for it; or null, with its diagnostics in `sink`. What is
/// wrong with a file's size or path the story says, when it is imported.
pub fn import_script(
    entry: Entry,
    shape: story_files.Shape,
    sink: *Sink,
    build_memory: []align(memory_carver.alignment_max) u8,
    image_memory: []align(memory_carver.alignment_max) u8,
) ?Image {
    assert(story_files.kind_of(entry.path) == .script);
    if (entry.bytes.len > limits.file_bytes_max) return null;
    if (entry.path.len > unit_module.path_bytes_max) return null;
    assert(build_memory.len >= build_memory_bytes(@intCast(entry.bytes.len)));
    assert(image_memory.len >= unit_image.image_bytes_max(@intCast(entry.bytes.len)));
    const file: File = .{ .path = entry.path, .bytes = entry.bytes, .kind = .script };
    const images: Images = .{ .bytes = image_memory, .used = 0 };
    const image = add_unit(sink, shape, file, .init(build_memory), images) orelse return null;
    return @alignCast(image_memory[0..@intCast(image.end)]);
}

fn import_into(
    entries: []const Entry,
    kept: []const ?Image,
    buffers: Buffers,
    build_memory: Carver,
) Imported {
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
        const images: Images = .{ .bytes = buffers.images, .used = images_used };
        const shape = imported.listing.shape;
        const image = if (kept_image(entries, kept, file.path)) |found|
            images.add(found)
        else
            add_unit(&imported.sink, shape, file, build_memory, images) orelse continue;
        buffers.units[units_count] = .{
            .file = @intCast(index),
            .start = image.start,
            .end = image.end,
        };
        units_count += 1;
        images_used = image.end;
        // `Imported.unit` views it again and again, and checks it no more.
        const bytes = buffers.images[@intCast(image.start)..@intCast(image.end)];
        _ = unit_image.view_trusted(@alignCast(bytes)) catch unreachable;
    }
    imported.units = buffers.units[0..units_count];
    assert(images_used <= buffers.images.len);
    return imported;
}

/// The image kept of the file at `path`. The listing has the files in another order than the
/// entries, which a tool gives in no order.
fn kept_image(entries: []const Entry, kept: []const ?Image, path: []const u8) ?Image {
    if (kept.len == 0) return null;
    assert(kept.len == entries.len);
    for (entries, kept) |entry, image| {
        if (entry.path.ptr == path.ptr) return image;
    }
    unreachable;
}

const Range = struct { start: u64, end: u64 };

const Images = struct {
    bytes: []align(unit_image.section_alignment) u8,
    used: u64,

    /// Copies a kept image after those used.
    fn add(images: Images, image: Image) Range {
        assert(images.used % unit_image.section_alignment == 0);
        assert(image.len % unit_image.section_alignment == 0);
        const end = images.used + image.len;
        @memcpy(images.bytes[@intCast(images.used)..@intCast(end)], image);
        return .{ .start = images.used, .end = end };
    }
};

/// Builds `file`'s unit in `build_memory`, which every file takes from its start, and writes
/// its image after the `images` used, or gives its diagnostics to `sink` and null.
fn add_unit(
    sink: *Sink,
    shape: story_files.Shape,
    file: File,
    build_memory: Carver,
    images: Images,
) ?Range {
    assert(file.kind == .script);
    assert(images.used % unit_image.section_alignment == 0);
    var carver = build_memory;
    const buffers: unit_build.Buffers = .carve(&carver, .of(@intCast(file.bytes.len)));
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
