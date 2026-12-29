//! The samples played (M4.1): each sample plays its scripted path (sample_testing.zig) to
//! the golden transcript `test/transcripts/STEM.txt`. Between the actions the state saves,
//! loads into a new story and hashes the same. A fuzz target plays them with the host's
//! calls the fuzzer chooses.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const runtime = @import("runtime");
const events = @import("events.zig");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");
const sample_testing = @import("sample_testing.zig");
const state_module = @import("state.zig");

const Story = story_module.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Linked = @import("compiler").story_linked.Linked;
const Tree = @import("compiler").story_tree.Tree;
const Recorder = sample_testing.Recorder;
const Script = sample_testing.Script;
const act = sample_testing.act;
const scripts = sample_testing.scripts;
const steps_per_action_max = sample_testing.steps_per_action_max;

pub const golden_path = "test/transcripts";

/// The transcript of `script`: each action, `> pick 2`, then what it played.
pub fn play(arena: std.mem.Allocator, script: *const Script, writer: *std.Io.Writer) !void {
    assert(script.actions.len > 0);
    const linked = try kreate_testing.link_sample(arena, script.path);
    var recorder: Recorder = .init(writer, linked, script.functions);
    const story = try kreate_testing.story_of(arena, linked, recorder.host());
    recorder.story = story;
    recorder.arena = arena;
    // Linked again, as a dev build does on a save of a file.
    const linkeds = [2]*const Linked{ try kreate_testing.link_sample(arena, script.path), linked };
    // The story a save loads into: it binds the same, and never plays.
    const loaded = try kreate_testing.story_of(arena, linked, recorder.host());
    var level: ?[]const u8 = null;
    for (script.actions, 0..) |action, index| {
        if (action == .level) level = action.level;
        try act(story, &recorder, action);
        try expect_round_trip(arena, story, loaded, level);
        try expect_reload(arena, story, linkeds[index % 2]);
    }
    try testing.expect(!recorder.failed);
}

/// `story`'s state saves, loads into `loaded` and saves to the same bytes there.
fn expect_round_trip(
    arena: std.mem.Allocator,
    story: *const Story,
    loaded: *Story,
    level: ?[]const u8,
) !void {
    const bytes = try arena.alloc(u8, @intCast(try story.save_bytes()));
    var writer: std.Io.Writer = .fixed(bytes);
    try story.save_state(&writer);
    var dropped: [4]Story.Dropped = undefined;
    const result = try loaded.load_state(bytes, &dropped);
    try testing.expectEqual(0, result.dropped_count);
    try loaded.set_level(level);
    try testing.expectEqual(try story.state_hash(), try loaded.state_hash());
}

/// `story` reloads onto `linked`, the same story linked apart: nothing changes or drops, and
/// it plays on from there. A waiting use puts it off.
fn expect_reload(arena: std.mem.Allocator, story: *Story, linked: *const Linked) !void {
    const hash = try story.state_hash();
    const bytes: usize = @intCast(try story.reload_memory_bytes(linked));
    const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    var dropped: [4]Story.Dropped = undefined;
    if (story.waiting_use() != null) {
        return testing.expectError(error.UseWaiting, story.reload(linked, memory, &dropped));
    }
    const reloaded = try story.reload(linked, memory, &dropped);
    try testing.expectEqual(0, reloaded.dropped_count);
    try testing.expectEqual(0, reloaded.changed_data.len);
    try testing.expectEqual(hash, try story.state_hash());
}

/// Checks `script`'s transcript against its golden.
fn expect_golden(script: *const Script) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var text: std.Io.Writer.Allocating = .init(arena);
    play(arena, script, &text.writer) catch |failure| {
        std.debug.print("{s} failed after:\n{s}", .{ script.stem, text.written() });
        return failure;
    };
    const actual = text.written();
    const io = testing.io;
    var goldens = try std.Io.Dir.cwd().openDir(io, golden_path, .{});
    defer goldens.close(io);
    const name = try std.fmt.allocPrint(arena, "{s}.txt", .{script.stem});
    const read = goldens.readFileAlloc(io, name, arena, .limited(1024 * 1024));
    const expected = read catch |failure| {
        std.debug.print("no golden {s}: {t}; the transcript:\n{s}", .{ name, failure, actual });
        return failure;
    };
    try testing.expectEqualStrings(expected, actual);
}

