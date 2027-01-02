//! Language packs made in memory (packs.zig): the cabin's German one, which loads.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const link_module = @import("link.zig");
const packs_module = @import("packs.zig");

const alignment = std.mem.Alignment.fromByteUnits(link_module.alignment_max);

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
    const linked = linking.linked.?;
    const untranslated = try packs.pack("de");
    try testing.expectEqual(null, untranslated.language_of(0));

    const path = "l10n/de.po";
    const catalog = try samples.readFileAlloc(io, "cabin/" ++ path, arena, .unlimited);
    const grammar_path = "l10n/de/grammar.ziggy";
    const grammar =
        try samples.readFileAlloc(io, "cabin/" ++ grammar_path, arena, .unlimited);
    const all = try std.mem.concat(arena, link_module.File, &.{ files, &.{
        .{ .path = path, .bytes = catalog },
        .{ .path = grammar_path, .bytes = grammar },
    } });
    try packs.init(testing.allocator, arena, all, &linking);
    const pack = try packs.pack("de");
    try testing.expectEqual(0, packs.remarks.items.len);
    for (linked.line_ids, pack.parts.lines) |id, line| {
        const has_id = id != compiler.story_line_ids.no_id;
        try testing.expectEqual(has_id, line.language == 0);
    }
    try testing.expect(pack.parts.data_texts.len > 0);
    try testing.expectEqual(1, pack.parts.overlays.len);
    // All of them, with the story, as a build's bundle gives them.
    const bundle = try packs.bundle();
    try testing.expectEqual(linked, bundle.linked);
    try testing.expectEqual(1, bundle.packs.len);
    const own = &bundle.packs[0].parts;
    try testing.expectEqualSlices(u8, pack.parts.overlay_bytes, own.overlay_bytes);
    try testing.expectEqual(2, bundle.files.len);
    try testing.expectEqualStrings("cast.ziggy", bundle.files[0].path);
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
