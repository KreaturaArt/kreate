//! Data replacements (replacements.zig, spec §3.6.9): what a story reads from one, which
//! ones it refuses, and what becomes of the data its state holds.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const runtime = @import("runtime");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const Linked = compiler.story_linked.Linked;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const schema =
    \\$ = Data
    \\
    \\struct Data {
    \\    /// kreate: enum Card
    \\    cards: {:}Card,
    \\    costs: {:}int,
    \\    pile: []Card,
    \\    /// kreate: item Card
    \\    best: any,
    \\    /// kreate: area
    \\    opening: bytes,
    \\    /// kreate: plural
    \\    moths: []bytes,
    \\    extra: {:}int,
    \\
    \\    struct Card { power: int, }
    \\}
    \\
;

const shipped =
    \\.cards = { "moth": .{ .power = 1 }, "owl": .{ .power = 2 } },
    \\.costs = { "moth": 10, "owl": 20 },
    \\.pile = [.{ .power = 3 }, .{ .power = 4 }],
    \\.best = .owl,
    \\.opening = "shop",
    \\.moths = ["moth", "moths"],
    \\.extra = { "gold": 5 },
    \\
;

/// Every value another, and every map in another order.
const patched =
    \\.moths = ["moth", "many moths"],
    \\.extra = {},
    \\.opening = "finds",
    \\.best = .moth,
    \\.pile = [.{ .power = 30 }, .{ .power = 40 }, .{ .power = 50 }],
    \\.costs = { "newt": 1, "owl": 200, "moth": 100 },
    \\.cards = { "owl": .{ .power = 21 }, "moth": .{ .power = 11 } },
    \\
;

/// `shipped` with one card in its pile.
const short_pile =
    \\.cards = { "moth": .{ .power = 1 }, "owl": .{ .power = 2 } },
    \\.costs = { "moth": 10, "owl": 20 },
    \\.pile = [.{ .power = 9 }],
    \\.best = .owl,
    \\.opening = "shop",
    \\.moths = ["moth", "moths"],
    \\.extra = { "gold": 5 },
    \\
;

const source =
    \\extern routine show(card) @wait
    \\enum Moment: .found
    \\on happen(.found): finds
    \\
    \\var strength = data.cards.moth.power
    \\var top = @field(data.pile, 0)
    \\var held = data.cards.owl
    \\
    \\area shop
    \\    var local = @field(data.pile, 0)
    \\    cue stall again
    \\        | {data.cards.moth.power} {data.best.power} {.owl.power} {@count(data.pile)}
    \\        | {@plural_of(2, data.moths)} {@field(data.costs, .moth)} {strength}
    \\        | {top.power} {held.power} {local.power}
    \\        top = @field(data.pile, 1)
    \\        local = @field(data.pile, 1)
    \\        do again ? Buy for {data.cards.moth.power}
    \\            | Bought.
    \\        do display again ? Show
    \\            show(@field(data.pile, 1))
    \\            | Shown.
    \\    end cue
    \\end area
    \\
    \\area finds @event
    \\    var card = data.cards.moth
    \\    cue find again
    \\        | Found {card.power}.
    \\    end cue
    \\end area
    \\
;

fn binds_all(context: ?*anyopaque, routine: u32) bool {
    _ = .{ context, routine };
    return true;
}

fn call_nothing(
    context: ?*anyopaque,
    story: *Story,
    routine: u32,
    arguments: []const runtime.values.Value,
    heap: *const runtime.values.Heap,
) void {
    _ = .{ context, story, routine, arguments, heap };
}

const binding: Host = .{ .binds_routine = binds_all, .call_routine = call_nothing };

fn link_with(arena: std.mem.Allocator, script: []const u8) !*const Linked {
    return kreate_testing.link(arena, &.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "data.ziggy", .bytes = shipped },
        .{ .path = "data.ziggy-schema", .bytes = schema },
    });
}

