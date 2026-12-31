//! Previews of an option (preview.zig, spec §11.1.12): the calls a pick would make, where a
//! preview stops, and that the story is as it was after one.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Host = story_module.Host;
const Story = story_module.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;

const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);
const no_heap: Heap = .{ .words = &.{} };

/// Binds every extern but the routine `sing` and the function `luck`; counts what is called.
const Core = struct {
    routine_calls: u32 = 0,
    function_calls: u32 = 0,
    story: ?*const Story = null,

    fn host(core: *Core) Host {
        return .{
            .context = core,
            .binds_function = binds_function,
            .call_function = call_function,
            .binds_routine = binds_routine,
            .call_routine = call_routine,
        };
    }

    // The story asks at its init, when the test has no name of it yet: by the records' order.
    fn binds_function(_: ?*anyopaque, function: u32) bool {
        return function == 0;
    }

    fn binds_routine(_: ?*anyopaque, routine: u32) bool {
        return routine != 0;
    }

    fn call_function(
        context: ?*anyopaque,
        function: u32,
        arguments: []const Value,
        heap: *Heap,
    ) runtime.evaluate.Error!?Value {
        const core: *Core = @ptrCast(@alignCast(context.?));
        _ = heap;
        assert(function == 0 and arguments.len == 0);
        core.function_calls += 1;
        return .{ .whole = 70 };
    }

    fn call_routine(
        context: ?*anyopaque,
        _: *Story,
        _: u32,
        _: []const Value,
        _: *const Heap,
    ) void {
        const core: *Core = @ptrCast(@alignCast(context.?));
        core.routine_calls += 1;
    }
};

const externs =
    \\enum Relic: .bone, .coin, .bell
    \\extern function hp = 5
    \\extern function luck = 1
    \\extern routine sing(times: int)
    \\    lose_hp(times)
    \\end routine
    \\extern routine lose_hp(amount: int)
    \\extern routine add_relic(relic: .Relic)
    \\extern routine say_to(name: text, share: float)
    \\extern routine fight(rounds: int) @wait
    \\var spent = 1
    \\var kept = []
    \\
;

const Previewed = struct {
    story: *Story,
    core: *Core,
    memory: []align(story_module.alignment_max) u8,

    fn init(arena: std.mem.Allocator, comptime source: []const u8) !Previewed {
        const core = try arena.create(Core);
        core.* = .{};
        const story = try kreate_testing.story_from(arena, externs ++ source, core.host());
        const bytes: usize = @intCast(Story.preview_memory_bytes(story.linked));
        const memory = try arena.alignedAlloc(u8, alignment, bytes);
        try story.start(story.find_area("a").?, &.{}, &no_heap);
        try testing.expectEqual(.menu, (try story.step()).end);
        return .{ .story = story, .core = core, .memory = memory };
    }

    /// The preview of the option at `place`, as `lose_hp(6), fight(2) = waits`.
    fn text(previewed: Previewed, arena: std.mem.Allocator, place: u32) ![]const u8 {
        const story = previewed.story;
        const hash = try story.state_hash();
        const streams = try arena.dupe(u64, story.state.streams);
        const calls = previewed.core.routine_calls;
        const preview = try story.preview(place, previewed.memory);
        // Nothing was called, and the state, its streams too, is as it was.
        try testing.expectEqual(calls, previewed.core.routine_calls);
        try testing.expectEqual(hash, try story.state_hash());
        try testing.expectEqualSlices(u64, streams, story.state.streams);
        var writer: std.Io.Writer.Allocating = .init(arena);
        const out = &writer.writer;
        const tree = &story.linked.tree;
        for (preview.calls) |call| {
            const routine = story.linked.tables.routines[call.routine].declaration.to_int();
            try out.print("{s}(", .{tree.strings.get(tree.declarations[routine].name)});
            try kreate_testing.write_arguments(story, out, call.arguments, &preview.heap);
            try out.writeAll(") ");
        }
        try out.print("= {t}", .{preview.end});
        return writer.written();
    }
};

fn repeated(comptime text: []const u8, comptime count: u32) []const u8 {
    var result: []const u8 = "";
    for (0..count) |_| result = result ++ text;
    return result;
}

fn expect_previews(comptime rows: []const u8, expected: []const []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const previewed: Previewed = try .init(arena, rows);
    try testing.expectEqual(expected.len, previewed.story.offered().len);
    for (expected, 0..) |wanted, place| {
        try testing.expectEqualStrings(wanted, try previewed.text(arena, @intCast(place)));
    }
    // The run goes on as if nothing had been asked.
    try previewed.story.pick(0);
    _ = try previewed.story.step();
}

