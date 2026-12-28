//! Events and dispatch (events.zig, spec §8.7, §8.9.3): `happen` sent to test stories,
//! each written out with what it did and the run it started.

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const EventSetting = story_module.EventSetting;
const Heap = runtime.values.Heap;
const Entry = compiler.story_files.Entry;

/// Writes `> happen(item): sent`, then the steps of the run it started, if it did.
fn send(
    story: *Story,
    writer: *std.Io.Writer,
    item: []const u8,
    settings: []const EventSetting,
    heap: *const Heap,
) !void {
    const sent = story.happen(item, settings, heap) catch |failure| {
        try writer.print("> happen({s}): error {t}\n", .{ item, failure });
        return;
    };
    try writer.print("> happen({s}): {t}\n", .{ item, sent });
    if (!story.idle()) try kreate_testing.write_steps(story, writer, &.{});
}

/// Sends each item of `items` without settings to a story of `entries`, written out.
fn expect_sends(entries: []const Entry, items: []const []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const owned = try arena.dupe(Entry, entries);
    const linked = try kreate_testing.link(arena, owned);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    var text: std.Io.Writer.Allocating = .init(arena);
    const no_heap: Heap = .{ .words = &.{} };
    for (items) |item| try send(story, &text.writer, item, &.{}, &no_heap);
    try testing.expectEqualStrings(expected, text.written());
}

test "the most specific line answers alone: its item's, its enum's, then one without a key" {
    try expect_sends(&.{.{ .path = "story.krt", .bytes =
        \\enum Moment: .fireworks, .rain
        \\enum Other: .bell
        \\
        \\on happen(.fireworks): fireworks
        \\on happen(.Moment): weather
        \\on happen: anything
        \\
        \\area fireworks
        \\    cue show once
        \\        | Bang.
        \\    end cue
        \\end area
        \\area weather
        \\    cue rain again
        \\        | Drip.
        \\    end cue
        \\end area
        \\area anything
        \\    cue c again
        \\        | Something.
        \\    end cue
        \\end area
        \\
    }}, &.{ "fireworks", "fireworks", "rain", "bell", "thunder" },
        \\> happen(fireworks): started
        \\Bang.
        \\= ran out in fireworks
        \\> happen(fireworks): unanswered
        \\> happen(rain): started
        \\Drip.
        \\= ran out in weather
        \\> happen(bell): started
        \\Something.
        \\= ran out in anything
        \\> happen(thunder): unknown
        \\
    );
}

test "the first area of the line that would play answers, so a played standoff steps aside" {
    try expect_sends(&.{.{ .path = "story.krt", .bytes =
        \\enum Moment: .knock
        \\on happen(.knock): standoff or square
        \\
        \\area standoff
        \\    cue face_off once
        \\        | Stop right there.
        \\    end cue
        \\end area
        \\area square
        \\    cue c again
        \\        | The square is quiet.
        \\    end cue
        \\end area
        \\
    }}, &.{ "knock", "knock" },
        \\> happen(knock): started
        \\Stop right there.
        \\= ran out in standoff
        \\> happen(knock): started
        \\The square is quiet.
        \\= ran out in square
        \\
    );
}

test "a level's line answers while it is loaded, and the root's when the level has none" {
    try expect_sends(&.{
        .{ .path = "fair/fair.krt", .bytes =
        \\on happen(.x): fair_x
        \\area fair_x
        \\    cue c once
        \\        | Fair x.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "market/market.krt", .bytes =
        \\area stall
        \\    cue c
        \\        | A stall.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\enum Moment: .x, .y
        \\on happen(.x): root_x
        \\on happen(.y): root_y
        \\area root_x
        \\    cue c again
        \\        | Root x.
        \\    end cue
        \\end area
        \\area root_y
        \\    cue c again
        \\        | Root y.
        \\    end cue
        \\end area
        \\
        },
    }, &.{"x"},
        \\> happen(x): started
        \\Root x.
        \\= ran out in root_x
        \\
    );
}