test "the samples play their scripted paths to their golden transcripts" {
    var failures: u32 = 0;
    for (&scripts) |*script| expect_golden(script) catch |failure| {
        std.debug.print("{s}: {t}\n", .{ script.stem, failure });
        failures += 1;
    };
    try testing.expectEqual(0, failures);
}

/// A sample ready to fuzz: its link, and the memory of a story and of its twin.
const Fuzzed = struct {
    linked: *const Linked,
    memory: []align(story_module.alignment_max) u8,
    twin_memory: []align(story_module.alignment_max) u8,
};

const Fuzzing = struct {
    samples: []const Fuzzed,
    recorder: *Recorder,
    save_buffer: []u8,
};

/// The most host calls one fuzz input makes.
const fuzz_actions_max = 32;

/// One of the samples, played with up to `fuzz_actions_max` host calls the fuzzer chooses.
/// Each call may fail, as a host's may, but after each the state saves, loads into a twin
/// story to the same hash, and the twin, given the same next call, plays to the same state.
fn play_any(fuzzing: *const Fuzzing, smith: *testing.Smith) anyerror!void {
    const sample = &fuzzing.samples[smith.index(fuzzing.samples.len)];
    const recorder = fuzzing.recorder;
    recorder.linked = sample.linked;
    recorder.functions = &.{};
    var story: Story = try .init(sample.linked, sample.memory, recorder.host());
    var twin: Story = try .init(sample.linked, sample.twin_memory, recorder.host());
    recorder.story = &story;
    for (0..fuzz_actions_max) |_| {
        // About 16 calls an input, on average.
        if (smith.eosWeightedSimple(15, 1)) break;
        const choice = smith.value(u64);
        const story_error = act_any(&story, choice);
        const twin_error = act_any(&twin, choice);
        try testing.expectEqual(story_error, twin_error);
        try expect_twin(fuzzing, &story, &twin);
    }
    try testing.expect(!recorder.failed);
}

/// Plays the host call `choice` names on `story`, and the steps it starts: the error it
/// met, if one.
fn act_any(story: *Story, choice: u64) ?anyerror {
    const tables = &story.linked.tables;
    const tree = &story.linked.tree;
    const no_heap: Heap = .{ .words = &.{} };
    const what: u8 = @truncate(choice);
    const which: u32 = @truncate(choice >> 32);
    // Picks and starts come most, as a host's do.
    const result = switch (what % 12) {
        0, 1 => story.start(which % @as(u32, @intCast(tables.areas.len)), &.{}, &no_heap),
        2, 3, 4, 5 => story.pick(which % 4),
        6 => story.@"resume"(),
        7, 8 => send_any(story, which),
        9 => story.set_level(folder_name(tree, which)),
        10 => switch (which % 3) {
            0 => story.seed(@bitCast(which)),
            1 => story.stop(),
            else => set_any(story, which),
        },
        else => if (folder_name(tree, which)) |name| story.reset(&.{name}) else {},
    };
    result catch |failure| return failure;
    return advance_any(story);
}

/// Sends an event about the actor and the item `which` names, without settings. One in two
/// is `happen`.
fn send_any(story: *Story, which: u32) story_module.Error!void {
    const tree = &story.linked.tree;
    const actors = story.linked.tables.actors;
    const kinds = [_]events.Kind{ .talk, .near, .enter, .use };
    const drawn = kinds[which / 4 % kinds.len];
    const kind: events.Kind = if (which & 2 == 0 or actors.len == 0) .happen else drawn;
    const takes_actor = events.Event.takes_actor(kind);
    const actor = if (takes_actor) actors[which / 16 % actors.len].handle else null;
    var item: ?[]const u8 = null;
    if (events.Event.takes_item(kind)) item = item_name(tree, which / 32) orelse return;
    _ = try story.send(kind, if (actor) |handle| tree.strings.get(handle) else null, item, .{
        .drop_if_busy = which & 1 == 1,
    });
}

/// The name of an item `which` names, or null in a story without items.
fn item_name(tree: *const Tree, which: u32) ?[]const u8 {
    var items: u32 = 0;
    for (tree.declarations) |declaration| items += @intFromBool(declaration.kind == .item);
    if (items == 0) return null;
    var place = which % items;
    for (tree.declarations) |declaration| {
        if (declaration.kind != .item) continue;
        if (place == 0) return tree.strings.get(declaration.name);
        place -= 1;
    }
    unreachable;
}

