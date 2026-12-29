//! Trial runs (trials.zig, spec §8.7.3): whether a visit would play a cue, worked out on a
//! test story, and the state left as it was.

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Setting = story_module.Setting;
const Heap = runtime.values.Heap;

const no_heap: Heap = .{ .words = &.{} };

fn tries(story: *Story, area: []const u8, settings: []const Setting) !bool {
    const record = story.find_area(area) orelse return error.TestUnexpectedResult;
    return story.would_play(record, settings, &no_heap);
}

test "a trial run tells whether a visit would play a cue, and changes nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\var open = false
        \\area a
        \\    var n = @random(1, 1000)
        \\    cue c
        \\        needs open and n > 0
        \\        | Open.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const area = story.find_area("a").?;
    const stream = story.state.streams[area];
    try testing.expect(!try tries(story, "a", &.{}));
    try story.set_value("open", .{ .truth = true }, &no_heap);
    try testing.expect(try tries(story, "a", &.{}));
    // The visit was given back: no visit, no variable held, the stream as it was.
    try testing.expectEqual(0, story.state.areas[area].visits);
    try testing.expectEqual(null, kreate_testing.value_of(story, "a.n"));
    try testing.expectEqual(stream, story.state.streams[area]);
    try testing.expect(story.idle());
}

test "a trial run's settings set the area's variables after they start" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\area a
        \\    var spent = 0
        \\    cue two
        \\        needs spent == 2
        \\        | Two.
        \\    end cue
        \\end area
        \\
    , .unbound);
    const spent = story.find_variable("a.spent").?;
    try testing.expect(!try tries(story, "a", &.{}));
    try testing.expect(!try tries(story, "a", &.{.{ .variable = spent, .value = .{
        .whole = 1,
    } }}));
    try testing.expect(try tries(story, "a", &.{.{ .variable = spent, .value = .{
        .whole = 2,
    } }}));
    try testing.expectEqual(null, kreate_testing.value_of(story, "a.spent"));
    const other = story.find_variable("a.spent").? + 1;
    try testing.expectError(error.NotAreaVariable, tries(story, "a", &.{.{
        .variable = other,
        .value = .{ .whole = 2 },
    }}));
}

test "a trial run counts the visit it would start, and a played `once` cue steps aside" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area first_visit
        \\    cue c
        \\        needs @times(first_visit) == 1
        \\        | First.
        \\    end cue
        \\end area
        \\area standoff
        \\    cue face_off once
        \\        | Not one step further.
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expect(try tries(story, "first_visit", &.{}));
    try testing.expect(try tries(story, "standoff", &.{}));
    _ = try kreate_testing.transcript(arena, story, "first_visit", &.{});
    _ = try kreate_testing.transcript(arena, story, "standoff", &.{});
    try testing.expect(!try tries(story, "first_visit", &.{}));
    try testing.expect(!try tries(story, "standoff", &.{}));
}

test "a trial run during a run sees a fresh visit, and the run goes on as before" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\area a
        \\    cue greet
        \\        | Hi.
        \\    end cue
        \\    cue stay again
        \\        do again ? Stay
        \\    end cue
        \\end area
        \\
    , .unbound);
    try story.start(story.find_area("a").?, &.{}, &no_heap);
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.write_steps(story, &text.writer, &.{});
    // `greet` played in this visit, but a new visit's rows would run again.
    try testing.expect(try tries(story, "a", &.{}));
    try story.pick(0);
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\Hi.
        \\= menu
        \\  1. Stay
        \\= menu
        \\  1. Stay
        \\
    , text.written());
}

test "§8.6.6: a trial run calls no extern routine, and never waits" {
    const Counter = struct {
        calls: u32 = 0,

        fn binds(context: ?*anyopaque, routine: u32) bool {
            _ = .{ context, routine };
            return true;
        }

        fn call(
            context: ?*anyopaque,
            story: *Story,
            routine: u32,
            arguments: []const runtime.values.Value,
            heap: *const Heap,
        ) void {
            _ = .{ story, routine, arguments, heap };
            const counter: *@This() = @ptrCast(@alignCast(context.?));
            counter.calls += 1;
        }
    };
    var counter: Counter = .{};
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\extern routine sound(name)
        \\extern routine fight(foe) @wait
        \\enum Moment: .knock
        \\on happen(.knock): a
        \\area a
        \\    cue c
        \\        sound("bell")
        \\        fight("wolf")
        \\    end cue
        \\end area
        \\
    , .{ .context = &counter, .binds_routine = Counter.binds, .call_routine = Counter.call });
    try testing.expect(try tries(story, "a", &.{}));
    try testing.expectEqual(0, counter.calls);
    try testing.expect(story.idle() and story.waiting_use() == null);
    // The event's own trial run calls none either: only the visit's rows do.
    try testing.expectEqual(.started, try story.happen("knock", .{}));
    try testing.expectEqual(0, counter.calls);
    try testing.expectEqual(.waiting, (try story.step()).end);
    try testing.expectEqual(2, counter.calls);
}
