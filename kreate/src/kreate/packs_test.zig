//! Language packs made in memory (packs.zig): the cabin's German one, which loads.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const link_module = @import("link.zig");
const packs_module = @import("packs.zig");

const alignment = std.mem.Alignment.fromByteUnits(link_module.alignment_max);
const pack_image = compiler.pack_image;

test "the cabin's pack is made from its files' bytes, and every line of it is German" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const files = try compiler.story_walk.walk(io, arena, samples, "cabin");
    const linking = try link(arena, files);
    var packs: packs_module.Packs = undefined;

    // Without its catalog the pack has the source's lines.
    try packs.init(testing.allocator, arena, files, &linking);
    const untranslated = try loaded(arena, &linking, try packs.pack_bytes("de"));
    try testing.expectEqual(null, untranslated.language_of(0));

    const path = "l10n/de.po";
    const catalog = try samples.readFileAlloc(io, "cabin/" ++ path, arena, .unlimited);
    const all = try std.mem.concat(arena, link_module.File, &.{
        files, &.{.{ .path = path, .bytes = catalog }},
    });
    try packs.init(testing.allocator, arena, all, &linking);
    const pack = try loaded(arena, &linking, try packs.pack_bytes("de"));
    try testing.expectEqual(0, packs.remarks.items.len);
    const linked = linking.linked.?;
    for (linked.line_ids, pack.parts.lines) |id, line| {
        const has_id = id != compiler.story_line_ids.no_id;
        try testing.expectEqual(has_id, line.language == 0);
    }
    try testing.expect(pack.parts.data_texts.len > 0);
    try testing.expectError(error.LanguageUnknown, packs.pack_bytes("en"));
    try testing.expectError(error.LanguageUnknown, packs.pack_bytes("fr"));
}

fn link(arena: std.mem.Allocator, files: []const link_module.File) !link_module.Linking {
    var needed = link_module.memory_bytes_before_link(files);
    var memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    return link_module.link(files, memory, &needed) catch {
        memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        return link_module.link(files, memory, &needed);
    };
}

fn loaded(
    arena: std.mem.Allocator,
    linking: *const link_module.Linking,
    bytes: []const u8,
) !pack_image.Pack {
    const linked = linking.linked.?;
    const size = try pack_image.load_memory_bytes(linked, bytes);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    return pack_image.load(linked, bytes, memory);
}
