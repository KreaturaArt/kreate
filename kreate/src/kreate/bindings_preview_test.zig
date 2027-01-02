//! An option's preview through a core's bindings (bindings.zig, spec §11.3.3): a core that shows
//! what a choice costs reads the calls' arguments in the bindings' types.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const source =
    \\enum Relic: .bone, .coin, .bell
    \\extern routine lose_hp(amount: int(1, 999))
    \\extern routine add_relic(relic: .Relic, from: text)
    \\extern routine sing(times: int)
    \\area fire
    \\    cue only
    \\        do ? Reach into the fire
    \\            lose_hp(6)
    \\            sing(2)
    \\            lose_hp(3)
    \\            add_relic(.bell, "the ashes")
    \\        do ? Leave it
    \\            | You let it burn.
    \\    end cue
    \\end area
    \\
;

const Relic = enum { bone, coin, bell };
const Area = enum { fire };

const names: bindings.Names = .{
    .enums = &.{.{ .name = "Relic", .type = Relic }},
    .level = enum {},
    .actor = union(enum) { character: enum {}, prop: enum {} },
    .area = Area,
    .area_settings = union(Area) { fire },
    .event = union(enum) { bone, coin, bell },
    .functions = &.{},
    .routines = &.{
        .{ .path = "lose_hp", .parameters = &.{u16} },
        .{ .path = "add_relic", .parameters = &.{ Relic, []const u8 } },
        .{ .path = "sing", .parameters = &.{i32} },
    },
    .data_file = enum {},
    .data = &.{},
};

/// It has no `sing`, so a preview doesn't list it.
const CoreHost = struct {
    pub fn lose_hp(hp: *i32, amount: u16) void {
        hp.* -= amount;
    }

    pub fn add_relic(_: *i32, _: Relic, _: []const u8) void {}
};

const Bound = bindings.Bound(names, *i32, CoreHost);

test "fa07b92: a core sums up what an option would cost, typed, before it is picked" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &.{.{ .path = "story.krt", .bytes = source }});
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    const bound = try arena.create(Bound);
    var hp: i32 = 70;
    try bound.init(&hp, &.{ .linked = linked }, try arena.alignedAlloc(u8, alignment, bytes));
    const preview_bytes: usize = @intCast(story_module.Story.preview_memory_bytes(linked));
    const memory = try arena.alignedAlloc(u8, alignment, preview_bytes);
    try bound.start(.fire);
    try testing.expectEqual(.menu, (try bound.story.step()).end);

    const preview = try bound.story.preview(0, memory);
    try testing.expect(preview.end.is_whole());
    try testing.expectEqual(3, preview.calls.len);
    var cost: i32 = 0;
    for (preview.calls) |call| {
        const given = bound.call_arguments(&preview, call, .lose_hp) orelse continue;
        try testing.expectEqual(null, bound.call_arguments(&preview, call, .add_relic));
        cost += given[0];
    }
    try testing.expectEqual(9, cost);
    const relic, const from = bound.call_arguments(&preview, preview.calls[2], .add_relic).?;
    try testing.expectEqual(Relic.bell, relic);
    try testing.expectEqualStrings("the ashes", from);
    try testing.expectEqual(70, hp);

    try testing.expectEqual(0, (try bound.story.preview(1, memory)).calls.len);
    try bound.story.pick(0);
    _ = try bound.story.step();
    try testing.expectEqual(70 - cost, hp);
}

test "§11.3.3: bindings whose integer isn't that of the story's range are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // `u16` holds the first two; the bindings need no writing for the second.
    const types = [_][]const u8{
        "int(1, 999)", "int(0, 60000)", "int(1, 99)", "int(-1, 9)", "int",
    };
    for (types, 0..) |the_type, place| {
        const written = try std.mem.replaceOwned(u8, arena, source, "int(1, 999)", the_type);
        const linked = try kreate_testing.link(arena, &.{
            .{ .path = "story.krt", .bytes = written },
        });
        if (place < 2) {
            try testing.expect(try Bound.memory_bytes(linked) > 0);
        } else {
            try testing.expectError(error.BindingsDiffer, Bound.memory_bytes(linked));
        }
    }
}