/// A story and the memory of what it is given.
const Playing = struct {
    arena: std.mem.Allocator,
    story: *Story,
    diagnostic: kreate_data.Diagnostic = .{},
    lost_buffer: [8]Story.Lost = undefined,

    fn init(arena: std.mem.Allocator, script: []const u8) !Playing {
        const linked = try link_with(arena, script);
        return .{
            .arena = arena,
            .story = try kreate_testing.story_of(arena, linked, binding),
        };
    }

    fn set(playing: *Playing, document: []const u8) !Story.Replaced {
        const bytes = Story.data_memory_bytes(document.len);
        const memory = try playing.arena.alignedAlloc(u8, alignment, @intCast(bytes));
        // The story keeps its own copy.
        const given = try playing.arena.dupe(u8, document);
        defer @memset(given, 0);
        return playing.story.set_data(
            "data",
            given,
            memory,
            &playing.diagnostic,
            &playing.lost_buffer,
        );
    }

    /// The run from `shop`, with `picks`.
    fn play(playing: *Playing, picks: []const u32) ![]const u8 {
        return kreate_testing.transcript(playing.arena, playing.story, "shop", picks);
    }

    fn power_of(playing: *Playing, variable: []const u8) []const u8 {
        const story = playing.story;
        const data = kreate_testing.value_of(story, variable).?.data;
        const document = &story.documents[data.data_file].?.document;
        return document.text(document.value(document.node(data.node).first_child));
    }

    fn expect_lost(playing: *Playing, replaced: Story.Replaced, expected: []const u8) !void {
        var text: std.Io.Writer.Allocating = .init(playing.arena);
        for (replaced.lost) |lost| {
            try text.writer.print("{t} ", .{lost});
            try playing.story.write_lost(lost, &text.writer);
            try text.writer.writeAll("\n");
        }
        try testing.expectEqualStrings(expected, text.written());
        try testing.expectEqual(replaced.lost.len, replaced.lost_count);
    }

    fn saved(playing: *Playing) ![]const u8 {
        var text: std.Io.Writer.Allocating = .init(playing.arena);
        try playing.story.save_state(&text.writer);
        return text.written();
    }
};

const shipped_run =
    \\1 2 2 2
    \\moths 10 1
    \\3 2 3
    \\= menu
    \\  1. Buy for 1
    \\  2. Show
    \\
;

test "every read of a replaced file is the replacement's, until it is cleared" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var playing: Playing = try .init(arena_state.allocator(), source);
    const story = playing.story;
    try testing.expectEqualStrings(shipped_run, try playing.play(&.{}));
    try story.stop();
    try testing.expectEqualStrings("4", playing.power_of("top"));

    // `strength` keeps its number (§4.2.4), and `top`, `held` and `local` their places.
    const save = try playing.saved();
    const hash = try story.state_hash();
    try playing.expect_lost(try playing.set(patched), "");
    try testing.expectEqualStrings("40", playing.power_of("top"));
    try testing.expectEqualStrings("40", playing.power_of("shop.local"));
    // A replacement is no state: the save is the same.
    try testing.expectEqualStrings(save, try playing.saved());
    try testing.expectEqual(hash, try story.state_hash());
    try testing.expectEqualStrings(
        \\11 11 21 3
        \\many moths 100 1
        \\40 21 30
        \\= menu
        \\  1. Buy for 11
        \\  2. Show
        \\
    , try playing.play(&.{}));
    try story.stop();

    // A load keeps it, and a starting value reads the data as it is.
    const loaded = try story.load_state(save, &.{});
    try testing.expectEqual(0, loaded.dropped_count);
    try testing.expectEqualStrings("40", playing.power_of("top"));
    try testing.expectEqual(1, kreate_testing.value_of(story, "strength").?.whole);
    try story.start_values();
    try testing.expectEqual(11, kreate_testing.value_of(story, "strength").?.whole);
    try testing.expectEqualStrings("30", playing.power_of("top"));

    try playing.expect_lost(try story.clear_data("data", &.{}), "");
    try testing.expectEqualStrings("3", playing.power_of("top"));
    try playing.expect_lost(try story.clear_data("data", &.{}), "");
    try testing.expect(!story.starting.replaced);
    _ = try story.load_state(save, &.{});
    try testing.expectEqualStrings(save, try playing.saved());
}

