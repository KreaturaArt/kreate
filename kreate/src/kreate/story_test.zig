//! A new story state (story.zig): every sample story's starting values, as its state holds
//! them, are the ones the link works out on the shipped data (`test/stories/*.values`).

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const state_module = @import("state.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Value = runtime.values.Value;
const Linked = compiler.story_linked.Linked;
const sample_stories = compiler.sample_testing.sample_stories;
const link_sample = kreate_testing.link_sample;
const value_of = kreate_testing.value_of;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

/// Each folder's and character's variable and its value, a line each, as the link's
/// golden writes them (story_starting.zig).
fn write_values(story: *const Story, writer: *std.Io.Writer) !void {
    const tree = &story.linked.tree;
    var heap = story.state.words_heap();
    const context: runtime.operators.Context = .{
        .heap = &heap,
        .enums = &story.starting.enums_table,
    };
    for (story.linked.tables.variables, 0..) |variable, record| {
        const declaration = tree.declarations[variable.declaration.to_int()];
        if (declaration.scope != state_module.none and
            tree.declarations[declaration.scope].kind != .character) continue;
        try testing.expect(story.state.held[record]);
        try writer.print("{s} ", .{tree.strings.get(declaration.name)});
        const value = story.state.values[record];
        switch (value) {
            .text => try writer.print("\"{s}\"", .{heap.text_bytes(value.text)}),
            .set => {
                try writer.writeAll("[");
                try runtime.operators.write_value(context, writer, value);
                try writer.writeAll("]");
            },
            .data => |data| try writer.print("data {s}", .{
                tree.strings.get(tree.data_files[data.data_file].name),
            }),
            .plural => try writer.writeAll("plural"),
            .reference => unreachable,
            else => try runtime.operators.write_value(context, writer, value),
        }
        try writer.writeAll("\n");
    }
}

test "every sample story's new state holds the starting values of its golden" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var goldens = try std.Io.Dir.cwd().openDir(io, "test/stories", .{});
    defer goldens.close(io);
    for (sample_stories) |sample| {
        const path, const stem = sample;
        const linked = try link_sample(arena, path);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(Story.memory_bytes(linked)));
        const story: Story = try .init(linked, memory, .unbound);
        var buffer: [16 * 1024]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try write_values(&story, &writer);
        var name_buffer: [64]u8 = undefined;
        const golden = try std.fmt.bufPrint(&name_buffer, "{s}.values", .{stem});
        var golden_buffer: [16 * 1024]u8 = undefined;
        const expected = try goldens.readFile(io, golden, &golden_buffer);
        testing.expectEqualStrings(expected, writer.buffered()) catch |failure| {
            std.debug.print("sample {s}\n", .{stem});
            return failure;
        };
        // An area's variables hold nothing before its first visit.
        for (linked.tables.areas) |area| {
            for (area.variables.start..area.variables.start + area.variables.count) |record| {
                try testing.expect(!story.state.held[record]);
            }
        }
    }
}

test "a variable is read by its path, and an area's only once it holds a value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_sample(arena, "02_market_days/02_market_days.krt");
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(Story.memory_bytes(linked)));
    const story: Story = try .init(linked, memory, .unbound);
    try testing.expectEqual(Value{ .whole = 20 }, value_of(&story, "coins").?);
    try testing.expectEqual(Value{ .decimal = 0.5 }, value_of(&story, "weather_mood").?);
    try testing.expectEqual(Value{ .truth = true }, value_of(&story, "sells_spice").?);
    try testing.expect(story.find_variable("customer.who") != null);
    try testing.expectEqual(null, value_of(&story, "customer.who"));
    try testing.expectEqual(null, value_of(&story, "nothing"));
    try testing.expectEqual(null, value_of(&story, "coins.more"));
    // An area is its history (§6.5).
    try testing.expectEqual(Value{ .truth = false }, value_of(&story, "customer").?);
    try testing.expectEqual(null, value_of(&story, ""));
}

test "a story's state takes no more memory than it was sized for, and grows with its kinds" {
    const set_words: u32 = 5;
    try testing.expectEqual(0, state_module.value_words(.whole, set_words));
    try testing.expectEqual(0, state_module.value_words(.data, set_words));
    try testing.expectEqual(128, state_module.value_words(.text, set_words));
    try testing.expectEqual(set_words, state_module.value_words(.set, set_words));
    try testing.expectEqual(128, state_module.value_words(.unknown, set_words));
    try testing.expectEqual(200, state_module.value_words(.unknown, 200));
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (sample_stories) |sample| {
        const linked = try link_sample(arena, sample[0]);
        const bytes = Story.memory_bytes(linked);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(bytes));
        var carver: compiler.memory_carver.Carver = .init(memory);
        _ = carver.take_aligned_bytes(compiler.story_starting.memory_bytes(&linked.tree));
        const state: state_module.State = .carve(&carver, linked);
        try testing.expect(carver.used <= bytes);
        try testing.expectEqual(linked.tables.variables.len + 1, state.value_starts.len);
        assert(state.areas.len == state.streams.len);
    }
}
