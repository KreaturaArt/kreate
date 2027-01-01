//! The samples as `kreate.addStory` gives them to a Zig core (spec §11.3.3, §11.4.2):
//! build.zig makes a module of each, its bindings and its linked story, embedded. So each
//! compiles, and binds the story it was written from. `samples/story` has none: its
//! `give(what)` has no type (src/cli/bind_test.zig).

const std = @import("std");
const testing = std.testing;
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const cardgame = @import("cardgame-workflow");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

test {
    _ = @import("parity.zig");
    _ = @import("road_core.zig");
    _ = @import("languages.zig");
    _ = @import("card_texts.zig");
    _ = @import("cardgame_languages.zig");
}

const samples = .{
    @import("00_showcase"),
    @import("01_last_ferry"),
    @import("02_market_days"),
    @import("03_lighthouse_night"),
    @import("cabin"),
    @import("stair"),
    @import("road"),
    cardgame,
};

/// The linked story `story`'s module embeds, loaded.
fn load_embedded(arena: std.mem.Allocator, comptime story: type) !*const kreate.Linked {
    const image = story.image();
    const bytes: usize = @intCast(try kreate.load_memory_bytes(image));
    const linked = try arena.create(kreate.Linked);
    linked.* = try kreate.load_trusted(image, try arena.alignedAlloc(u8, alignment, bytes));
    return linked;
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
    inline for (samples) |story| {
        const linked = try load_embedded(arena, story);
        var game: u32 = 0;
        const Bound = story.Bound(*u32, struct {});
        var bound: Bound = undefined;
        try bound.init(&game, linked, try memory_of(Bound, arena, linked));
        try bound.set_level(null);
        inline for (comptime std.enums.values(story.Level)) |level| try bound.set_level(level);
        try testing.expect(bound.story.idle());
    }
}

test "each sample's actors take the events, sent typed, that they take by their paths" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var answered: u32 = 0;
    inline for (samples) |story| {
        const linked = try load_embedded(arena, story);
        var game: u32 = 0;
        const Bound = story.Bound(*u32, struct {});
        var typed: Bound = undefined;
        try typed.init(&game, linked, try memory_of(Bound, arena, linked));
        var named: Bound = undefined;
        try named.init(&game, linked, try memory_of(Bound, arena, linked));
        inline for (comptime std.enums.values(story.Character)) |character| {
            const path = @tagName(character);
            const sent = .{
                .{ try typed.talk(.{ .character = character }), try named.story.talk(path, .{}) },
                .{ try typed.near(character), try named.story.near(path, .{}) },
            };
            inline for (sent) |both| answered += try expect_alike(both[0], both[1]);
        }
        inline for (comptime std.enums.values(story.Prop)) |prop| {
            const path = @tagName(prop);
            const sent = .{
                .{ try typed.talk(.{ .prop = prop }), try named.story.talk(path, .{}) },
                .{ try typed.enter(prop), try named.story.enter(path, .{}) },
            };
            inline for (sent) |both| answered += try expect_alike(both[0], both[1]);
        }
        try testing.expectEqual(try typed.story.state_hash(), try named.story.state_hash());
    }
    try testing.expect(answered > 0);
}

/// Both did the same, and knew the actor; how many of the two events did something.
fn expect_alike(typed: anytype, named: @TypeOf(typed)) !u32 {
    try testing.expectEqual(named, typed);
    try testing.expect(typed != .unknown);
    return if (typed == .unanswered) 0 else 1;
}

