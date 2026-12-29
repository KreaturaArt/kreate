//! Plays one event of samples/cardgame-workflow, to show that the package's modules work
//! together in a game that fetched them.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const story = @import("story");

comptime {
    // Two copies of the module would be two sets of types.
    assert(story.kreate == kreate);
    assert(@hasDecl(kreate_data, "decode"));
}

const Game = struct {
    gold: i32 = 9,
    bound: Bound = undefined,

    const Bound = story.Bound(*Game, Host);
    /// Every extern of the story, as the build is strict.
    const Host = struct {
        pub fn gold(game: *Game) i32 {
            return game.gold;
        }
        pub fn candles(_: *Game) i32 {
            return 3;
        }
        pub fn deck_count(_: *Game, _: story.CardKind) i32 {
            return 1;
        }
        pub fn affords(_: *Game, _: story.OutcomeId) bool {
            return true;
        }
        pub fn apply(_: *Game, _: story.OutcomeId) void {}
        pub fn hollis_places(_: *Game) void {}
    };
};

var linked: kreate.Linked = undefined;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const alignment = comptime std.mem.Alignment.fromByteUnits(kreate.alignment_max);
    const linked_bytes = try kreate.load_memory_bytes(story.image());
    const linked_memory = try arena.alignedAlloc(u8, alignment, @intCast(linked_bytes));
    linked = try kreate.load_trusted(story.image(), linked_memory);

    var game: Game = .{};
    const story_bytes = try Game.Bound.memory_bytes(&linked);
    const story_memory = try arena.alignedAlloc(u8, alignment, @intCast(story_bytes));
    try game.bound.init(&game, &linked, story_memory);
    if (try game.bound.happen(.attempt_begins, .{}) != .started) return error.EventRefused;
    const name = game.bound.text(.cards, .owl, .name);
    if (!std.mem.eql(u8, name, "Owl")) return error.TextDiffers;
}
