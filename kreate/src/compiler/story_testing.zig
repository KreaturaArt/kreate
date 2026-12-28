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
const story_types = @import("story_types.zig");
const story_starting = @import("story_starting.zig");
const story_keys = @import("story_keys.zig");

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
    if (!imported.failed()) try check_imported(&imported, .{});
    try imported.sink.write(&writer);
    return writer.buffered();
}

/// Links `entries`, and writes each variable's and function's type, a line each, after the
/// diagnostics, if any.
pub fn types_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&diagnostics_buffer);
    var types: std.Io.Writer = .fixed(&types_buffer);
    if (!imported.failed()) try check_imported(&imported, .{ .types = &types });
    try imported.sink.write(&writer);
    try writer.writeAll(types.buffered());
    return writer.buffered();
}

var types_buffer: [16 * 1024]u8 = undefined;

/// What a check writes besides its diagnostics.
const Outputs = struct {
    types: ?*std.Io.Writer = null,
    values: ?*std.Io.Writer = null,
};

fn check_imported(imported: *story_import.Imported, outputs: Outputs) !void {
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
    const ends = try allocator.alloc(story_paths.PathEnd, resolved.resolutions.len);
    defer allocator.free(ends);
    story_paths.check(imported, &tree, &resolved, facts, &documents, ends, sink);
    story_references.check(imported, &tree, &documents, sink);
    const types_memory = try aligned(story_types.memory_bytes(imported, &tree));
    defer allocator.free(types_memory);
    const types = story_types.work_out(
        imported,
        &tree,
        &resolved,
        facts,
        &documents,
        ends,
        types_memory,
    );
    story_paths.check_variables(imported, &tree, &resolved, facts, &documents, types, ends, sink);
    const reader: story_types.Reader = .{
        .imported = imported,
        .tree = &tree,
        .resolved = &resolved,
        .documents = &documents,
        .ends = ends,
        .types = types,
    };
    const keys_memory = try aligned(story_keys.memory_bytes(imported));
    defer allocator.free(keys_memory);
    story_keys.check(imported, &reader, facts, keys_memory, sink);
    if (outputs.types) |writer| {
        for (tree.declarations, types) |declaration, the_type| {
            if (declaration.kind != .variable and declaration.kind != .function) continue;
            try writer.print("{s} ", .{tree.strings.get(declaration.name)});
            try story_types.write(writer, &tree, the_type);
            try writer.writeAll("\n");
        }
    }
    const writer = outputs.values orelse return;
    // Starting values are worked out only for a story that links.
    if (sink.total() > 0) return;
    const starting_memory = try aligned(story_starting.memory_bytes(&tree));
    defer allocator.free(starting_memory);
    var env: story_starting.Env =
        .init(imported, &tree, &resolved, &documents, ends, starting_memory);
    try story_starting.write(&env, writer);
}

/// Links `entries`, and writes each folder's and character's starting value on the shipped
/// data, a line each, after the diagnostics, if any.
pub fn values_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&diagnostics_buffer);
    var starting: std.Io.Writer = .fixed(&types_buffer);
    if (!imported.failed()) try check_imported(&imported, .{ .values = &starting });
    try imported.sink.write(&writer);
    try writer.writeAll(starting.buffered());
    return writer.buffered();
}

pub fn expect_values(entries: []const Entry, expected: []const u8) !void {
    assert(entries.len > 0);
    try testing.expectEqualStrings(expected, try values_text(entries));
}

pub fn expect_types(entries: []const Entry, expected: []const u8) !void {
    assert(entries.len > 0);
    try testing.expectEqualStrings(expected, try types_text(entries));
}

pub fn expect_diagnostics(entries: []const Entry, expected: []const u8) !void {
    assert(entries.len > 0);
    try testing.expectEqualStrings(expected, try check_text(entries));
}