/// The core of samples/cardgame-workflow/README.md, as far as the story needs it.
const Game = struct {
    gold: i32 = 12,
    candles: i32 = 3,
    applied: ?cardgame.OutcomeId = null,
    /// The picks of the run: what a replay keeps of them.
    actions: [picks_max]ChooseOption = undefined,
    actions_count: u32 = 0,
    story: cardgame.Bound(*Game, Host) = undefined,

    const picks_max = 8;

    /// The option at place `index` of the menu, whose key is `option`.
    const ChooseOption = struct { index: u32, option: u64 };

    /// The player picks the option at `index`: played, and kept for the replay.
    fn choose(game: *Game, index: u32) !void {
        const action: ChooseOption = .{
            .index = index,
            .option = game.story.story.offered()[index].key,
        };
        try game.play(action);
        game.actions[game.actions_count] = action;
        game.actions_count += 1;
    }

    /// Plays a pick, the player's or a replay's: one the menu doesn't offer there is refused.
    fn play(game: *Game, action: ChooseOption) !void {
        const place = game.story.story.find_offered(action.option);
        if (place != action.index) return error.StaleAction;
        try game.story.story.pick(action.index);
    }

    /// The first event of `kind` whose area would play: the real core weighs them.
    fn choose_event(game: *Game, kind: cardgame.NodeKind) !?cardgame.Area {
        for (game.story.data(.events).*) |entry| {
            if (entry.value.kind != kind) continue;
            if (try game.story.would_play(entry.key)) return entry.key;
        }
        return null;
    }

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
    const linked = try load_embedded(arena, cardgame);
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

    for ([_]bool{ true, false }) |affordable| {
        try bound.start(.@"map.ferry");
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

test "card-game's core starts an event of events.ziggy by the bindings' enum" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena, cardgame);
    var game: Game = .{};
    const bound = &game.story;
    try bound.init(&game, linked, try memory_of(@TypeOf(game.story), arena, linked));
    try testing.expectEqual(3, bound.data(.events).len);
    try testing.expectEqual(null, try game.choose_event(.boss));
    try testing.expectEqual(.@"map.campfire", (try game.choose_event(.rest)).?);
    const event = (try game.choose_event(.event)).?;
    try testing.expectEqual(.@"map.ferry", event);
    try bound.start(event);
    _ = try bound.story.step();
    try testing.expectEqual(bound.record_of(event), bound.story.current_area().?);
    try bound.story.stop();
    // The area's variable, typed: the core could ask for an arrival itself.
    const arrival: cardgame.Bound(*Game, Game.Host).AreaSettings(.@"map.arrival") = .{
        .kind = .initOne(.boss),
    };
    try testing.expect(try bound.would_play_with(.@"map.arrival", arrival));
    // A renamed area is no item of the enum any more: its uses don't compile.
    try testing.expect(!@hasField(cardgame.Area, "map.old_ferry"));
}

test "card-game's core records its picks by key, and a replay plays them again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena, cardgame);
    var games: [2]Game = .{ .{}, .{} };
    for (&games) |*game| {
        const bound = &game.story;
        try bound.init(game, linked, try memory_of(@TypeOf(game.story), arena, linked));
        try bound.start(.@"map.ferry");
        _ = try bound.story.step();
    }
    const played, const replayed = .{ &games[0], &games[1] };
    try played.choose(0);
    try testing.expectEqual(1, played.actions_count);
    // A replay of another story: its key isn't the menu's, or stands at another place.
    const action = played.actions[0];
    const other: Game.ChooseOption = .{ .index = 0, .option = action.option +% 1 };
    try testing.expectError(error.StaleAction, replayed.play(other));
    const moved: Game.ChooseOption = .{ .index = 1, .option = action.option };
    try testing.expectError(error.StaleAction, replayed.play(moved));
    try replayed.play(action);
    for (&games) |*game| {
        _ = try game.story.story.step();
        try game.story.story.@"resume"();
        _ = try game.story.story.step();
        try testing.expectEqual(.pay_ferryman, game.applied.?);
    }
    const hash = try played.story.story.state_hash();
    try testing.expectEqual(hash, try replayed.story.story.state_hash());
}

/// The core's own content, its cards and outcomes named by their places (README.md, "Ids of
/// the core's own").
const Content = struct {
    const CardId = enum(u16) { _ };
    const OutcomeId = enum(u16) { _ };
    const Card = struct { cost: u8, power: u8 };
    const Outcome = struct { cost_gold: u16, cards_given: []const CardId };

    cards: []const kreate_data.Entry(Card),
    outcomes: []const kreate_data.Entry(Outcome),
    keys: [16][]const u8 = undefined,
    /// What the story asked for, done after its step.
    queued: ?OutcomeId = null,

    const Host = struct {
        pub fn apply(content: *Content, outcome: cardgame.OutcomeId) void {
            content.queued = @fromBackingInt(@backingInt(outcome));
        }
    };

    fn read(content: *Content, arena: std.mem.Allocator) !void {
        content.cards = try decode(@TypeOf(content.cards), arena, "cards.ziggy", &.{});
        content.outcomes = try decode(@TypeOf(content.outcomes), arena, "outcomes.ziggy", &.{.{
            .enum_name = "CardKind",
            .names = kreate_data.keys_of(content.cards, &content.keys),
        }});
    }

    fn decode(
        comptime T: type,
        arena: std.mem.Allocator,
        comptime name: []const u8,
        items: []const kreate_data.Items,
    ) !T {
        const io = testing.io;
        const folder = "../samples/cardgame-workflow/";
        const cwd = std.Io.Dir.cwd();
        var diagnostic: kreate_data.Diagnostic = .{};
        return kreate_data.decode(T, .{
            .document_path = name,
            .document = try cwd.readFileAlloc(io, folder ++ name, arena, .unlimited),
            .schema_path = name ++ "-schema",
            .schema = try cwd.readFileAlloc(io, folder ++ name ++ "-schema", arena, .unlimited),
            .items = items,
        }, .{
            .nodes = try arena.alloc(kreate_data.document.Node, 512),
            .declarations = try arena.alloc(kreate_data.schema.Declaration, 32),
            .members = try arena.alloc(kreate_data.schema.Member, 64),
            .types = try arena.alloc(kreate_data.schema.Type, 64),
            .default_nodes = try arena.alloc(kreate_data.document.Node, 64),
        }, try arena.alloc(u8, 16 * 1024), &diagnostic);
    }
};

