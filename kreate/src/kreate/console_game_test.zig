//! The console on a story that a game plays (console.zig, spec §11.3.8): the game steps it,
//! answers its externs and acts on it itself, and the session it saves is a story test.

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const console_module = @import("console.zig");
const host_module = @import("host.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const Console = console_module.Console;
const Story = story_module.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;

pub const source =
    \\enum Goods: .bun, .pie
    \\var chosen = .bun
    \\var tips = 0
    \\extern function gold() = 1
    \\extern function price(what) = 2
    \\extern routine pay(amount)
    \\extern routine choose() @wait
    \\character pip
    \\    | Pip
    \\    actor "Pip_01"
    \\    on talk: stall
    \\    on near: calls
    \\end character
    \\area stall
    \\    var who = .bun
    \\    cue greeting
    \\        pip: | A bun is {price(.bun)}, you have {gold()}.
    \\    end cue
    \\    cue offer
    \\        do ? Buy
    \\            wants gold() >= price(.bun)
    \\            pay(price(.bun))
    \\            | {gold()} left, {tips} tipped.
    \\        do ? Choose
    \\            choose()
    \\            | You chose {chosen}.
    \\        do ? Leave
    \\            finish
    \\    end cue
    \\end area
    \\area calls bark
    \\    cue c again
    \\        pip: | Buns!
    \\    end cue
    \\end area
    \\
;

const no_heap: Heap = .{ .words = &.{} };

pub const Game = struct {
    gold: i32 = 5,
    story: *Story = undefined,
    /// Whether the routine `pay` sets a variable of the story.
    tips: bool = false,

    pub fn host(game: *Game) host_module.Host {
        return .{
            .context = game,
            .binds_function = binds,
            .call_function = call_function,
            .binds_routine = binds,
            .call_routine = call_routine,
        };
    }

    fn binds(_: ?*anyopaque, _: u32) bool {
        return true;
    }

    fn call_function(
        context: ?*anyopaque,
        _: u32,
        arguments: []const Value,
        _: *Heap,
    ) runtime.evaluate.Error!?Value {
        const game: *Game = @ptrCast(@alignCast(context.?));
        return .{ .whole = if (arguments.len == 0) game.gold else 3 };
    }

    fn call_routine(
        context: ?*anyopaque,
        story: *Story,
        _: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void {
        const game: *Game = @ptrCast(@alignCast(context.?));
        if (arguments.len == 0) return;
        game.gold -= arguments[0].whole;
        if (game.tips) story.set_value("tips", arguments[0], heap) catch unreachable;
    }

    /// The game's own loop.
    pub fn play(game: *Game) !void {
        const story = game.story;
        for (0..16) |_| {
            const run = &story.run;
            const waits = run.waiting and run.picked == std.math.maxInt(u32);
            if (story.idle() or waits or run.use_waiting and !run.resumed) return;
            _ = try story.step();
        }
        return error.TestUnexpectedResult;
    }
};

const Bench = struct {
    arena_state: std.heap.ArenaAllocator,
    temporary: testing.TmpDir,
    game: Game,
    console: *Console,
    out: std.Io.Writer.Allocating,

    fn init(bench: *Bench) !void {
        bench.arena_state = .init(testing.allocator);
        errdefer bench.arena_state.deinit();
        const arena = bench.arena_state.allocator();
        bench.temporary = testing.tmpDir(.{});
        bench.game = .{};
        bench.out = .init(arena);
        bench.game.story = try kreate_testing.story_from(arena, source, bench.game.host());
        bench.console = try arena.create(Console);
        bench.console.init(.{
            .story = bench.game.story,
            .plays = .game,
            .folder = .of(testing.io, bench.temporary.dir, ".", arena),
            .saved = try arena.alloc(u8, 64 * 1024),
            .out = &bench.out.writer,
        });
        bench.console.attach();
    }

    fn deinit(bench: *Bench) void {
        bench.temporary.cleanup();
        bench.arena_state.deinit();
    }

    /// Types `line`, and the game plays on.
    fn type_line(bench: *Bench, line: []const u8) !void {
        try bench.out.writer.print("> {s}\n", .{line});
        _ = try bench.console.run_line(line);
        try bench.game.play();
    }

    fn saved(bench: *Bench, name: []const u8) ![]const u8 {
        const arena = bench.arena_state.allocator();
        const path = try std.fmt.allocPrint(arena, "tests/{s}.krtest", .{name});
        return bench.temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
    }
};

test "§11.3.8: a game plays, and the console shows and saves what both do" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const story = bench.game.story;
    story.seed(4);
    _ = try story.talk("Pip_01", .{});
    // Between two steps: the run hasn't played yet.
    _ = try story.near("pip", .{});
    try bench.game.play();
    try bench.type_line("pick 1");
    bench.game.gold = 9;
    try bench.type_line("pick 1");
    try bench.type_line("set gold = 3");
    try bench.type_line("data goods \"tests/dear.ziggy\"");
    try bench.type_line("set chosen = .pie");
    try bench.type_line("resume");
    try story.pick(0);
    try bench.game.play();
    try bench.type_line("save-test both");
    try testing.expectEqualStrings(
        \\game: seed 4
        \\game: send talk(pip)
        \\started
        \\game: send near(pip)
        \\barked
        \\pip: | Buns!
        \\pip: | A bun is 3, you have 5.
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\> pick 1
        \\ok
        \\call pay(3)
        \\| 2 left, 0 tipped.
        \\  1 "Choose"
        \\  2 "Leave"
        \\> pick 1
        \\ok
        \\wait choose()
        \\> set gold = 3
        \\the game gives 'gold'
        \\> data goods "tests/dear.ziggy"
        \\the game holds its data: save the file, and it reloads
        \\> set chosen = .pie
        \\wait choose()
        \\> resume
        \\ok
        \\| You chose pie.
        \\  1 "Leave"
        \\game: pick "Leave"
        \\ended
        \\> save-test both
        \\saved tests/both.krtest
        \\
    , bench.out.written());
    try testing.expectEqualStrings(
        \\// both.krtest: a session saved with save-test (spec §11.4.3).
        \\
        \\seed 4
        \\
        \\set price(.bun) = 3
        \\set gold = 5
        \\
        \\send talk(pip)
        \\expect pip: | A bun is 3, you have 5.
        \\expect options: "Buy", "Choose", "Leave"
        \\
        \\send near(pip)
        \\expect pip: | Buns!
        \\
        \\set gold = 2
        \\
        \\pick "Buy"
        \\expect call pay(3)
        \\expect | 2 left, 0 tipped.
        \\expect options: "Choose", "Leave"
        \\
        \\pick "Choose"
        \\expect wait choose()
        \\
        \\set chosen = .pie
        \\
        \\resume
        \\expect | You chose pie.
        \\expect options: "Leave"
        \\
        \\pick "Leave"
        \\expect ended
        \\
    , try bench.saved("both"));
}

test "§11.3.8: a saved session that a test can't repeat says where it fails" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    bench.game.tips = true;
    try bench.type_line("start stall");
    try bench.type_line("pick \"Buy\"");
    try bench.type_line("save-test tip");
    try testing.expectEqualStrings(
        \\// tip.krtest: a session saved with save-test (spec §11.4.3).
        \\
        \\set price(.bun) = 3
        \\set gold = 5
        \\
        \\start stall
        \\expect pip: | A bun is 3, you have 5.
        \\expect options: "Buy", "Choose", "Leave"
        \\
        \\set gold = 2
        \\
        \\pick "Buy"
        \\// The game did this within the step: set tips = 3
        \\expect call pay(3)
        \\expect | 2 left, 3 tipped.
        \\expect options: "Choose", "Leave"
        \\
    , try bench.saved("tip"));
    // The game goes on from a save.
    const story = bench.game.story;
    const bytes = try bench.arena_state.allocator().alloc(u8, @intCast(try story.save_bytes()));
    var writer: std.Io.Writer = .fixed(bytes);
    try story.save_state(&writer);
    _ = try story.load_state(bytes, &.{});
    try bench.type_line("save-test loaded");
    try testing.expectEqualStrings(
        \\> start stall
        \\ok
        \\pip: | A bun is 3, you have 5.
        \\  1 "Buy"
        \\  2 "Choose"
        \\  3 "Leave"
        \\> pick "Buy"
        \\ok
        \\game: set tips = 3
        \\call pay(3)
        \\| 2 left, 3 tipped.
        \\  1 "Choose"
        \\  2 "Leave"
        \\> save-test tip
        \\saved tests/tip.krtest
        \\as it stands it fails:
        \\tests/tip.krtest:15: expected | 2 left, 3 tipped.; came | 2 left, 0 tipped.
        \\game: load
        \\  1 "Choose"
        \\  2 "Leave"
        \\> save-test loaded
        \\not saved: the game loaded a save, whose state a story test can't set
        \\
    , bench.out.written());
}
