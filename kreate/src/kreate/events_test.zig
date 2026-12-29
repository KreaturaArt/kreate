//! Events and dispatch (events.zig, spec §8.7, §8.9.3): `happen` sent to test stories,
//! each written out with what it did and the run it started.

const std = @import("std");
const testing = std.testing;
const limits = @import("core").limits;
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
    const sent = story.happen(item, .{ .settings = settings, .heap = heap }) catch |failure| {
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

test "during a run, an event waits, and is answered in arrival order when the run ends" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\enum Moment: .knock, .bell, .fireworks
        \\on happen(.knock): door
        \\on happen(.bell): bell
        \\on happen(.fireworks): show
        \\
        \\area talk
        \\    cue c
        \\        | Talking.
        \\        do ? Bye
        \\            | Bye.
        \\            finish
        \\    end cue
        \\end area
        \\area door
        \\    var who = ""
        \\    cue c again
        \\        | Knock knock: {who}.
        \\    end cue
        \\end area
        \\area bell
        \\    cue c again
        \\        | Ding.
        \\    end cue
        \\end area
        \\area show bark
        \\    cue c again
        \\        | Bang.
        \\    end cue
        \\end area
        \\
    , .unbound);
    var words: [16]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const who = try heap.add_text("the baker");
    const no_heap: Heap = .{ .words = &.{} };
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    try story.start(story.find_area("talk").?, &.{}, &no_heap);
    try kreate_testing.write_steps(story, writer, &.{});
    const sends = [_]struct { []const u8, bool }{
        .{ "knock", false }, .{ "bell", true }, .{ "fireworks", false }, .{ "bell", false },
    };
    for (sends) |sent| {
        const settings: []const EventSetting = if (sent[0][0] == 'k') &.{.{
            .name = "who",
            .value = who,
        }} else &.{};
        const result = try story.happen(sent[0], .{
            .settings = settings,
            .heap = &heap,
            .drop_if_busy = sent[1],
        });
        try writer.print("> happen({s}): {t}\n", .{ sent[0], result });
    }
    // The host's words may go once the event is sent.
    @memset(&words, 0);
    try story.pick(0);
    for (0..3) |_| try kreate_testing.write_steps(story, writer, &.{});
    try testing.expect(story.idle());
    try testing.expectEqual(0, story.run.queue_count);
    try testing.expectEqualStrings(
        \\Talking.
        \\= menu
        \\  1. Bye
        \\> happen(knock): queued
        \\> happen(bell): dropped
        \\> happen(fireworks): barked
        \\> happen(bell): queued
        \\Bye.
        \\= finished
        \\Knock knock: the baker.
        \\= ran out in door
        \\Ding.
        \\= ran out in bell
        \\
    , text.written());
}

test "the queue holds 16 events; one more is refused as busy, and stop answers them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\enum Moment: .knock
        \\on happen(.knock): door
        \\area talk
        \\    cue c again
        \\        do again ? Stay
        \\    end cue
        \\end area
        \\area door
        \\    cue c again
        \\        | Knock.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const no_heap: Heap = .{ .words = &.{} };
    try story.start(story.find_area("talk").?, &.{}, &no_heap);
    _ = try story.step();
    for (0..16) |_| {
        try testing.expectEqual(.queued, try story.happen("knock", .{}));
    }
    try testing.expectEqual(.busy, try story.happen("knock", .{}));
    try story.stop();
    // The first starts a run; the others wait for it.
    try testing.expect(!story.idle());
    try testing.expectEqual(15, story.run.queue_count);
    var plays: u32 = 0;
    for (0..32) |_| {
        if (story.idle()) break;
        _ = try story.step();
        plays += 1;
    }
    try testing.expectEqual(16, plays);
    try testing.expect(story.idle());
}

test "§13.1: an event carries at most 16 settings" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    const writer = &source.writer;
    try writer.writeAll("enum Moment: .deal\non happen(.deal): a\narea a\n");
    var settings: [limits.settings_per_event_max + 1]EventSetting = undefined;
    for (&settings, 0..) |*setting, place| {
        const name = try std.fmt.allocPrint(arena, "v{d}", .{place});
        try writer.print("    var {s} = 0\n", .{name});
        setting.* = .{ .name = name, .value = .{ .whole = @intCast(place) } };
    }
    try writer.writeAll("    cue c again\n        | {v0} {v15} {v16}\n    end cue\nend area\n");
    const story = try kreate_testing.story_from(arena, source.written(), .unbound);
    var text: std.Io.Writer.Allocating = .init(arena);
    const no_heap: Heap = .{ .words = &.{} };
    try send(story, &text.writer, "deal", &settings, &no_heap);
    try send(story, &text.writer, "deal", settings[0..limits.settings_per_event_max], &no_heap);
    try testing.expectEqualStrings(
        \\> happen(deal): unknown
        \\> happen(deal): started
        \\0 15 0
        \\= ran out in a
        \\
    , text.written());
}
