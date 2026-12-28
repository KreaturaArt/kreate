//! The link so far, for tests: a story's files imported, their tree built, its names
//! resolved and checked, its starting values' reach checked, its paths into data followed,
//! and its paths for the host resolved. Each step's memory comes from the testing allocator.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");
const story_routines = @import("story_routines.zig");
const story_reach = @import("story_reach.zig");
const story_documents = @import("story_documents.zig");
const story_paths = @import("story_paths.zig");
const story_references = @import("story_references.zig");

const Entry = story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

var diagnostics_buffer: [64 * 1024]u8 = undefined;

fn aligned(bytes: u64) ![]align(memory_carver.alignment_max) u8 {
    assert(bytes > 0);
    return testing.allocator.alignedAlloc(u8, alignment, @intCast(bytes));
}

/// Links `entries` as far as the linker goes: every diagnostic.
pub fn check_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&diagnostics_buffer);
    if (!imported.failed()) try check_imported(&imported);
    try imported.sink.write(&writer);
    return writer.buffered();
}

fn check_imported(imported: *story_import.Imported) !void {
    assert(!imported.failed());
    const allocator = testing.allocator;
    const sink = &imported.sink;
    const tree_memory = try aligned(story_tree.memory_bytes(imported));
    defer allocator.free(tree_memory);
    const tree = story_tree.build(imported, tree_memory, sink);
    const resolve_memory = try aligned(story_resolve.memory_bytes(imported));
    defer allocator.free(resolve_memory);
    const resolved = story_resolve.resolve(imported, &tree, resolve_memory, sink);
    const forms_memory = try aligned(story_forms.memory_bytes(&tree));
    defer allocator.free(forms_memory);
    const facts = story_forms.check(imported, &tree, &resolved, forms_memory, sink);
    const routines_memory = try aligned(story_routines.memory_bytes(&tree, &resolved));
    defer allocator.free(routines_memory);
    story_routines.check(imported, &tree, &resolved, routines_memory, sink);
    const reach_memory = try aligned(story_reach.memory_bytes(imported, &tree));
    defer allocator.free(reach_memory);
    story_reach.check(imported, &tree, &resolved, reach_memory, sink);
    const documents_memory = try aligned(story_documents.memory_bytes(imported, &tree));
    defer allocator.free(documents_memory);
    const documents = story_documents.read(imported, &tree, documents_memory);
    story_paths.check(imported, &tree, &resolved, facts, &documents, sink);
    story_references.check(imported, &tree, &documents, sink);
}

pub fn expect_diagnostics(entries: []const Entry, expected: []const u8) !void {
    assert(entries.len > 0);
    try testing.expectEqualStrings(expected, try check_text(entries));
}
