//! The linked story (story_linked.zig): every unit's records with the story's indices.

const std = @import("std");
const testing = std.testing;
const limits = @import("core").limits;
const memory_carver = @import("memory_carver.zig");
const unit_module = @import("unit.zig");
const unit_image_tables = @import("unit_image_tables.zig");
const unit_instructions = @import("unit_instructions.zig");
const story_import = @import("story_import.zig");
const story_link = @import("story_link.zig");
const story_linked = @import("story_linked.zig");
const story_walk = @import("story_walk.zig");
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");
const story_tree_test = @import("story_tree_test.zig");

const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

test "every sample story's linked story is its golden dump" {
    try story_tree_test.expect_golden_dumps("linked", story_testing.linked_text);
}

test "every sample story's linked tables pass a unit's load checks" {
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
        try testing.expect(!imported.failed());
        const link_bytes = story_link.memory_bytes(&imported);
        const link_memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
        const linking = story_link.link(&imported, link_memory);
        try testing.expect(linking.story != null);
        // The tables as merged, before the code names targets.
        const merge_bytes = story_linked.memory_bytes(&imported);
        const merge_memory = try arena.alignedAlloc(u8, alignment, @intCast(merge_bytes));
        const linked = story_linked.merge(&imported, &linking.tree, merge_memory);
        const unit = try as_unit(arena, &imported, &linked);
        try unit_image_tables.check(&unit);
    }
}

/// The linked story as one unit: its units' declarations with the story's indices, which
/// are the first of the tree's.
fn as_unit(
    arena: std.mem.Allocator,
    imported: *const story_import.Imported,
    linked: *const story_linked.Linked,
) !unit_module.Unit {
    var declarations: std.ArrayList(unit_module.Declaration) = .empty;
    for (0..imported.units.len) |unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        const start = linked.tree.unit_declaration_starts[unit_index];
        try testing.expectEqual(start, declarations.items.len);
        const positions = linked.units[unit_index].positions.start;
        for (unit.declarations) |local| {
            try declarations.append(arena, .{
                .kind = local.kind,
                .name = linked.tree.story_string(@intCast(unit_index), local.name),
                .scope = if (local.scope.is_none())
                    .none
                else
                    .from_int(start + local.scope.to_int()),
                .position = .from_int(positions + local.position.to_int()),
            });
        }
    }
    return .{
        .path = unit_module.empty_string,
        .source_hash = 0,
        .source_bytes = limits.file_bytes_max,
        .strings = linked.strings,
        .positions = linked.positions,
        .diagnostics = &.{},
        .diagnostics_dropped = 0,
        .declarations = declarations.items,
        .references = linked.references,
        .reference_names = linked.reference_names,
        .tables = linked.tables,
    };
}

test "every sample story's code names targets the linked story has" {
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
        const tables = &linked.tables;
        var targets: u32 = 0;
        for (tables.code_opcodes, tables.code_operands) |byte, operand| {
            const opcode: unit_instructions.Opcode = @fromBackingInt(@intCast(byte));
            if (unit_instructions.operand_kind(opcode) != .reference) continue;
            try testing.expect(linked.fits(@bitCast(operand)));
            targets += 1;
        }
        try testing.expect(targets > 0);
    }
}

test "every sample story links to the same story from its files in any order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var prng: std.Random.DefaultPrng = .init(0x6b72656174);
    for (story_tree_test.sample_stories) |sample| {
        const entries = try story_walk.walk(io, arena, samples, sample[0]);
        const expected = try arena.dupe(u8, try story_testing.linked_text(entries));
        const shuffled = try arena.dupe(story_files.Entry, entries);
        for (0..4) |_| {
            prng.random().shuffle(story_files.Entry, shuffled);
            try testing.expectEqualStrings(expected, try story_testing.linked_text(shuffled));
        }
        std.mem.reverse(story_files.Entry, shuffled);
        try testing.expectEqualStrings(expected, try story_testing.linked_text(shuffled));
    }
}
