//! kreate.link (link.zig, spec §11.3.7): every sample links in memory sized by the first
//! try, to the same image whatever its files' order; a broken story gives its diagnostics.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const link_module = @import("link.zig");

const File = link_module.File;
const Linking = link_module.Linking;
const alignment = std.mem.Alignment.fromByteUnits(link_module.alignment_max);

/// Links `files` in memory as large as the first try says, after one too small.
fn link_sized(arena: std.mem.Allocator, files: []const File) !Linking {
    var needed: u64 = 0;
    const small = try arena.alignedAlloc(u8, alignment, 64);
    try testing.expectError(error.MemoryTooSmall, link_module.link(files, small, &needed));
    try testing.expectEqual(link_module.memory_bytes_before_link(files), needed);
    const first = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    if (link_module.link(files, first, &needed)) |linking| {
        // A story that fails its import needs no memory to link.
        assert(linking.failed());
        return linking;
    } else |failure| try testing.expectEqual(error.MemoryTooSmall, failure);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    const linking = try link_module.link(files, memory, &needed);
    try testing.expect(needed <= memory.len);
    return linking;
}

fn image_of(arena: std.mem.Allocator, linking: Linking) ![]const u8 {
    const linked = linking.linked orelse return error.TestUnexpectedResult;
    const bytes = try arena.alloc(u8, @intCast(compiler.linked_image.image_bytes(linked)));
    var writer: std.Io.Writer = .fixed(bytes);
    try compiler.linked_image.write(linked, &writer);
    return writer.buffered();
}

test "every sample links in memory, to one image whatever its files' order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    for (compiler.sample_testing.sample_stories) |sample| {
        const path, _ = sample;
        const files = try compiler.story_walk.walk(io, arena, samples, path);
        const image = try image_of(arena, try link_sized(arena, files));
        const reversed = try arena.dupe(File, files);
        std.mem.reverse(File, reversed);
        const reversed_image = try image_of(arena, try link_sized(arena, reversed));
        try testing.expectEqualSlices(u8, image, reversed_image);
    }
}

test "a story that doesn't link gives its diagnostics, and no story" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const unresolved = "area a\ncue c\n    go nowhere\nend cue\nend area\n";
    const cases = [_]struct { []const File, []const u8 }{
        .{
            &.{.{ .path = "story.krt", .bytes = unresolved }},
            "story.krt:3:8: 'nowhere' is not declared\n",
        },
        .{
            &.{.{ .path = "story.krt", .bytes = "area a\n" }},
            "story.krt:1:1: no 'end area' closes this area; it ends at 2:1\n",
        },
    };
    for (cases) |case| {
        const files, const expected = case;
        const linking = try link_sized(arena, files);
        try testing.expect(linking.failed());
        var buffer: [1024]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try linking.write_diagnostics(&writer);
        try testing.expectEqualStrings(expected, writer.buffered());
    }
}