test "§11.1.12: an option's calls with their arguments, over what its rows set" {
    try expect_previews(
        \\area a
        \\    cue c
        \\        do ? Join the act
        \\            | You {if hp > 3: limp / crawl} in.
        \\            lose_hp(6)
        \\            add_relic(.bell)
        \\        do ? Count
        \\            spent + 2
        \\            kept = [.bone, .coin]
        \\            lose_hp(spent)
        \\            if kept has .coin: add_relic(.coin)
        \\            else: add_relic(.bone)
        \\            if @times(pay) > 0: lose_hp(1)
        \\        do pay ? Pay
        \\            if @times(pay) == 1: say_to("Ada" + spent, 0.5)
        \\            sing(3)
        \\            @cycle: lose_hp(10)
        \\            else: lose_hp(20)
        \\            finish
        \\        do ? Too dear
        \\            wants hp > 100
        \\            else: | You can't.
        \\            lose_hp(hp)
        \\        do ? Nothing
        \\            | Nothing.
        \\    end cue
        \\end area
        \\
    , &.{
        "lose_hp(6) add_relic(bell) = rows_ended",
        "lose_hp(3) add_relic(coin) = rows_ended",
        "say_to(\"Ada1\", 0.5) lose_hp(3) lose_hp(10) = finished",
        "lose_hp(70) = rows_ended",
        "= rows_ended",
    });
}

test "§11.1.12: a preview stops at what isn't known before the pick, and says why" {
    try expect_previews(
        \\area a
        \\    cue c
        \\        do ? Roll
        \\            lose_hp(1)
        \\            lose_hp(@random(1, 6))
        \\        do ? Draw
        \\            add_relic(@random_item(.Relic))
        \\        do ? Shuffle
        \\            @shuffle: lose_hp(1)
        \\            else: lose_hp(2)
        \\        do ? Ask
        \\            lose_hp(2)
        \\            ask
        \\                do ? Yes
        \\                    lose_hp(3)
        \\            end ask
        \\        do ? Fight
        \\            fight(2)
        \\            lose_hp(4)
        \\        do ? Leave
        \\            lose_hp(5)
        \\            go b(n = 3)
        \\        do ? Read after
        \\            lose_hp(hp - 60)
        \\            lose_hp(luck)
        \\            if hp > 60: lose_hp(6)
        \\        do ? Many
        \\            many(4)
        \\    end cue
        \\end area
        \\area b
        \\    var n = 0
        \\    cue c
        \\        lose_hp(7)
        \\    end cue
        \\end area
        \\routine many(n)
        \\    lose_hp(n)
        \\    lose_hp(n)
        \\    lose_hp(n)
        \\    lose_hp(n)
        \\    lose_hp(n)
        \\    lose_hp(n)
        \\    lose_hp(n)
        \\    if n > 0: many_more(n)
        \\    lose_hp(100)
        \\end routine
        \\routine many_more(n)
        \\    most(n)
        \\    most(n)
        \\    most(n)
        \\end routine
        \\routine most(n)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\    lose_hp(n + 1)
        \\end routine
        \\
    , &.{
        "lose_hp(1) = draws",
        "= draws",
        "= draws",
        "lose_hp(2) = asks",
        "fight(2) = waits",
        "lose_hp(5) = moves",
        "lose_hp(10) lose_hp(1) = reads_after_call",
        comptime repeated("lose_hp(4) ", 7) ++ repeated("lose_hp(5) ", 25) ++ "= full",
    });
}

test "§11.1.12: long texts fill a preview, and the first call always fits" {
    const long = comptime repeated("xxxxxxxxxx", 100);
    try expect_previews("function long = \"" ++ long ++ "\"\n" ++
        \\area a
        \\    cue c
        \\        do ? Shout
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\            say_to(long, 1.0)
        \\    end cue
        \\end area
        \\
    , &.{comptime repeated("say_to(\"" ++ long ++ "\", 1) ", 6) ++ "= full"});
}

test "§11.1.12: an ask's option, whose own rows alone are previewed, and its error" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const previewed: Previewed = try .init(arena,
        \\area a
        \\    var paid = 0
        \\    cue c
        \\        paid = 4
        \\        ask
        \\            do ? Pay
        \\                lose_hp(paid)
        \\            do ? Break
        \\                lose_hp(1)
        \\                paid = 1 / (paid - 4)
        \\        end ask
        \\        lose_hp(9)
        \\        | Paid.
        \\    end cue
        \\end area
        \\
    );
    const story = previewed.story;
    try testing.expectEqualStrings("lose_hp(4) = rows_ended", try previewed.text(arena, 0));
    // An error of the rows is the preview's: the run goes on, and the pick would meet it.
    const hash = try story.state_hash();
    try testing.expectError(error.DivisionByZero, story.preview(1, previewed.memory));
    try testing.expectEqual(hash, try story.state_hash());
    try testing.expect(story.fault == null and !story.idle());
    try testing.expectError(error.NoSuchOption, story.preview(2, previewed.memory));
    try story.pick(0);
    try testing.expectError(error.NoMenu, story.preview(0, previewed.memory));
    try testing.expectEqual(.ran_out, (try story.step()).end);
    try testing.expectEqual(2, previewed.core.routine_calls);
    try testing.expectError(error.NoRun, story.preview(0, previewed.memory));
}
