//! A waiting use's arguments through a core's bindings (bindings.zig, spec §11.3.3): a core that
//! starts a fight between the steps reads which one in the bindings' types, also after a load.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const source =
    \\enum Encounter: .rats, .bear, .twins
    \\extern routine fight(encounter: .Encounter, rounds: int) @wait
    \\extern routine heal(amount: int)
    \\area road
    \\    cue only
    \\        heal(3)
    \\        fight(.twins, 4)
    \\        gate.toll("Hollis", 0.5, true)
    \\        | On.
    \\    end cue
    \\end area
    \\
;

const gate = "extern routine toll(name: text, share: float, due: bool) @wait\n";

const Encounter = enum { rats, bear, twins };
const Area = enum { road };

const names: bindings.Names = .{
    .enums = &.{.{ .name = "Encounter", .type = Encounter }},
    .level = enum {},
    .actor = union(enum) { character: enum {}, prop: enum {} },
    .area = Area,
    .area_settings = union(Area) { road },
    .event = union(enum) { rats, bear, twins },
    .functions = &.{},
    .routines = &.{
        .{ .path = "gate.toll", .parameters = &.{ []const u8, f32, bool } },
        .{ .path = "fight", .parameters = &.{ Encounter, i32 } },
        .{ .path = "heal", .parameters = &.{i32} },
    },
    .data_file = enum {},
    .data = &.{},
};

const CoreHost = struct {
    pub fn fight(_: *u32, _: Encounter, _: i32) void {}
    pub fn @"gate.toll"(_: *u32, _: []const u8, _: f32, _: bool) void {}
};

const Bound = bindings.Bound(names, *u32, CoreHost);

fn bind(arena: std.mem.Allocator, core: *u32) !*Bound {
    const linked = try kreate_testing.link(arena, &.{
        .{ .path = "gate/gate.krt", .bytes = gate },
        .{ .path = "story.krt", .bytes = source },
    });
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    const bound = try arena.create(Bound);
    try bound.init(core, &.{ .linked = linked }, try arena.alignedAlloc(u8, alignment, bytes));
    return bound;
}

fn expect_fight(bound: *const Bound) !void {
    const encounter, const rounds = bound.waiting_arguments(.fight).?;
    try testing.expectEqual(Encounter.twins, encounter);
    try testing.expectEqual(4, rounds);
    try testing.expectEqual(null, bound.waiting_arguments(.@"gate.toll"));
    try testing.expectEqual(null, bound.waiting_arguments(.heal));
}

test "d90818f: a core reads a waiting use's arguments typed, between steps and after a load" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var core: u32 = 0;
    const bound = try bind(arena, &core);
    try testing.expectEqual(null, bound.waiting_arguments(.fight));
    try bound.start(.road);
    try testing.expectEqual(.waiting, (try bound.story.step()).end);
    try expect_fight(bound);

    var save: std.Io.Writer.Allocating = .init(arena);
    try bound.story.save_state(&save.writer);
    const other = try bind(arena, &core);
    const loaded = try other.story.load_state(save.written(), &.{});
    try testing.expectEqual(0, loaded.dropped_count);
    try expect_fight(other);

    try other.story.@"resume"();
    try testing.expectEqual(.waiting, (try other.story.step()).end);
    const name, const share, const due = other.waiting_arguments(.@"gate.toll").?;
    try testing.expectEqualStrings("Hollis", name);
    try testing.expectEqual(0.5, share);
    try testing.expect(due);
    try testing.expectEqual(null, other.waiting_arguments(.fight));
    other.story.stop() catch unreachable;
    try testing.expectEqual(null, other.waiting_arguments(.@"gate.toll"));
}
