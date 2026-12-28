//! The linked story's image (linked_image.zig): every sample story round-trips through it.

const std = @import("std");
const testing = std.testing;
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_link = @import("story_link.zig");
const story_walk = @import("story_walk.zig");
const story_dump_linked = @import("story_dump_linked.zig");
const story_tree_test = @import("story_tree_test.zig");
const linked_image = @import("linked_image.zig");

const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

test "every sample story round-trips through its image, the same bytes every time" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    for (story_tree_test.sample_stories) |sample| {
        const entries = try story_walk.walk(io, arena, samples, sample[0]);
        const import_bytes = story_import.memory_bytes(entries);
        const import_memory = try arena.alignedAlloc(u8, alignment, @intCast(import_bytes));
        var imported = story_import.import(entries, import_memory);
        const link_bytes = story_link.memory_bytes(&imported);
        const link_memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
        const linking = story_link.link(&imported, link_memory);
        const linked = &(linking.story orelse return error.TestUnexpectedResult);

        var image: std.Io.Writer.Allocating = .init(arena);
        try linked_image.write(linked, &image.writer);
        const bytes = image.written();
        try testing.expectEqual(linked_image.image_bytes(linked), bytes.len);
        var again: std.Io.Writer.Allocating = .init(arena);
        try linked_image.write(linked, &again.writer);
        try testing.expectEqualSlices(u8, bytes, again.written());

        // A second link, into memory of other leftover bytes, writes the same image.
        const other_memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
        @memset(other_memory, 0x55);
        const other_linking = story_link.link(&imported, other_memory);
        var other: std.Io.Writer.Allocating = .init(arena);
        try linked_image.write(&other_linking.story.?, &other.writer);
        try testing.expectEqualSlices(u8, bytes, other.written());

        const load_bytes = try linked_image.load_memory_bytes(bytes);
        const load_memory = try arena.alignedAlloc(u8, alignment, @intCast(load_bytes));
        const loaded = try linked_image.load_trusted(bytes, load_memory);
        var expected: std.Io.Writer.Allocating = .init(arena);
        try story_dump_linked.write(linked, &expected.writer);
        var actual: std.Io.Writer.Allocating = .init(arena);
        try story_dump_linked.write(&loaded, &actual.writer);
        try testing.expectEqualStrings(expected.written(), actual.written());
        var rewritten: std.Io.Writer.Allocating = .init(arena);
        try linked_image.write(&loaded, &rewritten.writer);
        try testing.expectEqualSlices(u8, bytes, rewritten.written());
    }
}
