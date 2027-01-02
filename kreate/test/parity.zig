//! The parity test (spec §11.4.2): each sample linked at run time with `kreate.link`, as a
//! dev build does, and the same sample as `kreate.addStory` embeds it are one image, and
//! play its scripted path alike, with equal state hashes after every action. build.zig
//! links the embedded ones, for `samples/story` without bindings (see bindings.zig).

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const sample_testing = kreate.sample_testing;

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

/// The bundle the build embeds of each sample, by the stem of its golden transcript.
const embedded_samples = [_]struct { stem: []const u8, bundle: []const u8 }{
    .{ .stem = "00_showcase", .bundle = @import("00_showcase").bundle() },
    .{ .stem = "01_last_ferry", .bundle = @import("01_last_ferry").bundle() },
    .{ .stem = "02_market_days", .bundle = @import("02_market_days").bundle() },
    .{ .stem = "03_lighthouse_night", .bundle = @import("03_lighthouse_night").bundle() },
    .{ .stem = "story", .bundle = @embedFile("story") },
    .{ .stem = "cabin", .bundle = @import("cabin").bundle() },
    .{ .stem = "stair", .bundle = @import("stair").bundle() },
    .{ .stem = "road", .bundle = @import("road").bundle() },
    .{ .stem = "cardgame-workflow", .bundle = @import("cardgame-workflow").bundle() },
};

/// One of the two stories a script is played on, and the transcript it writes.
const Player = struct {
    text: std.Io.Writer.Allocating,
    recorder: sample_testing.Recorder,
    story: *kreate.Story,

    /// `player` stays where it is: its story's host points to it.
    fn init(
        player: *Player,
        arena: std.mem.Allocator,
        linked: *const kreate.Linked,
        script: *const sample_testing.Script,
    ) !void {
        player.text = .init(arena);
        player.recorder = .init(&player.text.writer, linked, script.functions);
        player.story = try sample_testing.story_of(arena, linked, player.recorder.host());
        player.recorder.story = player.story;
        player.recorder.arena = arena;
    }
};

/// Plays `script` on the sample linked now and on the one in `bundle_bytes`, embedded.
fn expect_parity(
    arena: std.mem.Allocator,
    script: *const sample_testing.Script,
    bundle_bytes: []const u8,
) !void {
    assert(script.actions.len > 0);
    const linked = try sample_testing.link_sample(arena, script.path);
    const bytes = try arena.alloc(u8, @intCast(compiler.linked_image.image_bytes(linked)));
    var writer: std.Io.Writer = .fixed(bytes);
    try compiler.linked_image.write(linked, &writer);

    const memory_bytes: usize = @intCast(try kreate.Bundle.memory_bytes(bundle_bytes, null));
    const memory = try arena.alignedAlloc(u8, alignment, memory_bytes);
    const loaded = (try kreate.Bundle.load_trusted(bundle_bytes, memory)).linked;
    const embedded_bytes = try arena.alloc(u8, bytes.len);
    var embedded_writer: std.Io.Writer = .fixed(embedded_bytes);
    try compiler.linked_image.write(loaded, &embedded_writer);
    try testing.expectEqualSlices(u8, writer.buffered(), embedded_writer.buffered());
    var at_run_time: Player = undefined;
    try at_run_time.init(arena, linked, script);
    var embedded: Player = undefined;
    try embedded.init(arena, loaded, script);
    const hash_new = try at_run_time.story.state_hash();
    try testing.expectEqual(hash_new, try embedded.story.state_hash());

    for (script.actions, 1..) |action, number| {
        try sample_testing.act(at_run_time.story, &at_run_time.recorder, action);
        try sample_testing.act(embedded.story, &embedded.recorder, action);
        const hash = try at_run_time.story.state_hash();
        testing.expectEqual(hash, try embedded.story.state_hash()) catch |failure| {
            std.debug.print("{s}: the hashes differ after action {d}\n", .{ script.stem, number });
            return failure;
        };
    }
    try testing.expectEqualStrings(at_run_time.text.written(), embedded.text.written());
    try testing.expect(hash_new != try embedded.story.state_hash());
    try testing.expect(!at_run_time.recorder.failed and !embedded.recorder.failed);
}

/// The script of the sample whose golden transcript is `stem`.
fn script_of(stem: []const u8) ?*const sample_testing.Script {
    for (&sample_testing.scripts) |*script| {
        if (std.mem.eql(u8, script.stem, stem)) return script;
    }
    return null;
}

test "each sample plays the same linked at run time and embedded" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    // Every sample is here, so a new one can't be left out.
    const sample_stories = compiler.sample_testing.sample_stories;
    try testing.expectEqual(sample_stories.len, embedded_samples.len);
    for (sample_stories, embedded_samples) |sample, embedded| {
        errdefer std.debug.print("{s}: no parity\n", .{embedded.stem});
        try testing.expectEqualStrings(sample[1], embedded.stem);
        const script = script_of(embedded.stem) orelse return error.TestUnexpectedResult;
        try expect_parity(arena_state.allocator(), script, embedded.bundle);
        _ = arena_state.reset(.retain_capacity);
    }
}