test "a document that breaks the schema or the story is refused, and the one before stays" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var playing: Playing = try .init(arena, source);
    const cards = "{ \"moth\": .{ .power = 1 }, \"owl\": .{ .power = 2 } }";
    const costs = "{ \"moth\": 10, \"owl\": 20 }";
    const more = "{ \"moth\": .{ .power = 1 }, \"owl\": .{ .power = 2 }, " ++
        "\"newt\": .{ .power = 2 } }";
    const fewer = "{ \"moth\": .{ .power = 1 } }";
    // What is put for what in the shipped document, and the message at its place.
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ ".best = .owl,", ".best = ", "5:10: expected" },
        .{ ".best = .owl", ".best = 5", "4:9: " },
        .{ ".owl,", ".newt,", "4:9: '.newt' is no item of 'Card'" },
        .{ "\"shop\"", "\"finds.find\"", "5:12: 'finds.find' names no area" },
        .{ "\"shop\"", "\"\"", "5:12: '' names no area" },
        .{ cards, more, "1:61: 'newt' is a new item of 'Card': a replacement keeps the " ++
            "shipped keys" },
        .{ cards, fewer, "1:1: the map of 'Card' lacks its item 'owl'" },
        .{ costs, "{ \"moth\": 10 }", "2:10: this map lacks an entry 'owl': it has one for " ++
            "each item of 'Card' as shipped" },
        .{ costs, "{}", "2:10: this map lacks an entry 'moth': it has one for each item of " ++
            "'Card' as shipped" },
    };
    _ = try playing.set(patched);
    for (cases) |case| {
        const before, const after, const expected = case;
        const document = try std.mem.replaceOwned(u8, arena, shipped, before, after);
        try testing.expect(!std.mem.eql(u8, shipped, document));
        try testing.expectError(error.DataInvalid, playing.set(document));
        const diagnostic = &playing.diagnostic;
        try testing.expectEqualStrings("data.ziggy", diagnostic.path);
        const message = try std.fmt.allocPrint(arena, "{d}:{d}: {s}", .{
            diagnostic.line, diagnostic.column, diagnostic.message(),
        });
        try testing.expectStringStartsWith(message, expected);
        try testing.expectEqualStrings("30", playing.power_of("top"));
    }
    const long = try arena.alloc(u8, 1024 * 1024 + 1);
    @memset(long, ' ');
    try testing.expectError(error.DataInvalid, playing.set(long));
    try testing.expectEqualStrings("30", playing.power_of("top"));
}

test "a path a replacement lacks is a run-time error where it is read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var playing: Playing = try .init(arena_state.allocator(),
        \\area shop
        \\    cue stall again
        \\        | {data.extra.gold}
        \\    end cue
        \\end area
        \\
    );
    try testing.expectEqualStrings("5\n= ran out in shop\n", try playing.play(&.{}));
    const document = try std.mem.replaceOwned(u8, playing.arena, shipped, "gold", "tin");
    _ = try playing.set(document);
    try testing.expectEqualStrings(
        "= error DataMissing in shop.stall\n",
        try playing.play(&.{}),
    );
}

test "a list or a map that a replacement leaves out is empty, and a variable keeps it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var playing: Playing = try .init(arena_state.allocator(),
        \\var pile = data.pile
        \\var extra = data.extra
        \\area shop
        \\    cue stall again
        \\        | {@count(pile)} {@count(extra)} {@count(data.pile)}
        \\    end cue
        \\end area
        \\
    );
    const story = playing.story;
    const before = "2 1 2\n= ran out in shop\n";
    try testing.expectEqualStrings(before, try playing.play(&.{}));
    const without_pile = try std.mem.replaceOwned(u8, playing.arena, shipped,
        \\.pile = [.{ .power = 3 }, .{ .power = 4 }],
    , "");
    const bare = try std.mem.replaceOwned(u8, playing.arena, without_pile,
        \\.extra = { "gold": 5 },
    , "");
    const save = try playing.saved();
    try playing.expect_lost(try playing.set(bare), "");
    // The paths are the same, so the save is.
    try testing.expectEqualStrings(save, try playing.saved());
    try testing.expectEqualStrings("0 0 0\n= ran out in shop\n", try playing.play(&.{}));
    const save_bare = try playing.saved();
    try testing.expectEqual(0, (try story.load_state(save_bare, &.{})).dropped_count);
    try testing.expectEqualStrings(save_bare, try playing.saved());
    try playing.expect_lost(try story.clear_data("data", &.{}), "");
    try testing.expectEqualStrings(before, try playing.play(&.{}));

    // A map with an entry for each item can't go.
    const without_costs = try std.mem.replaceOwned(u8, playing.arena, shipped,
        \\.costs = { "moth": 10, "owl": 20 },
    , "");
    try testing.expectError(error.DataInvalid, playing.set(without_costs));
    const message = playing.diagnostic.message();
    try testing.expectStringStartsWith(message, "this map lacks an entry 'moth'");
}