test "§11.3.4.2: card-game's core turns a typed item into its own id, with no lookup" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena, cardgame);
    var content: Content = .{ .cards = &.{}, .outcomes = &.{} };
    try content.read(arena);
    // Every item of both enums is the entry of its name.
    try testing.expectEqual(std.enums.values(cardgame.CardKind).len, content.cards.len);
    for (std.enums.values(cardgame.CardKind), content.cards) |kind, card| {
        try testing.expectEqualStrings(@tagName(kind), card.key);
    }
    for (std.enums.values(cardgame.OutcomeId), content.outcomes) |outcome, entry| {
        try testing.expectEqualStrings(@tagName(outcome), entry.key);
    }

    const Bound = cardgame.Bound(*Content, Content.Host);
    var bound: Bound = undefined;
    try bound.init(&content, linked, try memory_of(Bound, arena, linked));
    try bound.start(.@"map.moth_glade");
    _ = try bound.story.step();
    try bound.story.pick(0);
    _ = try bound.story.step();
    // The step is over, and the id still says what to do.
    const outcome = content.outcomes[@backingInt(content.queued.?)];
    try testing.expectEqualStrings("take_lantern_moth", outcome.key);
    try testing.expectEqual(1, outcome.value.cards_given.len);
    const card = content.cards[@backingInt(outcome.value.cards_given[0])];
    try testing.expectEqualStrings("lantern_moth", card.key);
    try testing.expectEqual(1, card.value.power);
}

test "§11.3.8: a writer types into the console of card-game's running core" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const io = testing.io;
    const linked = try load_embedded(arena, cardgame);
    var game: Game = .{};
    const bound = &game.story;
    try bound.init(&game, linked, try memory_of(@TypeOf(game.story), arena, linked));
    const story = &bound.story;
    var console: kreate.Console = try .init(testing.allocator, io, story, .{
        .directory = temporary.dir,
        .path = ".",
    });
    defer console.deinit();

    const address: std.Io.net.IpAddress = .{ .ip4 = .loopback(console.port()) };
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    var writer = stream.writer(io, &.{});
    try writer.interface.writeAll("start map.ferry\n1\nresume\nsave-test ferry\nquit\n");
    var text: [16 * 1024]u8 = undefined;
    var ended: std.atomic.Value(bool) = .init(false);
    var reading = try io.concurrent(read_all, .{ io, stream, &text, &ended });
    defer _ = reading.cancel(io);
    for (0..10_000) |_| {
        if (ended.load(.acquire)) break;
        if (console.poll() == .step) _ = try story.step();
        try io.sleep(.fromMilliseconds(1), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(.pay_ferryman, game.applied.?);
    try testing.expectEqual(2, game.gold);
    try testing.expectEqualStrings(
        \\kreate: the console of '.', 'help' lists the commands
        \\ok
        \\| A ferryman waits at a black river, his lantern hung from the prow.
        \\  1 "Pay the ferryman (10 gold)"
        \\  2 "Swim across (lose 1 candle)"
        \\ok
        \\wait apply(.pay_ferryman)
        \\ok
        \\| He rows without a word.
        \\ended
        \\saved tests/ferry.krtest
        \\
    , text[0..reading.await(io)]);
}

fn read_all(
    io: std.Io,
    stream: std.Io.net.Stream,
    text: []u8,
    ended: *std.atomic.Value(bool),
) usize {
    defer ended.store(true, .release);
    var reader = stream.reader(io, &.{});
    return reader.interface.readSliceShort(text) catch 0;
}
