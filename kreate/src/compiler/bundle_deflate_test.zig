//! Bundles whose entries are deflated: they load as the stored bundle does, in the memory
//! that `memory_bytes` says, and a stream that isn't its entry's is `InvalidDeflate`.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const bundle_module = @import("bundle.zig");
const bundle_table = @import("bundle_table.zig");
const bundle_test = @import("bundle_test.zig");

const Allocator = std.mem.Allocator;
const Bundle = bundle_module.Bundle;
const Made = bundle_test.Made;
const Story = bundle_test.Story;
const bundle_of = bundle_test.bundle_of;
const bytes_of = bundle_test.bytes_of;
const entries_of = bundle_test.entries_of;
const expect_fault = bundle_test.expect_fault;

/// The bundle of `story` with each entry deflated that is smaller so.
fn deflated_bytes(arena: Allocator, story: *const Story) ![]align(8) u8 {
    var parts = story.parts;
    parts.deflated = try bundle_module.deflate(arena, &parts);
    return bytes_of(arena, &parts);
}

test "a deflated bundle loads as the stored one, and is written back as it was" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const bytes = try deflated_bytes(arena, &story);
    try testing.expect(bytes.len < story.bytes.len);
    var deflated: u32 = 0;
    for (entries_of(bytes)) |*entry| deflated += @intFromBool(entry.is_deflated());
    // The cast is too short for it.
    try testing.expect(deflated > 0 and deflated < bundle_test.entries_count);

    const size: usize = @intCast(try Bundle.memory_bytes(bytes, null));
    const memory = try arena.alignedAlloc(u8, .@"8", size);
    const loads = [_]Bundle{
        try Bundle.load_trusted(bytes, memory),
        try bundle_test.load_bundle(arena, bytes, null),
    };
    for (&loads) |*bundle| {
        var parts = try bundle_test.parts_of(arena, bundle);
        try testing.expectEqualSlices(u8, story.bytes, try bytes_of(arena, &parts));
        parts.deflated = try bundle_module.deflate(arena, &parts);
        try testing.expectEqualSlices(u8, bytes, try bytes_of(arena, &parts));
    }
}

test "lengths that no deflated entry has are refused before its memory is sized" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const bytes = try deflated_bytes(arena, &story);
    const entry = &entries_of(bytes)[bundle_test.entry_linked];
    assert(entry.is_deflated());
    const before = entry.*;
    const lengths = [_]u32{
        // No smaller than it is stored.
        0,
        before.stored_bytes,
        // More than deflate packs into it, and more than an entry may have.
        before.stored_bytes * bundle_table.deflate_ratio_max + 1,
        core.limits.bundle_entry_bytes_max + 1,
    };
    for (lengths) |length| {
        entry.bytes = length;
        try expect_fault(arena, bytes, error.InvalidEntry, bundle_test.entry_linked);
    }
    entry.* = before;
    // The image's sections say how long it is.
    entry.bytes += 8;
    try expect_fault(arena, bytes, error.ImageTruncated, bundle_test.entry_linked);
}

/// The entry at `index` of `made` with `bytes` in the place of its own is a fault of it.
fn expect_stream_fault(arena: Allocator, made: []const Made, index: u32, bytes: []const u8) !void {
    const changed = try arena.dupe(Made, made);
    changed[index].bytes = bytes;
    const bundle = try bundle_of(arena, .story, changed);
    try expect_fault(arena, bundle, error.InvalidDeflate, index);
}

test "a stream that ends early, runs long or isn't deflate is InvalidDeflate" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const made = try bundle_test.entries_with_bytes(arena, try deflated_bytes(arena, &story));
    for ([_]u32{ bundle_test.entry_linked, bundle_test.entry_german }) |index| {
        const own = made[index].bytes;
        assert(made[index].unpacked_bytes != null);
        // Its end is past what its sizes need; its start isn't.
        try expect_stream_fault(arena, made, index, own[0 .. own.len - 1]);
        try expect_stream_fault(arena, made, index, own[0 .. own.len / 2]);
        const longer = try std.mem.concat(arena, u8, &.{ own, "\x00" });
        try expect_stream_fault(arena, made, index, longer);
        // A block of no kind.
        const wrong = try arena.dupe(u8, own);
        wrong[0] |= 0b110;
        try expect_stream_fault(arena, made, index, wrong);
    }
    // The schema, whose length nothing but its entry says.
    const schema = bundle_test.entry_schema;
    const length = made[schema].unpacked_bytes.?;
    for ([_]u32{ length - 1, length + 1 }) |wrong| {
        const changed = try arena.dupe(Made, made);
        changed[schema].unpacked_bytes = wrong;
        const bundle = try bundle_of(arena, .story, changed);
        try expect_fault(arena, bundle, error.InvalidDeflate, schema);
    }
}

test "fuzz: a mutated deflated bundle loads as a named fault or as the bundle it now is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const bytes = try deflated_bytes(arena, &story);
    const corpus = &.{ "", "\x05\x00\x01", "abcdefgh", "\x07\x40\x20\x00\x01\x10\x02\x03" };
    const source: []const u8 = bytes;
    try testing.fuzz(source, bundle_test.load_mutated, .{ .corpus = corpus });
}
