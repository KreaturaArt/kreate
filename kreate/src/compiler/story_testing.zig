//! The link, for tests: a story's files imported and linked (story_link.zig), each in memory
//! from the testing allocator, and what the link worked out written as text.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const limits = @import("core").limits;
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_types = @import("story_types.zig");
const story_starting = @import("story_starting.zig");
const story_link = @import("story_link.zig");
const story_dump_linked = @import("story_dump_linked.zig");
const story_cue_table = @import("story_cue_table.zig");
const story_notes = @import("story_notes.zig");
const story_linked = @import("story_linked.zig");
const translation_units = @import("translation_units.zig");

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

/// One mend: the edit the first diagnostic that has one carries, applied to its file. Null when
/// none does.
pub fn mend(arena: std.mem.Allocator, entries: []const Entry) !?[]const Entry {
    assert(entries.len > 0);
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    if (!imported.failed()) try check_imported(&imported, .{});
    const edit = for (imported.sink.list()) |diagnostic| {
        if (diagnostic.nearly orelse diagnostic.addition) |edit| break edit;
    } else return null;
    const mended = try arena.dupe(Entry, entries);
    for (mended) |*entry| {
        if (!std.mem.eql(u8, entry.path, edit.path)) continue;
        entry.bytes = try std.mem.concat(arena, u8, &.{
            entry.bytes[0..edit.start], edit.text, entry.bytes[edit.end..],
        });
        return mended;
    }
    return error.TestUnexpectedResult;
}

/// Takes each edit offered, then expects the files that changed and what is still told.
pub fn expect_mended(story: []const Entry, expected: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var mended = story;
    const mends_max = 32;
    for (0..mends_max) |_| {
        mended = try mend(arena.allocator(), mended) orelse break;
    } else return error.TestUnexpectedResult;
    var text: std.Io.Writer.Allocating = .init(arena.allocator());
    for (story, mended) |before, after| {
        if (std.mem.eql(u8, before.bytes, after.bytes)) continue;
        try text.writer.print("{s}:\n{s}", .{ after.path, after.bytes });
    }
    try text.writer.writeAll(try check_text(mended));
    try testing.expectEqualStrings(expected, text.written());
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
    linked: ?*std.Io.Writer = null,
    cues: ?*std.Io.Writer = null,
    notes: ?*std.Io.Writer = null,
    units: ?*std.Io.Writer = null,
};

fn check_imported(imported: *story_import.Imported, outputs: Outputs) !void {
    assert(!imported.failed());
    const allocator = testing.allocator;
    const memory = try aligned(story_link.memory_bytes(imported));
    defer allocator.free(memory);
    const linking = story_link.link(imported, memory);
    const tree = &linking.tree;
    if (outputs.types) |writer| {
        for (tree.declarations, linking.types) |declaration, the_type| {
            if (declaration.kind != .variable and declaration.kind != .function) continue;
            try writer.print("{s} ", .{tree.strings.get(declaration.name)});
            try story_types.write(writer, tree, the_type);
            try writer.writeAll("\n");
        }
    }
    if (outputs.linked) |writer| {
        if (linking.story) |*story| try story_dump_linked.write(story, writer);
    }
    if (outputs.cues) |writer| {
        if (linking.story) |*story| try story_cue_table.write_table(story, writer);
    }
    if (outputs.notes) |writer| {
        if (linking.story) |*story| try write_notes(story, writer);
    }
    if (outputs.units) |writer| {
        if (linking.story) |*story| try write_units(imported, story, writer);
    }
    const writer = outputs.values orelse return;
    // Starting values are worked out only for a story that links.
    const story = &(linking.story orelse return);
    const starting_memory = try aligned(story_starting.memory_bytes(tree));
    defer allocator.free(starting_memory);
    var env: story_starting.Env = .init(story, starting_memory);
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

/// Links `entries`, and writes the linked story's dump after the diagnostics, if any.
pub fn linked_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&linked_text_buffer);
    var linked: std.Io.Writer = .fixed(&linked_buffer);
    if (!imported.failed()) try check_imported(&imported, .{ .linked = &linked });
    try imported.sink.write(&writer);
    try writer.writeAll(linked.buffered());
    return writer.buffered();
}

var linked_buffer: [1024 * 1024]u8 = undefined;
var linked_text_buffer: [1024 * 1024 + 64 * 1024]u8 = undefined;

fn write_notes(story: *const story_linked.Linked, writer: *std.Io.Writer) !void {
    const allocator = testing.allocator;
    const marks = try allocator.alloc(u8, story.tree.declarations.len);
    defer allocator.free(marks);
    const notes = try allocator.alloc(story_notes.Note, story_notes.notes_count_max(story));
    defer allocator.free(notes);
    try story_notes.write_notes(story, story_notes.collect(story, marks, notes), writer);
}

/// Links `entries`, and writes the information list after the diagnostics, if any.
pub fn notes_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&linked_text_buffer);
    var notes: std.Io.Writer = .fixed(&linked_buffer);
    if (!imported.failed()) try check_imported(&imported, .{ .notes = &notes });
    try imported.sink.write(&writer);
    try writer.writeAll(notes.buffered());
    return writer.buffered();
}

/// Links `entries`, and writes the cue table after the diagnostics, if any.
pub fn cue_table_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&linked_text_buffer);
    var cues: std.Io.Writer = .fixed(&linked_buffer);
    if (!imported.failed()) try check_imported(&imported, .{ .cues = &cues });
    try imported.sink.write(&writer);
    try writer.writeAll(cues.buffered());
    return writer.buffered();
}

fn write_units(
    imported: *const story_import.Imported,
    story: *const story_linked.Linked,
    writer: *std.Io.Writer,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const files = imported.listing.files;
    const arena = arena_state.allocator();
    const units_max = limits.translation_units_max;
    const units = try translation_units.collect(arena, files, story, units_max);
    // A limit of one unit fewer refuses the story.
    if (units.list.len > 0) {
        const fewer: u32 = @intCast(units.list.len - 1);
        const refused = translation_units.collect(arena, files, story, fewer);
        try testing.expectError(error.TooManyUnits, refused);
    }
    try translation_units.write(&units, writer);
}

/// Links `entries`, and writes its translation units after the diagnostics, if any.
pub fn units_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&linked_text_buffer);
    var units: std.Io.Writer = .fixed(&linked_buffer);
    if (!imported.failed()) try check_imported(&imported, .{ .units = &units });
    try imported.sink.write(&writer);
    try writer.writeAll(units.buffered());
    return writer.buffered();
}