test "data a replacement lacks: a variable starts again, its use and event are dropped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var playing: Playing = try .init(arena_state.allocator(), source);
    const story = playing.story;
    _ = try playing.play(&.{2});
    try testing.expectEqual(.data, std.meta.activeTag(story.waiting_use().?.arguments[0]));
    const heap: runtime.values.Heap = .{ .words = &.{} };
    for ([_][]const u8{ "held", "top", "held" }) |variable| {
        const value = kreate_testing.value_of(story, variable).?;
        const settings: []const story_module.EventSetting =
            &.{.{ .name = "card", .value = value }};
        const sent = try story.happen("found", .{ .settings = settings, .heap = &heap });
        try testing.expectEqual(.queued, sent);
    }
    try playing.expect_lost(try playing.set(short_pile),
        \\variable top
        \\variable shop.local
        \\use shop.display
        \\event found
        \\
    );
    try testing.expectEqualStrings("9", playing.power_of("top"));
    try testing.expectEqualStrings("9", playing.power_of("shop.local"));
    try testing.expectEqual(null, story.waiting_use());
    try testing.expectEqual(2, story.run.queue_count);
    // A save of it loads: nothing stands for a path that is gone.
    const save = try playing.saved();
    try testing.expectEqual(0, (try story.load_state(save, &.{})).dropped_count);
    try testing.expectEqualStrings(save, try playing.saved());
    // The run goes on with the area's next playable cue, and the events wait for its end.
    var text: std.Io.Writer.Allocating = .init(playing.arena);
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\1 2 2 1
        \\moths 10 1
        \\9 2 9
        \\= error DataMissing in shop.stall, 2 events dropped
        \\
    , text.written());
}

test "a variable that would lose its value without a starting value refuses the replacement" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var playing: Playing = try .init(arena_state.allocator(),
        \\var first = @field(data.pile, 0)
        \\var second = @field(data.pile, 1)
        \\area shop
        \\    var local = @field(data.pile, 1)
        \\    cue stall
        \\        | {local.power}
        \\        do ? Leave
        \\    end cue
        \\end area
        \\
    );
    const story = playing.story;
    try testing.expectError(error.DataMissing, playing.set(short_pile));
    try testing.expectEqualStrings("3", playing.power_of("first"));
    try testing.expectEqualStrings("4", playing.power_of("second"));
    try testing.expect(!story.starting.replaced);

    // An area's variable holds none then, as after a load, until the area's next visit.
    _ = try playing.play(&.{});
    try story.set_value("second", kreate_testing.value_of(story, "first").?, &.{ .words = &.{} });
    try playing.expect_lost(try playing.set(short_pile), "variable shop.local\n");
    try testing.expectEqual(null, kreate_testing.value_of(story, "shop.local"));
    try testing.expectEqualStrings("9", playing.power_of("second"));
}

test "a menu that waits is collected again on the new data" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var playing: Playing = try .init(arena_state.allocator(), source);
    const story = playing.story;
    _ = try playing.play(&.{});
    const run = &story.run;
    _ = try playing.set(patched);
    const title = run.menu.lines[story.offered()[0].title].text;
    try testing.expectEqualStrings("Buy for 11", run.menu.text_of(title));
    _ = try story.clear_data("data", &.{});
    const again = run.menu.lines[story.offered()[0].title].text;
    try testing.expectEqualStrings("Buy for 1", run.menu.text_of(again));
}

/// A host that replaces its data in a use, which is refused.
const Meddling = struct {
    failure: ?anyerror = null,

    fn call(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const runtime.values.Value,
        heap: *const runtime.values.Heap,
    ) void {
        _ = .{ routine, arguments, heap };
        const meddling: *Meddling = @ptrCast(@alignCast(context.?));
        _ = story.clear_data("data", &.{}) catch |failure| {
            meddling.failure = failure;
        };
    }
};

test "a replacement is refused during a step, before a pick's step and at an unknown path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var meddling: Meddling = .{};
    const story = try kreate_testing.story_of(arena, try link_with(arena, source), .{
        .context = &meddling,
        .binds_routine = binds_all,
        .call_routine = Meddling.call,
    });
    _ = try kreate_testing.transcript(arena, story, "shop", &.{});
    try story.pick(1);
    try testing.expectError(error.StepPending, story.clear_data("data", &.{}));
    _ = try story.step();
    try testing.expectEqual(error.EventInStep, meddling.failure.?);
    try story.@"resume"();
    try testing.expectError(error.StepPending, story.clear_data("data", &.{}));
    _ = try story.step();
    for ([_][]const u8{ "", "shop", "data.cards", "missing" }) |path| {
        try testing.expectError(error.UnknownPath, story.clear_data(path, &.{}));
    }
}

