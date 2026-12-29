//! What the tests of line IDs share: a story's units, and its lock file as `kreate lines`
//! would write it.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_link = @import("story_link.zig");
const story_linked = @import("story_linked.zig");
const translation_units = @import("translation_units.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Units = translation_units.Units;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// The story of `entries`, which links.
pub fn link(arena: Allocator, entries: []const Entry) !*const story_linked.Linked {
    return (try link_imported(arena, entries))[1];
}

fn link_imported(
    arena: Allocator,
    entries: []const Entry,
) !struct { *story_import.Imported, *const story_linked.Linked } {
    const import_bytes: usize = @intCast(story_import.memory_bytes(entries));
    const imported = try arena.create(story_import.Imported);
    imported.* = story_import.import(entries, try arena.alignedAlloc(u8, alignment, import_bytes));
    if (!imported.failed()) {
        const link_bytes: usize = @intCast(story_link.memory_bytes(imported));
        const linking = try arena.create(story_link.Linking);
        linking.* = story_link.link(imported, try arena.alignedAlloc(u8, alignment, link_bytes));
        if (linking.story) |*linked| return .{ imported, linked };
    }
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try imported.sink.write(&writer);
    std.debug.print("the test story doesn't link:\n{s}", .{writer.buffered()});
    return error.TestUnexpectedResult;
}

/// The units of the story of `entries`, which links.
pub fn units_of(arena: Allocator, entries: []const Entry) !Units {
    return (try story_of(arena, entries)).units;
}

pub const Story = struct { files: []const story_files.File, units: Units };

/// The files and the units of the story of `entries`, which links.
pub fn story_of(arena: Allocator, entries: []const Entry) !Story {
    const imported, const linked = try link_imported(arena, entries);
    const files = imported.listing.files;
    const units_max = limits.translation_units_max;
    const units = try translation_units.collect(arena, files, linked, units_max);
    return .{ .files = files, .units = units };
}

/// `entries` without their lock file.
pub fn without_lock(arena: Allocator, entries: []const Entry) ![]const Entry {
    var kept: std.ArrayList(Entry) = .empty;
    for (entries) |entry| {
        if (!story_files.is_lock(entry.path)) try kept.append(arena, entry);
    }
    assert(kept.items.len > 0);
    return kept.items;
}

/// `entries`, which have no lock file, with the one a run writes; `before` is the story's
/// last one, or null.
pub fn with_lock(arena: Allocator, entries: []const Entry, before: ?[]const u8) ![]const Entry {
    var versions: [1]line_lock.Lock = undefined;
    if (before) |bytes| {
        var diagnostic: kreate_data.Diagnostic = .{};
        versions[0] = try line_lock.read(arena, bytes, &diagnostic);
    }
    for (entries) |entry| assert(!story_files.is_lock(entry.path));
    const units = try units_of(arena, entries);
    const result = try line_match.match(arena, &units, .{
        .versions = if (before == null) &.{} else &versions,
    });
    return with_bytes(arena, entries, try bytes_of(arena, &result.lock));
}

/// `entries` with a lock file of `bytes`.
pub fn with_bytes(arena: Allocator, entries: []const Entry, bytes: []const u8) ![]const Entry {
    const lock: Entry = .{ .path = line_lock.path, .bytes = bytes };
    const all = try std.mem.concat(arena, Entry, &.{ entries, &.{lock} });
    assert(lock_of(all).len == bytes.len);
    return all;
}

/// The bytes of the lock file that `entries` have.
pub fn lock_of(entries: []const Entry) []const u8 {
    for (entries) |entry| {
        if (story_files.is_lock(entry.path)) return entry.bytes;
    }
    unreachable;
}

/// `lock` as a run writes it.
pub fn bytes_of(arena: Allocator, lock: *const line_lock.Lock) ![]const u8 {
    var writer: std.Io.Writer.Allocating = .init(arena);
    try line_lock.write(lock, &writer.writer);
    return writer.written();
}
