//! A minimal Zig core of samples/road on its generated bindings (spec §11.3): it owns gold,
//! HP and the choice of events, sends typed moments, picks an event by its weight in
//! events.ziggy, and applies the typed outcome each choice names from outcomes.ziggy.

const std = @import("std");
const testing = std.testing;
const kreate = @import("kreate");
const road = @import("road");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const no_heap: kreate.Heap = .{ .words = &.{} };
const steps_max = 16;

const Core = struct {
    gold: i32 = 20,
    hp: i32 = 10,
    curses: u32 = 0,
    /// The outcome the story waits on, and every one applied since the run began.
    pending: ?road.OutcomeId = null,
    applied: std.EnumSet(road.OutcomeId) = .empty,
    random: std.Random.DefaultPrng,
    story: road.Bound(*Core, Host) = undefined,

    const Host = struct {
        pub fn gold(core: *Core) i32 {
            return core.gold;
        }

        pub fn apply(core: *Core, outcome: road.OutcomeId) void {
            core.pending = outcome;
        }
    };

    /// What the core does with an outcome, exhaustive over its rewards, before it resumes.
    fn finish_outcome(core: *Core) !void {
        const outcome = core.pending orelse return error.TestUnexpectedResult;
        core.pending = null;
        const entry = core.story.data(.outcomes).get(outcome);
        core.gold += entry.gain_gold - entry.cost_gold;
        core.hp += entry.gain_hp - entry.cost_hp;
        switch (entry.reward) {
            .nothing, .relic_for_a_card, .upgrade_card => {},
            .curse => core.curses += 1,
        }
        core.applied.insert(outcome);
        try core.story.story.@"resume"();
    }

    /// An event of `kind` whose area would play, by weight.
    fn choose_event(core: *Core, kind: road.NodeKind) !?u32 {
        const story = &core.story.story;
        const random = core.random.random();
        var chosen: ?u32 = null;
        var weights: i32 = 0;
        for (core.story.data(.events).*) |entry| {
            const event = entry.value;
            if (event.kind != kind) continue;
            const area = story.find_area(event.area).?;
            if (!try story.would_play(area, &.{}, &no_heap)) continue;
            weights += event.weight;
            if (random.intRangeLessThan(i32, 0, weights) < event.weight) chosen = area;
        }
        return chosen;
    }

    /// Plays the run to its end, always with the first choice that can be picked.
    fn play(core: *Core) !void {
        const story = &core.story.story;
        for (0..steps_max) |_| {
            if (story.idle()) return;
            if (story.waiting_use() != null) {
                try core.finish_outcome();
            } else if (story.offered().len > 0) {
                const choice = for (story.offered(), 0..) |offered, place| {
                    if (offered.available) break place;
                } else return error.TestUnexpectedResult;
                try story.pick(@intCast(choice));
            }
            _ = try story.step();
        }
        return error.TestUnexpectedResult;
    }

    /// The player reaches a stop: the Cartographer remarks on it, and an event plays.
    fn reach(core: *Core, kind: road.NodeKind) !void {
        try testing.expectEqual(.barked, try core.send("node_entered", "kind", @tagName(kind)));
        const area = try core.choose_event(kind) orelse return;
        try core.story.story.start(area, &.{}, &no_heap);
        try core.play();
    }

    /// Sends a moment with one setting, an item. The road's schema doesn't declare what its
    /// moments carry (§3.6.5), as card-game's does, so the bindings type the moment alone,
    /// and a setting takes the story's own call, by name.
    fn send(
        core: *Core,
        moment: []const u8,
        setting: []const u8,
        item: []const u8,
    ) !kreate.events.Sent {
        const story = &core.story.story;
        var words: [8]u64 = undefined;
        var heap: kreate.Heap = .{ .words = &words };
        const value = try story.item_value(story.find_item(item).?, &heap);
        const settings = [_]kreate.events.EventSetting{.{ .name = setting, .value = value }};
        return story.happen(moment, .{ .settings = &settings, .heap = &heap });
    }

    fn begin_run(core: *Core) !void {
        try testing.expectEqual(.started, try core.story.happen(.run_begins, .{}));
        try core.play();
        try core.story.set_level(.trail);
    }
};

test "§11.3: a minimal core plays samples/road by its bindings, with typed outcomes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = road.image();
    const linked = try arena.create(kreate.Linked);
    const linked_bytes: usize = @intCast(try kreate.load_memory_bytes(image));
    linked.* = try kreate.load_trusted(image, try arena.alignedAlloc(u8, alignment, linked_bytes));
    var core: Core = .{ .random = .init(3) };
    const Bound = @TypeOf(core.story);
    const story_bytes: usize = @intCast(try Bound.memory_bytes(linked));
    try core.story.init(&core, linked, try arena.alignedAlloc(u8, alignment, story_bytes));
    core.story.story.seed(5);

    try core.begin_run();
    try core.reach(.rest);
    try testing.expectEqual(22, core.hp);
    // Three events have the kind: with their weights, each comes up in this many stops.
    for (0..12) |_| try core.reach(.event);
    try testing.expectEqual(std.EnumSet(road.OutcomeId).full, core.applied);
    // The Zig core did the sums, with outcomes.ziggy's numbers.
    try testing.expectEqual(60, core.gold);
    try testing.expectEqual(4, core.hp);
    try testing.expectEqual(4, core.curses);

    // At the table, and a run lost: the next one begins, and the Cartographer knows it.
    try testing.expectEqual(.barked, try core.send("card_sacrificed", "spent", "crab"));
    try testing.expectEqual(.started, try core.story.happen(.run_lost, .{}));
    try core.play();
    try core.begin_run();
    var words: [8]u64 = undefined;
    var heap: kreate.Heap = .{ .words = &words };
    const runs = (try core.story.story.get_value("runs", &heap)).?;
    try testing.expectEqual(2, runs.whole);
}
