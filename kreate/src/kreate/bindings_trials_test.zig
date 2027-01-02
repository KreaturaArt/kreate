//! Trial runs through a core's bindings (bindings.zig, spec §8.7.3): a condition that calls an
//! extern function asks the host, whose answer decides whether an area would play, and the
//! host hears of nothing else.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const source =
    \\enum Relic: .bell, .lucky_horseshoe
    \\enum Moment: .healed
    \\extern function hp = 70
    \\extern function has_relic(relic: .Relic) = false
    \\extern routine heal(amount: int)
    \\on happen(.healed): thanks
    \\
    \\area healer_wagon @event
    \\    cue wagon
    \\        needs hp < 40
    \\        heal(10)
    \\        | The healer waves you over.
    \\    end cue
    \\end area
    \\
    \\area knife_wheel @event
    \\    cue wheel
    \\        do ? Bet on the horseshoe
    \\            needs has_relic(.lucky_horseshoe)
    \\            heal(1)
    \\    end cue
    \\end area
    \\
    \\area thanks
    \\    cue only again
    \\        | Thanks.
    \\    end cue
    \\end area
    \\
;

const Relic = enum { bell, lucky_horseshoe };
const Moment = enum { healed };
const Area = enum { healer_wagon, knife_wheel, thanks };

const names: bindings.Names = .{
    .enums = &.{
        .{ .name = "Relic", .type = Relic },
        .{ .name = "Moment", .type = Moment },
    },
    .level = enum {},
    .actor = union(enum) { character: enum {}, prop: enum {} },
    .area = Area,
    .area_settings = union(Area) { healer_wagon, knife_wheel, thanks },
    .event = union(enum) { bell, lucky_horseshoe, healed },
    .functions = &.{
        .{ .path = "hp", .parameters = &.{}, .result = i32 },
        .{ .path = "has_relic", .parameters = &.{Relic}, .result = bool },
    },
    .routines = &.{.{ .path = "heal", .parameters = &.{i32} }},
    .data_file = enum {},
    .data = &.{},
};

/// What the core knows, and how often the story asked.
const Core = struct {
    hp: i32 = 70,
    relic: ?Relic = null,
    hp_calls: u32 = 0,
    relic_calls: u32 = 0,
    heal_calls: u32 = 0,
};

const CoreHost = struct {
    pub fn hp(core: *Core) i32 {
        core.hp_calls += 1;
        return core.hp;
    }

    pub fn has_relic(core: *Core, relic: Relic) bool {
        core.relic_calls += 1;
        return core.relic == relic;
    }

    pub fn heal(core: *Core, amount: i32) void {
        core.heal_calls += 1;
        core.hp += amount;
    }
};

/// The story played by `core`, whose functions `Host` declares.
fn bind(arena: std.mem.Allocator, comptime Host: type, core: *Core) !*bindings.Bound(
    names,
    *Core,
    Host,
) {
    const Bound = bindings.Bound(names, *Core, Host);
    const linked = try kreate_testing.link(arena, &.{.{ .path = "story.krt", .bytes = source }});
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    const bound = try arena.create(Bound);
    try bound.init(core, &.{ .linked = linked }, try arena.alignedAlloc(u8, alignment, bytes));
    return bound;
}

test "§8.7.3: a trial asks the host for the function in a cue's `needs`" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var core: Core = .{ .hp = 30 };
    const bound = try bind(arena, CoreHost, &core);
    try testing.expect(try bound.would_play(.healer_wagon));
    try testing.expectEqual(1, core.hp_calls);
    core.hp = 50;
    try testing.expect(!try bound.would_play(.healer_wagon));
    try testing.expectEqual(2, core.hp_calls);
    // The fallback, 70, would say no to a hurt player.
    core.hp = 30;
    const unbound = try bind(arena, struct {}, &core);
    try testing.expect(!try unbound.would_play(.healer_wagon));
    try testing.expectEqual(2, core.hp_calls);
}

test "§8.7.3: a trial asks the host about the item in an option's `needs`" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var core: Core = .{ .relic = .lucky_horseshoe };
    const bound = try bind(arena, CoreHost, &core);
    try testing.expect(try bound.would_play(.knife_wheel));
    try testing.expectEqual(1, core.relic_calls);
    for ([_]?Relic{ .bell, null }) |relic| {
        core.relic = relic;
        try testing.expect(!try bound.would_play(.knife_wheel));
    }
    try testing.expectEqual(3, core.relic_calls);
    core.relic = .lucky_horseshoe;
    const unbound = try bind(arena, struct {}, &core);
    try testing.expect(!try unbound.would_play(.knife_wheel));
    try testing.expectEqual(3, core.relic_calls);
}

test "§8.7.3: a trial changes nothing that the host can see" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var core: Core = .{ .hp = 30, .relic = .lucky_horseshoe };
    const bound = try bind(arena, CoreHost, &core);
    const before = try bound.story.state_hash();
    try testing.expect(try bound.would_play(.healer_wagon));
    try testing.expect(try bound.would_play(.knife_wheel));
    // No routine ran, and no event waits.
    try testing.expectEqual(0, core.heal_calls);
    try testing.expectEqual(30, core.hp);
    try testing.expect(bound.story.idle());
    try testing.expectEqual(before, try bound.story.state_hash());

    // Nor between the runs of a visit: the event that waits is the one the host sent.
    try bound.start(.healer_wagon);
    try testing.expectEqual(.queued, try bound.happen(.healed, .{}));
    try testing.expect(try bound.would_play(.knife_wheel));
    try testing.expectEqual(0, core.heal_calls);
    var text: std.Io.Writer.Allocating = .init(arena);
    for (0..2) |_| try kreate_testing.write_steps(&bound.story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\The healer waves you over.
        \\= ran out in healer_wagon
        \\Thanks.
        \\= ran out in thanks
        \\
    , text.written());
    try testing.expectEqual(1, core.heal_calls);
    try testing.expect(bound.story.idle());
}