test "set_level picks the lines that apply" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try arena.dupe(Entry, &.{
        .{ .path = "fair/fair.krt", .bytes =
        \\on happen(.x): fair_x
        \\area fair_x
        \\    cue c once
        \\        | Fair x.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "market/market.krt", .bytes =
        \\area stall
        \\    cue c
        \\        | A stall.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\enum Moment: .x, .y
        \\on happen(.x): root_x
        \\on happen(.y): root_y
        \\area root_x
        \\    cue c again
        \\        | Root x.
        \\    end cue
        \\end area
        \\area root_y
        \\    cue c again
        \\        | Root y.
        \\    end cue
        \\end area
        \\
        },
    });
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    const no_heap: Heap = .{ .words = &.{} };
    try story.set_level("fair");
    try send(story, writer, "x", &.{}, &no_heap);
    try send(story, writer, "x", &.{}, &no_heap);
    try send(story, writer, "y", &.{}, &no_heap);
    try story.set_level("market");
    try send(story, writer, "x", &.{}, &no_heap);
    try story.set_level(null);
    try send(story, writer, "x", &.{}, &no_heap);
    try testing.expectError(error.UnknownPath, story.set_level("harbour"));
    try testing.expectError(error.UnknownPath, story.set_level("root_x"));
    try testing.expectEqualStrings(
        \\> happen(x): started
        \\Fair x.
        \\= ran out in fair_x
        \\> happen(x): unanswered
        \\> happen(y): started
        \\Root y.
        \\= ran out in root_y
        \\> happen(x): started
        \\Root x.
        \\= ran out in root_x
        \\> happen(x): started
        \\Root x.
        \\= ran out in root_x
        \\
    , text.written());
}

test "an event's settings set each area's variables, in its trial runs and in the visit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\enum Card: .owl, .moth
        \\enum Moment: .sacrificed, .other
        \\on happen(.sacrificed): moth_only or any_card
        \\on happen(.other): any_card or bare
        \\
        \\area moth_only
        \\    var spent = .owl
        \\    var count = 0
        \\    cue c again
        \\        needs spent == .moth
        \\        | A moth, {count}.
        \\    end cue
        \\end area
        \\area any_card
        \\    var count = 0
        \\    var spent = .owl
        \\    cue c again
        \\        | Spent {count}.
        \\    end cue
        \\end area
        \\area bare
        \\    cue c again
        \\        | Bare.
        \\    end cue
        \\end area
        \\
    , .unbound);
    var words: [64]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const moth = try story.item_value(story.find_item("moth").?, &heap);
    const owl = try story.item_value(story.find_item("owl").?, &heap);
    const two: runtime.values.Value = .{ .whole = 2 };
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    try send(story, writer, "sacrificed", &.{
        .{ .name = "spent", .value = moth },
        .{ .name = "count", .value = two },
    }, &heap);
    try send(story, writer, "sacrificed", &.{.{ .name = "spent", .value = owl }}, &heap);
    try send(story, writer, "sacrificed", &.{.{ .name = "spend", .value = owl }}, &heap);
    try send(story, writer, "sacrificed", &.{.{ .name = "count", .value = owl }}, &heap);
    try send(story, writer, "sacrificed", &.{
        .{ .name = "count", .value = two },
        .{ .name = "count", .value = two },
    }, &heap);
    // `bare` declares no `count`.
    try send(story, writer, "other", &.{.{ .name = "count", .value = two }}, &heap);
    try send(story, writer, "other", &.{}, &heap);
    try testing.expectEqualStrings(
        \\> happen(sacrificed): started
        \\A moth, 2.
        \\= ran out in moth_only
        \\> happen(sacrificed): started
        \\Spent 0.
        \\= ran out in any_card
        \\> happen(sacrificed): unknown
        \\> happen(sacrificed): unknown
        \\> happen(sacrificed): unknown
        \\> happen(other): unknown
        \\> happen(other): started
        \\Spent 0.
        \\= ran out in any_card
        \\
    , text.written());
}