/// A story and its memory, one replacement's in each half of `memory` by turns.
const Fuzzing = struct {
    story: *Story,
    memory: [2][]align(story_module.alignment_max) u8,
};

const fuzz_document_bytes_max = 1024;

/// A document of the shipped or the patched one's lines, in any order, or of any bytes: it is
/// taken or refused, and either way the story plays on and its save loads.
fn replace_any(fuzzing: *const Fuzzing, smith: *testing.Smith) anyerror!void {
    const story = fuzzing.story;
    var no_diagnostic: kreate_data.Diagnostic = .{};
    var lost: [4]Story.Lost = undefined;
    _ = story.stop() catch {};
    _ = try story.clear_data("data", &lost);
    try story.start_values();
    try story.start(story.find_area("shop").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    if (smith.value(bool)) {
        try story.pick(1);
        _ = try story.step();
    }
    var taken_count: u32 = 0;
    for (0..4) |_| {
        var document: [fuzz_document_bytes_max]u8 = undefined;
        const bytes = write_any(&document, smith);
        // The one that stands keeps its memory.
        const memory = fuzzing.memory[taken_count % 2];
        const hash = try story.state_hash();
        if (story.set_data("data", bytes, memory, &no_diagnostic, &lost)) |replaced| {
            taken_count += 1;
            if (replaced.lost_count == 0 and !story.run.waiting) {
                try testing.expectEqual(hash, try story.state_hash());
            }
        } else |_| {
            try testing.expectEqual(hash, try story.state_hash());
        }
        var buffer: [16 * 1024]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try story.save_state(&writer);
        const loaded = try story.load_state(writer.buffered(), &.{});
        try testing.expectEqual(0, loaded.dropped_count);
        if (story.idle()) return;
        if (story.waiting_use() != null) try story.@"resume"();
        if (story.offered().len > 0) try story.pick(0);
        _ = story.step() catch return;
        if (story.idle()) return;
    }
}

/// A line for each field from one of the two documents, one byte changed now and then.
fn write_any(buffer: *[fuzz_document_bytes_max]u8, smith: *testing.Smith) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    var lines = std.mem.splitScalar(u8, shipped, '\n');
    while (lines.next()) |line| {
        const name = line[0 .. std.mem.indexOfScalar(u8, line, ' ') orelse continue];
        const other = std.mem.indexOf(u8, patched, name).?;
        const other_end = std.mem.indexOfScalarPos(u8, patched, other, '\n').?;
        const short = std.mem.indexOf(u8, short_pile, name).?;
        const short_end = std.mem.indexOfScalarPos(u8, short_pile, short, '\n').?;
        const chosen = switch (smith.index(3)) {
            0 => line,
            1 => patched[other..other_end],
            else => short_pile[short..short_end],
        };
        // Each line stands three times in the documents, which the buffer holds.
        writer.print("{s}\n", .{chosen}) catch unreachable;
    }
    const written = writer.buffered();
    if (smith.index(4) == 0) written[smith.index(written.len)] = smith.value(u8);
    return written;
}

test "fuzz: any document is taken or refused, and the story plays on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_with(arena, source);
    const bytes: usize = @intCast(Story.data_memory_bytes(fuzz_document_bytes_max));
    const fuzzing: Fuzzing = .{
        .story = try kreate_testing.story_of(arena, linked, binding),
        .memory = .{
            try arena.alignedAlloc(u8, alignment, bytes),
            try arena.alignedAlloc(u8, alignment, bytes),
        },
    };
    try testing.fuzz(&fuzzing, replace_any, .{});
}

test "§8.12.2: a replacement stays after a reset, which reads its starting values from it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &.{
        .{ .path = "story.krt", .bytes = source },
        .{ .path = "table/table.krt", .bytes = "var power = data.cards.moth.power\n" },
        .{ .path = "data.ziggy", .bytes = shipped },
        .{ .path = "data.ziggy-schema", .bytes = schema },
    });
    var playing: Playing = .{
        .arena = arena,
        .story = try kreate_testing.story_of(arena, linked, binding),
    };
    const story = playing.story;
    try playing.expect_lost(try playing.set(patched), "");
    try testing.expectEqual(1, kreate_testing.value_of(story, "table.power").?.whole);
    try story.reset(&.{"table"});
    try testing.expect(story.starting.replaced);
    try testing.expectEqual(11, kreate_testing.value_of(story, "table.power").?.whole);
    try testing.expectEqual(1, kreate_testing.value_of(story, "strength").?.whole);
}
