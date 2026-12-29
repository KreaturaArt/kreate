//! The samples' bindings as `kreate bind --zig` writes them (spec §11.3.3): build.zig runs
//! the command on each and gives its file here as a module, so each compiles, and binds the
//! story it was written from. `samples/story` has none: its `give(what)` has no type
//! (src/cli/bind_test.zig).

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const cardgame = @import("cardgame-workflow");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

const samples = .{
    .{ "00_showcase.krt", @import("00_showcase") },
    .{ "01_last_ferry.krt", @import("01_last_ferry") },
    .{ "02_market_days/02_market_days.krt", @import("02_market_days") },
    .{ "03_lighthouse_night/03_lighthouse_night.krt", @import("03_lighthouse_night") },
    .{ "cabin", @import("cabin") },
    .{ "stair", @import("stair") },
    .{ "road", @import("road") },
    .{ "cardgame-workflow", cardgame },
};

fn link_sample(arena: std.mem.Allocator, path: []const u8) !*const kreate.Linked {
    var folder = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer folder.close(testing.io);
    const files = try compiler.story_walk.walk(testing.io, arena, folder, path);
    var needed = kreate.link_memory_bytes_before_link(files);
    // The first try sizes the link's own memory.
    for (0..2) |_| {
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        const linking = kreate.link(files, memory, &needed) catch continue;
        return linking.linked orelse error.TestUnexpectedResult;
    }
    unreachable;
}

fn memory_of(
    comptime Bound: type,
    arena: std.mem.Allocator,
    linked: *const kreate.Linked,
) ![]align(kreate.alignment_max) u8 {
    return arena.alignedAlloc(u8, alignment, @intCast(try Bound.memory_bytes(linked)));
}

test "each sample's bindings compile and bind the story they were written from" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    inline for (samples) |sample| {
        const path, const story = sample;
        const linked = try link_sample(arena, path);
        var game: u32 = 0;
        const Bound = story.Bound(*u32, struct {});
        var bound: Bound = undefined;
        try bound.init(&game, linked, try memory_of(Bound, arena, linked));
        try bound.set_level(null);
        inline for (comptime std.enums.values(story.Level)) |level| try bound.set_level(level);
        try testing.expect(bound.story.idle());
    }
}

/// The core of samples/cardgame-workflow/README.md, as far as the story needs it.
const Game = struct {
    gold: i32 = 12,
    candles: i32 = 3,
    applied: ?cardgame.OutcomeId = null,
    story: cardgame.Bound(*Game, Host) = undefined,

    const Host = struct {
        pub fn gold(game: *Game) i32 {
            return game.gold;
        }

        pub fn affords(game: *Game, outcome: cardgame.OutcomeId) bool {
            const entry = game.story.data(.outcomes).get(outcome);
            return game.gold >= entry.cost_gold and game.candles > entry.cost_candles;
        }

        pub fn apply(game: *Game, outcome: cardgame.OutcomeId) void {
            const entry = game.story.data(.outcomes).get(outcome);
            game.applied = outcome;
            game.gold += entry.gain_gold - entry.cost_gold;
            game.candles -= entry.cost_candles;
        }
    };
};

test "card-game's core sends typed moments and hears typed outcomes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_sample(arena, "cardgame-workflow");
    var game: Game = .{};
    const bound = &game.story;
    try bound.init(&game, linked, try memory_of(@TypeOf(game.story), arena, linked));
    const story = &bound.story;
    try testing.expectEqualSlices(
        cardgame.CardKind,
        &.{.lantern_moth},
        bound.data(.outcomes).get(.take_lantern_moth).cards_given,
    );
    var kind: cardgame.CardKind = .stoat;
    _ = &kind;
    try testing.expectEqualStrings("Lantern Moth", bound.text(.cards, .lantern_moth, .name));
    try testing.expectEqualStrings("Stoat", bound.text(.cards, kind, .name));
    story.seed(11);
    try bound.set_level(.map);
    try testing.expectEqual(.barked, try bound.happen(.node_entered, .{ .kind = .event }));
    try testing.expectEqual(.started, try bound.happen(.attempt_begins, .{}));
    try testing.expectEqual(.dropped, try bound.happen_or_drop(.attempt_begins, .{}));
    try story.stop();

    const none: @import("runtime").values.Heap = .{ .words = &.{} };
    for ([_]bool{ true, false }) |affordable| {
        try story.start(story.find_area("map.ferry").?, &.{}, &none);
        _ = try story.step();
        try testing.expectEqual(2, story.offered().len);
        try testing.expectEqual(affordable, story.offered()[0].available);
        if (!affordable) break;
        try story.pick(0);
        _ = try story.step();
        try testing.expect(story.waiting_use() != null);
        try testing.expectEqual(.pay_ferryman, game.applied.?);
        try testing.expectEqual(2, game.gold);
        try story.@"resume"();
        _ = try story.step();
        try story.stop();
    }
}