/// Sets the variable `which` names, if it holds a whole number, as a host's `set_value`
/// would: to another whole number.
fn set_any(story: *Story, which: u32) story_module.Error!void {
    const variables = story.linked.tables.variables.len;
    if (variables == 0) return;
    const record: u32 = which % @as(u32, @intCast(variables));
    if (!story.state.held[record] or story.state.values[record] != .whole) return;
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    story.write_state_key(.of(.variable, record), &writer) catch return;
    const heap: Heap = .{ .words = &.{} };
    const value: Value = .{ .whole = @intCast(which / 3 % 8) };
    return story.set_value(writer.buffered(), value, &heap);
}

/// The name of a folder `which` names, or null for one in eight.
fn folder_name(tree: *const Tree, which: u32) ?[]const u8 {
    if (which % 8 == 0 or tree.folders.len < 2) return null;
    const folder = tree.folders[1 + which / 8 % (tree.folders.len - 1)];
    return tree.strings.get(folder.name);
}

/// Plays steps while the run neither idles nor waits for the host: the error a step met.
fn advance_any(story: *Story) ?anyerror {
    for (0..steps_per_action_max) |_| {
        const run = &story.run;
        const pending = run.picked != state_module.none or run.resumed;
        if (story.idle() or (run.waiting or run.use_waiting) and !pending) return null;
        _ = story.step() catch |failure| return failure;
    }
    return null;
}

/// `story` and `twin` are in the same state, and `story`'s save loads into `twin` to the
/// same state again.
fn expect_twin(fuzzing: *const Fuzzing, story: *const Story, twin: *Story) !void {
    const story_hash = story.state_hash() catch |failure| {
        try testing.expectEqual(error.StepPending, failure);
        try testing.expectError(error.StepPending, twin.state_hash());
        return;
    };
    try testing.expectEqual(story_hash, try twin.state_hash());
    var writer: std.Io.Writer = .fixed(fuzzing.save_buffer);
    try story.save_state(&writer);
    var dropped: [4]Story.Dropped = undefined;
    const loaded = try twin.load_state(writer.buffered(), &dropped);
    try testing.expectEqual(0, loaded.dropped_count);
    try twin.set_level(level_path(story));
    try testing.expectEqual(story_hash, try twin.state_hash());
}

/// The name of `story`'s level, or null.
fn level_path(story: *const Story) ?[]const u8 {
    if (story.level == state_module.none) return null;
    const tree = &story.linked.tree;
    return tree.strings.get(tree.folders[story.level].name);
}

test "fuzz: the samples play any host calls, and each state saves and loads the same" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sample_stories = @import("compiler").sample_testing.sample_stories;
    // The samples, and a story whose side cue asks and waits, which none of them has.
    var samples: [sample_stories.len + 1]Fuzzed = undefined;
    for (&samples, 0..) |*sample, index| {
        const linked = if (index < sample_stories.len)
            try kreate_testing.link_sample(arena, sample_stories[index][0])
        else
            try kreate_testing.link(arena, &.{
                .{ .path = "story.krt", .bytes = @import("side_cues_test.zig").stops },
            });
        const bytes: usize = @intCast(Story.memory_bytes(linked));
        const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
        sample.* = .{
            .linked = linked,
            .memory = try arena.alignedAlloc(u8, alignment, bytes),
            .twin_memory = try arena.alignedAlloc(u8, alignment, bytes),
        };
    }
    var discarding: std.Io.Writer.Discarding = .init(&.{});
    var recorder: Recorder = .init(&discarding.writer, samples[0].linked, &.{});
    const fuzzing: Fuzzing = .{
        .samples = &samples,
        .recorder = &recorder,
        .save_buffer = try arena.alloc(u8, 256 * 1024),
    };
    // An input of the shape the Smith reads: a sample, then each call a zero byte and its
    // choice. The first starts each sample's first area and picks on.
    var corpus: [samples.len][]const u8 = undefined;
    for (&corpus, 0..) |*input, sample| {
        const choices = [_]u64{ 0, 2, 2, 7, 6, 3, 2 };
        const bytes = try arena.alloc(u8, 8 + 9 * choices.len);
        std.mem.writeInt(u64, bytes[0..8], sample, .little);
        for (choices, 0..) |choice, place| {
            bytes[8 + 9 * place] = 0;
            std.mem.writeInt(u64, bytes[9 + 9 * place ..][0..8], choice, .little);
        }
        input.* = bytes;
    }
    try testing.fuzz(&fuzzing, play_any, .{ .corpus = &corpus });
}
