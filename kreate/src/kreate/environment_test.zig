//! The run's environment (environment.zig): variables, histories (spec §6.5), the run's
//! built-ins (§7) and extern functions (§4.4.7), each read through a function of a test
//! story whose state the test sets by hand.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const environment_module = @import("environment.zig");
const streams = @import("streams.zig");
const places_module = @import("places.zig");
const kreate_testing = @import("testing.zig");

const values = runtime.values;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Story = story_module.Story;
const Host = story_module.Host;
const Environment = environment_module.Environment;

/// The record of the function named `name`.
fn function_record(story: *const Story, name: []const u8) u32 {
    const tree = &story.linked.tree;
    for (story.linked.tables.functions, 0..) |function, record| {
        const declaration = tree.declarations[function.declaration.to_int()];
        if (std.mem.eql(u8, tree.strings.get(declaration.name), name)) return @intCast(record);
    }
    unreachable;
}

/// What the test story's function without inputs `name` gives, written as text, or its
/// error's name.
fn value_of(story: *Story, name: []const u8, buffer: []u8) ![]const u8 {
    // A story without areas has no stream: its functions roll none.
    var no_stream: u64 = 0;
    const streams_held = story.state.streams;
    const stream = if (streams_held.len > 0) &streams_held[0] else &no_stream;
    var environment: Environment = .{ .story = story, .stream = stream };
    return value_in(&environment, name, buffer);
}

fn value_in(environment: *Environment, name: []const u8, buffer: []u8) ![]const u8 {
    const story = environment.story;
    const buffers = story.starting.buffers;
    var heap: Heap = .{ .words = buffers.heap };
    var evaluator: evaluate.Evaluator(Environment) = .init(
        environment,
        &heap,
        buffers.stack,
        buffers.ends,
        core.limits.evaluation_steps_per_starting_value_max,
    );
    const callable = story.starting.callable_of(function_record(story, name));
    assert(!callable.table and callable.parameters == 0);
    var writer: std.Io.Writer = .fixed(buffer);
    const value = evaluator.run(callable.value) catch |failure| {
        try writer.print("error {t}", .{failure});
        return writer.buffered();
    };
    const context: runtime.operators.Context = .{ .heap = &heap, .enums = environment.enums() };
    switch (value) {
        .text => try writer.print("\"{s}\"", .{heap.text_bytes(value.text)}),
        .set => {
            try writer.writeAll("[");
            try runtime.operators.write_value(context, &writer, value);
            try writer.writeAll("]");
        },
        else => try runtime.operators.write_value(context, &writer, value),
    }
    return writer.buffered();
}

fn expect_value(story: *Story, name: []const u8, expected: []const u8) !void {
    var buffer: [256]u8 = undefined;
    const actual = try value_of(story, name, &buffer);
    testing.expectEqualStrings(expected, actual) catch |failure| {
        std.debug.print("function {s}\n", .{name});
        return failure;
    };
}

test "variables: folder ones from the start, an area's from its first visit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\enum Spice: .saffron, .clove, .mace
        \\var coins = 7
        \\var name = "Ann"
        \\var kept = [.saffron]
        \\function plus = coins + 1
        \\function greeting = name + "!"
        \\function both = kept + .mace
        \\function priced = shop.price + coins
        \\area shop
        \\    var price = 3
        \\    cue counter
        \\        | The counter.
        \\    end cue
        \\end area
        \\
    , .unbound);
    try expect_value(story, "plus", "8");
    try expect_value(story, "greeting", "\"Ann!\"");
    try expect_value(story, "both", "[saffron, mace]");
    try expect_value(story, "priced", "error NotVisited");
    const price = story.find_variable("shop.price").?;
    var heap: Heap = .{ .words = &.{} };
    try story.state.store(story.linked.variable_kinds, price, .{ .whole = 4 }, &heap);
    try expect_value(story, "priced", "11");
    // A store keeps its variable's type (§6.3).
    const coins = story.find_variable("coins").?;
    const kinds = story.linked.variable_kinds;
    const stored = story.state.store(kinds, coins, .{ .truth = true }, &heap);
    try testing.expectError(error.TypeMismatch, stored);
}

