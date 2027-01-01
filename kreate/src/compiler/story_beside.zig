//! A script that a tool links beside a linked story's units (spec §11.4.6): the expressions
//! that are asked of a story that plays. It is the last of the units, so each record of the
//! story keeps its index, and what the story's state holds under one is read by what is linked
//! here. The story's units are copied as they are: only the tool's script is read.
//!
//! The script's names are looked up from a place of the story, an area or the root, though it
//! stands in neither. It has functions alone, so it gives the story no state and no line.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const memory_carver = @import("memory_carver.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const unit_image = @import("unit_image.zig");

const Beside = story_import.Beside;
const Carver = memory_carver.Carver;
const File = story_files.File;
const Imported = story_import.Imported;
const UnitImage = story_import.UnitImage;

/// Where its diagnostics stand. The story's files are found by their sorted paths, so this one
/// sorts last: no path in UTF-8 has its first byte.
pub const path = "\xffexpressions.krt";

/// The place of the story that the script's names are looked up from: an area's declaration,
/// or `none` for the root.
pub fn place_of(tree: *const story_tree.Tree, area: u32) Beside {
    if (area == story_tree.none) return .{ .scope = area, .folder = 0 };
    assert(tree.declarations[area].kind == .area);
    return .{ .scope = area, .folder = tree.declarations[area].folder };
}

const Buffers = struct {
    files: []File,
    units: []UnitImage,
    diagnostics: story_diagnostics.Buffers,
    images: []align(unit_image.section_alignment) u8,
    image: []align(memory_carver.alignment_max) u8,
    build: []align(memory_carver.alignment_max) u8,

    fn carve(carver: *Carver, story: *const Imported, script_bytes: u32) Buffers {
        const image_bytes = unit_image.image_bytes_max(script_bytes);
        return .{
            .files = carver.take(File, story.listing.files.len + 1),
            .units = carver.take(UnitImage, story.units.len + 1),
            .diagnostics = .carve(carver),
            .images = carver.take_aligned_bytes(images_bytes(story) + image_bytes),
            .image = carver.take_aligned_bytes(image_bytes),
            .build = carver.take_aligned_bytes(story_import.build_memory_bytes(script_bytes)),
        };
    }
};

/// The bytes of the images of `story`'s units, which follow one another.
fn images_bytes(story: *const Imported) u64 {
    if (story.units.len == 0) return 0;
    return story.units[story.units.len - 1].end;
}

/// The bytes of memory `import` needs for a script of `script_bytes`.
pub fn memory_bytes(story: *const Imported, script_bytes: u32) u64 {
    assert(script_bytes <= limits.file_bytes_max);
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, story, script_bytes);
    return carver.used;
}

/// The bytes of memory `read_alone` needs for a script of `script_bytes`.
pub fn read_memory_bytes(script_bytes: u32) u64 {
    assert(script_bytes <= limits.file_bytes_max);
    var carver: Carver = .counting_only;
    _ = Alone.carve(&carver, script_bytes);
    return carver.used;
}

const Alone = struct {
    diagnostics: story_diagnostics.Buffers,
    image: []align(memory_carver.alignment_max) u8,
    build: []align(memory_carver.alignment_max) u8,

    fn carve(carver: *Carver, script_bytes: u32) Alone {
        return .{
            .diagnostics = .carve(carver),
            .image = carver.take_aligned_bytes(unit_image.image_bytes_max(script_bytes)),
            .build = carver.take_aligned_bytes(story_import.build_memory_bytes(script_bytes)),
        };
    }
};

/// The diagnostics of `script` read on its own, without a story, in `memory`,
/// `read_memory_bytes` long.
pub fn read_alone(
    script: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
) story_diagnostics.Sink {
    assert(memory.len >= read_memory_bytes(@intCast(script.len)));
    var carver: Carver = .init(memory);
    const buffers: Alone = .carve(&carver, @intCast(script.len));
    var sink: story_diagnostics.Sink = .init(buffers.diagnostics);
    const entry: story_files.Entry = .{ .path = path, .bytes = script };
    const shape: story_files.Shape = .single_file;
    _ = story_import.import_script(entry, shape, &sink, buffers.build, buffers.image);
    return sink;
}

/// `story`, which linked, with `script` beside its units, in `memory`, `memory_bytes` long. Both
/// must outlive the result. A script that doesn't read has its diagnostics there, by `path`.
pub fn import(
    story: *const Imported,
    script: []const u8,
    beside: Beside,
    memory: []align(memory_carver.alignment_max) u8,
) Imported {
    assert(!story.failed() and story.beside == null);
    assert(memory.len >= memory_bytes(story, @intCast(script.len)));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, story, @intCast(script.len));
    const files_count: u32 = @intCast(story.listing.files.len);
    const units_count: u32 = @intCast(story.units.len);
    @memcpy(buffers.files[0..files_count], story.listing.files);
    for (story.listing.files) |file| assert(std.mem.lessThan(u8, file.path, path));
    buffers.files[files_count] = .{ .path = path, .bytes = script, .kind = .script };
    var imported: Imported = .{
        .listing = story.listing,
        .units = buffers.units[0..0],
        .images = buffers.images,
        .sink = .init(buffers.diagnostics),
        .beside = beside,
    };
    imported.listing.files = buffers.files;
    const entry: story_files.Entry = .{ .path = path, .bytes = script };
    const shape = story.listing.shape;
    const image = story_import.import_script(
        entry,
        shape,
        &imported.sink,
        buffers.build,
        buffers.image,
    ) orelse {
        assert(imported.failed());
        return imported;
    };
    const start = images_bytes(story);
    const end = start + image.len;
    @memcpy(buffers.images[0..@intCast(start)], story.images[0..@intCast(start)]);
    @memcpy(buffers.images[@intCast(start)..@intCast(end)], image);
    @memcpy(buffers.units[0..units_count], story.units);
    buffers.units[units_count] = .{ .file = files_count, .start = start, .end = end };
    imported.units = buffers.units;
    return imported;
}
