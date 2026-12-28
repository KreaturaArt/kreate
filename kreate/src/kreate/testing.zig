//! What the kreate module's tests share: stories linked from the samples or from text, and
//! a story made from one, each in memory from an arena.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const Linked = compiler.story_linked.Linked;
const Entry = compiler.story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

/// The sample story at `path` under `../samples/`, linked.
pub fn link_sample(arena: std.mem.Allocator, path: []const u8) !*const Linked {
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const entries = try compiler.story_walk.walk(io, arena, samples, path);
    return link(arena, entries);
}

/// The story of `entries`, linked: a test story must link without a diagnostic.
pub fn link(arena: std.mem.Allocator, entries: []const Entry) !*const Linked {
    assert(entries.len > 0);
    const import_bytes = compiler.story_import.memory_bytes(entries);
    const import_memory = try arena.alignedAlloc(u8, alignment, @intCast(import_bytes));
    const imported = try arena.create(compiler.story_import.Imported);
    imported.* = compiler.story_import.import(entries, import_memory);
    if (!imported.failed()) {
        const link_bytes = compiler.story_link.memory_bytes(imported);
        const link_memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
        const linking = compiler.story_link.link(imported, link_memory);
        if (linking.story) |story| {
            const linked = try arena.create(Linked);
            linked.* = story;
            return linked;
        }
    }
    var buffer: [16 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try imported.sink.write(&writer);
    std.debug.print("the test story doesn't link:\n{s}", .{writer.buffered()});
    return error.TestUnexpectedResult;
}

/// A new story of `linked`, bound to `host`.
pub fn story_of(arena: std.mem.Allocator, linked: *const Linked, host: Host) !*Story {
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(Story.memory_bytes(linked)));
    const story = try arena.create(Story);
    story.* = try .init(linked, memory, host);
    return story;
}

/// A new story of the one file `story.krt` holding `source`.
pub fn story_from(arena: std.mem.Allocator, source: []const u8, host: Host) !*Story {
    const entries = try arena.dupe(Entry, &.{.{ .path = "story.krt", .bytes = source }});
    return story_of(arena, try link(arena, entries), host);
}