test "histories: a name, @times, @this_visit and @picks_since of cues, options and areas" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\area market
        \\    cue gate
        \\        | The gate.
        \\        do look ? Look around
        \\            | Stalls.
        \\    end cue
        \\    cue stall
        \\        | A stall.
        \\    end cue
        \\end area
        \\function seen = market.gate
        \\function times = @times(market.gate)
        \\function this_visit = @this_visit(market.gate)
        \\function since = @picks_since(market.gate)
        \\function stall_since = @picks_since(market.stall)
        \\function looked = market.look
        \\function look_times = @times(market.look)
        \\function look_visit = @this_visit(market.look)
        \\function visited = market
        \\function visits = @times(market)
        \\function market_since = @picks_since(market)
        \\function turns = @turns()
        \\
    , .unbound);
    try expect_value(story, "seen", "false");
    try expect_value(story, "times", "0");
    try expect_value(story, "this_visit", "0");
    try expect_value(story, "since", "-1");
    try expect_value(story, "visited", "false");
    try expect_value(story, "market_since", "-1");
    const state = &story.state;
    state.pick = 6;
    state.areas[0] = .{ .visits = 2, .visit_pick = 3 };
    state.cues[0] = .{
        .count = 3,
        .last_pick = 4,
        .visit = .{ .area = 0, .number = 2 },
        .visit_count = 1,
        .rows_visit = 2,
    };
    state.options[0] = .{
        .count = 1,
        .last_pick = 5,
        .visit = .{ .area = 0, .number = 1 },
        .visit_count = 1,
    };
    try expect_value(story, "seen", "true");
    try expect_value(story, "times", "3");
    try expect_value(story, "this_visit", "1");
    try expect_value(story, "since", "2");
    try expect_value(story, "stall_since", "-1");
    try expect_value(story, "looked", "true");
    try expect_value(story, "look_times", "1");
    // The option was picked in the area's first visit, not in its latest.
    try expect_value(story, "look_visit", "0");
    try expect_value(story, "visited", "true");
    try expect_value(story, "visits", "2");
    try expect_value(story, "market_since", "3");
    try expect_value(story, "turns", "6");
    state.areas[0].visits = 3;
    try expect_value(story, "this_visit", "0");
}

test "the run's built-ins: @choice_count, and @random and @random_item from the stream" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\enum Spice: .saffron, .clove, .mace
        \\function count = @choice_count()
        \\function die = @random(1, 6)
        \\function wrong = @random(6, 2 - 1)
        \\function one = @random_item(.Spice)
        \\function none = @random_item([])
        \\area market
        \\    cue gate
        \\        | The gate.
        \\    end cue
        \\end area
        \\
    , .unbound);
    // Init seeds with 0; `seed` seeds each stream from the seed and its area's path.
    try testing.expectEqual(streams.seeded(0, "market"), story.state.streams[0]);
    var stream = streams.seeded(7, "market");
    story.seed(7);
    try testing.expectEqual(stream, story.state.streams[0]);
    var environment: Environment = .{ .story = story, .stream = &story.state.streams[0] };
    environment.choice_count = 2;
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("2", try value_in(&environment, "count", &buffer));
    const die = try std.fmt.parseInt(i32, try value_in(&environment, "die", &buffer), 10);
    try testing.expectEqual(streams.roll(&stream, 1, 6), die);
    const wrong = try value_in(&environment, "wrong", &buffer);
    try testing.expectEqualStrings("error EmptyRange", wrong);
    const one = try value_in(&environment, "one", &buffer);
    const names = [_][]const u8{ "[saffron]", "[clove]", "[mace]" };
    try testing.expectEqualStrings(names[@intCast(streams.roll(&stream, 0, 2))], one);
    try testing.expectEqualStrings("[]", try value_in(&environment, "none", &buffer));
    // The stream rolled is the environment's own: a trial run's copy leaves the area's.
    var copy = story.state.streams[0];
    const before = story.state.streams[0];
    environment.stream = &copy;
    _ = try value_in(&environment, "die", &buffer);
    try testing.expectEqual(before, story.state.streams[0]);
}

const TestHost = struct {
    /// Null: the host gives no value, and the fallback runs.
    hp: ?Value = .{ .whole = 42 },
    calls: u32 = 0,
    bound: bool = true,

    fn binds(context: ?*anyopaque, function: u32) bool {
        const test_host: *TestHost = @ptrCast(@alignCast(context.?));
        // Function 0 is `hp`, 1 is `has_relic`; `rest` and the others aren't extern.
        return function == 0 and test_host.bound;
    }

    fn call(
        context: ?*anyopaque,
        function: u32,
        arguments: []const Value,
        heap: *Heap,
    ) evaluate.Error!?Value {
        const test_host: *TestHost = @ptrCast(@alignCast(context.?));
        assert(function == 0 and arguments.len == 0);
        test_host.calls += 1;
        const hp = test_host.hp orelse return null;
        return switch (hp) {
            .text => try heap.add_text("eighty"),
            else => hp,
        };
    }
};

