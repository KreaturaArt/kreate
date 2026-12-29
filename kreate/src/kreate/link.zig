//! A story linked in memory from its files' bytes (spec §11.3.7, §12.5.1): what a dev build
//! and the editor do, with the import and the link of the `compiler` module behind one
//! call. The caller reserves one block of memory once, at startup, and links into it again
//! on every reload; nothing else allocates. The same files give the same linked story,
//! whatever their order, byte for byte the image `kreate build` writes.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");

const memory_carver = compiler.memory_carver;
const story_import = compiler.story_import;
const story_link = compiler.story_link;
const Carver = memory_carver.Carver;
const Imported = story_import.Imported;
const Linked = compiler.story_linked.Linked;

/// A story's file: its path from the story's root, and its bytes.
pub const File = compiler.story_files.Entry;

pub const alignment_max = memory_carver.alignment_max;

pub const Error = error{
    /// The block is too small for these files: `link`'s `needed` says how much it needs at
    /// least.
    MemoryTooSmall,
};

/// What a link gave: the story, or the diagnostics that kept it from linking.
pub const Linking = struct {
    /// The files, imported, with the diagnostics of the import and the link.
    imported: *const Imported,
    /// The story, or null when a diagnostic was reported.
    linked: ?*const Linked,
    /// Each declaration's type as far as the link knows it, for the tools: empty when the
    /// story has none.
    types: []const compiler.story_types.Type = &.{},

    pub fn failed(linking: *const Linking) bool {
        assert(linking.linked != null or linking.imported.failed() or
            linking.imported.sink.total() > 0);
        return linking.linked == null;
    }

    /// Every diagnostic, a line each, in file order (spec §13.2).
    pub fn write_diagnostics(
        linking: *const Linking,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        try linking.imported.sink.write(writer);
    }
};

/// The bytes the records and the import of `files` take: `link` needs this much, and the
/// link's own memory after it.
pub fn memory_bytes_before_link(files: []const File) u64 {
    assert(files.len > 0);
    var carver: Carver = .counting_only;
    _ = carver.take(Imported, 1);
    _ = carver.take(Linked, 1);
    _ = carver.take_aligned_bytes(story_import.memory_bytes(files));
    assert(carver.used > 0);
    return carver.used;
}

/// Imports and links `files` in `memory`. The result lives in `memory`, which the caller
/// keeps as long as it plays the story. When `memory` is too small, `needed` is the bytes
/// it needs at least: all of them when the import fit, the import's alone when it didn't.
// lint: allow recursion: `story_link.link` is the compiler's, not this file's `link`.
pub fn link(
    files: []const File,
    memory: []align(alignment_max) u8,
    needed: *u64,
) Error!Linking {
    assert(files.len > 0);
    const before_link = memory_bytes_before_link(files);
    needed.* = before_link;
    if (memory.len < before_link) return error.MemoryTooSmall;
    var carver: Carver = .init(memory);
    const imported = &carver.take(Imported, 1)[0];
    const linked = &carver.take(Linked, 1)[0];
    const import_memory = carver.take_aligned_bytes(story_import.memory_bytes(files));
    imported.* = story_import.import(files, import_memory);
    if (imported.failed()) return .{ .imported = imported, .linked = null };

    const link_bytes = story_link.memory_bytes(imported);
    var rest = carver.rest();
    // The rest starts where the import ends, aligned: no later than `before_link`.
    const rest_start = memory.len - rest.memory.len;
    assert(rest_start <= before_link);
    needed.* = rest_start + link_bytes;
    if (rest.memory.len < link_bytes) return error.MemoryTooSmall;
    const linking = story_link.link(imported, rest.take_aligned_bytes(link_bytes));
    const story = linking.story orelse {
        assert(imported.sink.total() > 0);
        return .{ .imported = imported, .linked = null };
    };
    assert(imported.sink.total() == 0);
    linked.* = story;
    return .{ .imported = imported, .linked = linked, .types = linking.types };
}
