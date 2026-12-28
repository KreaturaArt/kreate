//! Barks (spec §8.8): a bark area answers `happen` with one cue, at once, while the story
//! idles or while a run waits, and leaves the run as it was.

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const EventSetting = story_module.EventSetting;
const Heap = runtime.values.Heap;

const no_heap: Heap = .{ .words = &.{} };

/// Writes `> happen(item): sent`, then the bark's lines.
fn send(
    story: *Story,
    writer: *std.Io.Writer,
    item: []const u8,
    settings: []const EventSetting,
    heap: *const Heap,
) !void {
    const sent = story.happen(item, settings, heap, false) catch |failure| {
        try writer.print("> happen({s}): error {t}\n", .{ item, failure });
        return;
    };
    try writer.print("> happen({s}): {t}\n", .{ item, sent });
    try kreate_testing.write_lines(story, &story.run.bark, writer);
}

const fair =
    \\enum Moment: .fireworks, .sacrificed
    \\enum Card: .owl, .moth
    \\on happen(.fireworks): fireworks_show
    \\on happen(.sacrificed): sacrifice
    \\
    \\character oskar
    \\    | Oskar
    \\end character
    \\
    \\area fireworks_show bark
    \\    cue first once
    \\        | The sky bursts.
    \\    end cue
    \\    cue later again
    \\        oskar: (booming) | More fireworks!
    \\    end cue
    \\end area
    \\area sacrifice bark
    \\    var spent = .owl
    \\    cue moth again
    \\        needs spent == .moth
    \\        | A moth for the board.
    \\    end cue
    \\end area
    \\area talk
    \\    cue seen
    \\        needs fireworks_show
    \\        | You saw the fireworks.
    \\        ask
    \\            do ? Nod
    \\                | You nod.
    \\        end ask
    \\        | Done.
    \\    end cue
    \\    cue stay again
    \\        do again ? Stay
    \\    end cue
    \\end area
    \\
;

test "a bark plays one cue at once, while the story idles" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, fair, .unbound);
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    try send(story, writer, "fireworks", &.{}, &no_heap);
    try send(story, writer, "fireworks", &.{}, &no_heap);
    try testing.expect(story.idle());
    try testing.expectEqualStrings(
        \\> happen(fireworks): barked
        \\The sky bursts.
        \\> happen(fireworks): barked
        \\oskar [Oskar] (booming) : More fireworks!
        \\
    , text.written());
    // Other cues read its history (§8.8.3).
    try testing.expectEqual(2, story.state.areas[story.find_area("fireworks_show").?].visits);
}

test "a bark plays while a run waits for an ask's pick, and leaves the run as it was" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, fair, .unbound);
    var words: [16]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const moth = try story.item_value(story.find_item("moth").?, &heap);
    const owl = try story.item_value(story.find_item("owl").?, &heap);
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    try send(story, writer, "fireworks", &.{}, &no_heap);
    const talk = story.find_area("talk").?;
    try story.start(talk, &.{}, &no_heap);
    try kreate_testing.write_steps(story, writer, &.{});
    try send(story, writer, "sacrificed", &.{.{ .name = "spent", .value = moth }}, &heap);
    try send(story, writer, "sacrificed", &.{.{ .name = "spent", .value = owl }}, &heap);
    try testing.expectEqual(talk, story.state.area);
    // The step's lines stay the host's until the next step.
    try kreate_testing.write_lines(story, &story.run.output, writer);
    try story.pick(0);
    try kreate_testing.write_steps(story, writer, &.{});
    try testing.expectEqualStrings(
        \\> happen(fireworks): barked
        \\The sky bursts.
        \\You saw the fireworks.
        \\= menu
        \\  1. Nod
        \\> happen(sacrificed): barked
        \\A moth for the board.
        \\> happen(sacrificed): unanswered
        \\You saw the fireworks.
        \\You nod.
        \\Done.
        \\= menu
        \\  1. Stay
        \\
    , text.written());
}

test "§9.4.2: the story's tags go with its first line, a step's or a bark's, once" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const tagged = try std.fmt.allocPrint(arena, "# title: Fair\n{s}", .{fair});
    const story = try kreate_testing.story_from(arena, tagged, .unbound);
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    try story.start(story.find_area("talk").?, &.{}, &no_heap);
    try kreate_testing.write_steps(story, writer, &.{});
    try send(story, writer, "fireworks", &.{}, &no_heap);
    try testing.expectEqualStrings(
        \\= menu
        \\  1. Stay
        \\> happen(fireworks): barked
        \\The sky bursts. #title: Fair
        \\
    , text.written());
    text.clearRetainingCapacity();
    try story.pick(0);
    try kreate_testing.write_steps(story, writer, &.{});
    try send(story, writer, "fireworks", &.{}, &no_heap);
    // The step after prints without them.
    try testing.expectEqualStrings(
        \\You saw the fireworks.
        \\= menu
        \\  1. Nod
        \\> happen(fireworks): barked
        \\oskar [Oskar] (booming) : More fireworks!
        \\
    , text.written());
}

test "a bark cue's rows hold only what §8.8.2 allows" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\enum Moment: .counted, .moved
        \\var count = 0
        \\on happen(.counted): counting
        \\on happen(.moved): moving
        \\area counting bark
        \\    cue c again
        \\        | Counting.
        \\        count + 1
        \\    end cue
        \\end area
        \\area moving bark
        \\    cue c again
        \\        go elsewhere
        \\    end cue
        \\end area
        \\area elsewhere
        \\    cue c
        \\        | Elsewhere.
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectError(error.NotBarkRow, story.happen("counted", &.{}, &no_heap, false));
    try testing.expectEqual(0, story.get_value("count").?.whole);
    try testing.expectError(error.NotBarkRow, story.happen("moved", &.{}, &no_heap, false));
    try testing.expect(story.idle());
    try testing.expectEqual(0, story.run.frames_count);
}