test "extern functions: the host's value when it binds one, else the fallback" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var test_host: TestHost = .{};
    const host: Host = .{
        .context = &test_host,
        .binds_function = TestHost.binds,
        .call_function = TestHost.call,
    };
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\extern function hp = 80
        \\extern function has_relic(kind) = false
        \\function rest = hp + 1
        \\function relic = has_relic(1)
        \\
    , host);
    try testing.expect(story.functions_bound[0] and !story.functions_bound[1]);
    try expect_value(story, "rest", "43");
    try expect_value(story, "relic", "false");
    try testing.expectEqual(1, test_host.calls);
    // Worked out each time it is read, never cached (§4.4.7.3).
    test_host.hp = .{ .whole = 1 };
    try expect_value(story, "rest", "2");
    // A value of another type than the fallback's is a run-time error (§4.4.7.2).
    test_host.hp = .{ .text = .{ .start = 0, .bytes = 0 } };
    try expect_value(story, "rest", "error TypeMismatch");
    test_host.hp = .{ .truth = true };
    try expect_value(story, "rest", "error TypeMismatch");
    // A call the host declines gives the fallback, as an unbound one does (§4.4.7).
    test_host.hp = null;
    try expect_value(story, "rest", "81");

    // The host takes it back: nothing changes until the story asks again (§11.1.5).
    const calls = test_host.calls;
    test_host.bound = false;
    try testing.expect(story.functions_bound[0]);
    try story.bind();
    try testing.expect(!story.functions_bound[0]);
    try expect_value(story, "rest", "81");
    try testing.expectEqual(calls, test_host.calls);
}

test "nothing is bound within a step" {
    const Meddling = struct {
        failure: ?anyerror = null,

        fn binds(_: ?*anyopaque, _: u32) bool {
            return true;
        }

        fn call(
            context: ?*anyopaque,
            story: *Story,
            _: u32,
            _: []const Value,
            _: *const Heap,
        ) void {
            const meddling: *@This() = @ptrCast(@alignCast(context.?));
            if (story.bind()) |_| {} else |failure| meddling.failure = failure;
        }
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var meddling: Meddling = .{};
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\extern routine sound()
        \\area a
        \\    cue c
        \\        sound()
        \\    end cue
        \\end area
        \\
    , .{
        .context = &meddling,
        .binds_routine = Meddling.binds,
        .call_routine = Meddling.call,
    });
    _ = try kreate_testing.transcript(arena_state.allocator(), story, "a", &.{});
    try testing.expectEqual(error.EventInStep, meddling.failure.?);
    try story.bind();
}

test "paths into data from a variable's item and from a function's value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try arena.dupe(compiler.story_files.Entry, &.{
        .{ .path = "cards.ziggy-schema", .bytes =
        \\$ = Cards
        \\
        \\struct Cards {
        \\    /// kreate: enum Card
        \\    cards: {:}Card,
        \\
        \\    struct Card {
        \\        power: int,
        \\    }
        \\}
        \\
        },
        .{ .path = "cards.ziggy", .bytes =
        \\.{
        \\    .cards = {
        \\        "moth": .{ .power = 3 },
        \\        "owl": .{ .power = 5 },
        \\    },
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\var held = .moth
        \\function best = .owl
        \\function held_power = held.power
        \\function best_power = best.power
        \\
        },
    });
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try expect_value(story, "held_power", "3");
    try expect_value(story, "best_power", "5");
}

test "places: an option stands in its cue's area, one inside an ask too, a side cue's in none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\character wren
        \\    | Wren
        \\    cue aside side
        \\        do ? Wave
        \\            | She waves.
        \\    end cue
        \\end character
        \\area market
        \\    cue gate
        \\        ask
        \\            do ? Buy
        \\                ask
        \\                    do ? More
        \\                        | More.
        \\                end ask
        \\        end ask
        \\        do ? Leave
        \\            finish
        \\        with wren.aside
        \\    end cue
        \\end area
        \\
    , .unbound);
    const places = story.places;
    const tables = &story.linked.tables;
    try testing.expectEqual(2, places.cue_areas.len);
    for (tables.cues, places.cue_areas) |cue, area| {
        try testing.expectEqual(cue.flags.side, area == places_module.none);
    }
    var in_market: u32 = 0;
    for (places.option_areas) |area| in_market += @intFromBool(area == 0);
    try testing.expectEqual(3, in_market);
    try testing.expectEqual(4, places.option_areas.len);
}

test "a declaration's path: its folders, its scopes and its name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const linked = try kreate_testing.link_sample(arena_state.allocator(), "story");
    const tree = &linked.tree;
    var found: u32 = 0;
    for (linked.tables.cues) |cue| {
        const path: places_module.Path = .of(tree, cue.declaration.to_int());
        var buffer: [places_module.Path.bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try path.write(tree, &writer);
        if (std.mem.startsWith(u8, writer.buffered(), "market.square.")) found += 1;
        try testing.expect(path.count >= 2);
    }
    try testing.expect(found >= 1);
}
