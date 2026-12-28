//! The keys of the story's state (story_state_keys.zig, spec §8.11.1): test stories'
//! entries, sorted, each written with its key.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_link = @import("story_link.zig");
const story_state_keys = @import("story_state_keys.zig");

const Entry = story_files.Entry;
const Owners = story_state_keys.Owners;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// The keys of the story of `entries`, sorted, a line each.
fn keys_text(arena: std.mem.Allocator, entries: []const Entry) ![]const u8 {
    const owned = try arena.dupe(Entry, entries);
    const import_bytes = story_import.memory_bytes(owned);
    const import_memory = try arena.alignedAlloc(u8, alignment, @intCast(import_bytes));
    const imported = try arena.create(story_import.Imported);
    imported.* = story_import.import(owned, import_memory);
    if (imported.failed()) return error.TestUnexpectedResult;
    const link_bytes = story_link.memory_bytes(imported);
    const link_memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
    const linked = &(story_link.link(imported, link_memory).story orelse
        return error.TestUnexpectedResult);
    const tables = &linked.tables;
    const declarations: u32 = @intCast(linked.tree.declarations.len);
    var counting: memory_carver.Carver = .counting_only;
    const counts = Owners.counts_of(tables, declarations);
    _ = Owners.carve(&counting, counts);
    const owners_memory = try arena.alignedAlloc(u8, alignment, @intCast(counting.used));
    var carver: memory_carver.Carver = .init(owners_memory);
    const owners = Owners.carve(&carver, counts);
    owners.find(tables);
    const sorted = try arena.alloc(story_state_keys.Entry, story_state_keys.entries_count(tables));
    story_state_keys.sort_entries(&linked.tree, tables, &owners, sorted);
    var text: std.Io.Writer.Allocating = .init(arena);
    for (sorted) |entry| {
        try text.writer.print("{t} ", .{entry.kind_of()});
        try story_state_keys.write_key(&linked.tree, tables, &owners, entry, &text.writer);
        try text.writer.writeAll("\n");
    }
    return text.written();
}

test "the title stand-in is Wyhash over the cue's path, a zero byte and the title" {
    const stand_in = story_state_keys.title_stand_in("market.square.greet", "? Buy a fish");
    var hasher: std.hash.Wyhash = .init(0);
    hasher.update("market.square.greet\x00? Buy a fish");
    try testing.expectEqual(hasher.final(), stand_in);
    // Pinned: a change here renames every unnamed option in every save.
    const go = story_state_keys.title_stand_in("a.c", "? Go");
    try testing.expectEqual(@as(u64, 0xf9c403bd028c795a), go);
    try testing.expectEqual(@as(u64, 0xfbe5af10e5f8bd85), story_state_keys.title_stand_in("", ""));
}

const market =
    \\area square
    \\    var price = 2
    \\    cue greet
    \\        | {@cycle: Fish! / Fresh fish!}
    \\        do ? Buy a fish
    \\        do ? Buy a fish
    \\        do haggled ? Haggle
    \\            @stopping: | No.
    \\        do
    \\            | Nothing to buy.
    \\    end cue
    \\    cue quarrel
    \\        ask
    \\            do ? Side with Wren
    \\            do
    \\        end ask
    \\    end cue
    \\end area
    \\
;

test "every piece of state has a key, sorted by its bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try keys_text(arena_state.allocator(), &.{
        .{ .path = "market/market.krt", .bytes = market },
        .{ .path = "story.krt", .bytes = "var coins = 3\n" },
    });
    try testing.expectEqualStrings(
        \\variable coins
        \\area market.square
        \\cue market.square.greet
        \\option market.square.greet, fallback 1
        \\site market.square.greet, vary 1
        \\option market.square.greet.~fcc7dbc5415d810e
        \\option market.square.greet.~fcc7dbc5415d810e, 2
        \\option market.square.haggled
        \\site market.square.haggled, vary 1
        \\variable market.square.price
        \\cue market.square.quarrel
        \\option market.square.quarrel, fallback 1
        \\option market.square.quarrel.~60386bf042121b76
        \\
    , text);
}

test "moving a declaration to another file of its folder, or reordering, changes no key" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const together = try keys_text(arena, &.{
        .{ .path = "market/market.krt", .bytes = market ++
            \\var stalls = 4
            \\
        },
        .{ .path = "story.krt", .bytes = "var coins = 3\n" },
    });
    const apart = try keys_text(arena, &.{
        .{ .path = "market/a.krt", .bytes = "var stalls = 4\n" },
        .{ .path = "market/market.krt", .bytes = market },
        .{ .path = "story.krt", .bytes = "var coins = 3\n" },
    });
    try testing.expectEqualStrings(together, apart);
    assert(together.len > 0);
}
