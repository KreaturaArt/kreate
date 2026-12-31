//! The story's state as a whole (spec §12.4, §8.11, §8.12): saved, loaded, set back and seeded.
//! None of it happens in the middle of a step, so never from a handler of `host_call`.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Array = godot.builtin.Array;
const PackedByteArray = godot.builtin.PackedByteArray;
const PackedStringArray = godot.builtin.PackedStringArray;

/// What was dropped is named so far; of the rest only the count is reported.
pub const dropped_max = 64;

/// The state as the bytes of a save, for the game's own file. Empty when it can't be saved now.
// lint: allow recursion: it calls the story's.
pub fn save_state(director: *KreateDirector) PackedByteArray {
    const story = director.story_between_steps("save_state") orelse return .init();
    const size = story.save_bytes() catch |failure| {
        director.report("save_state", failure);
        return .init();
    };
    const bytes = director.allocator.alloc(u8, @intCast(size)) catch @panic("out of memory");
    defer director.allocator.free(bytes);
    var writer: std.Io.Writer = .fixed(bytes);
    // The state is the one whose bytes were counted.
    story.save_state(&writer) catch unreachable;
    assert(writer.end == bytes.len);
    return variants.bytes_from(bytes);
}

/// Loads the save `bytes`. The game hears the end of a run that was active, then the start of the
/// save's, if it has one, with the menu or the use that waits. What the story no longer has is
/// dropped (spec §8.11.5): `get_dropped` names it. False for bytes that are no save: the story
/// stays as it was.
// lint: allow recursion: it calls the story's.
pub fn load_state(director: *KreateDirector, bytes: PackedByteArray) bool {
    const story = director.story_between_steps("load_state") orelse return false;
    const area = director.current_area();
    const was_running = !story.idle();
    var dropped: [dropped_max]kreate.Story.Dropped = undefined;
    const save = variants.slice_of(&bytes);
    const loaded = story.load_state(save, &dropped) catch |failure| {
        director.report("load_state", failure);
        return false;
    };
    director.forget_dropped();
    note_lost(director, loaded.dropped);
    director.report_dropped("load_state", loaded.dropped_count);

    // What waited to be sent was the other state's.
    director.announcements.clear();
    director.forget_menu();
    if (was_running) director.announce(.{ .run_finished = director.path_of(.{ .area = area }) });
    director.look_at_scene_again();
    if (!story.idle()) {
        director.announce_start();
        director.announce_what_waits();
    }
    director.go_on();
    return true;
}

/// Names what the story has no place for.
pub fn note_lost(director: *KreateDirector, dropped: []const kreate.Story.Dropped) void {
    for (dropped) |lost| {
        const between = if (lost.name.len > 0) " " else "";
        director.note_dropped("{t} {s}{s}{s}", .{ lost.what, lost.path, between, lost.name });
    }
}

/// Sets back everything under the folders at `paths`, `["map", "fair.stalls"]` (spec §8.12), or
/// says false while a run is active.
// lint: allow recursion: it calls the story's.
pub fn reset(director: *KreateDirector, paths: Array) bool {
    const story = director.story_between_steps("reset") orelse return false;
    var arena_state: std.heap.ArenaAllocator = .init(director.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const count: usize = @intCast(paths.size());
    const names = arena.alloc([]const u8, count) catch @panic("out of memory");
    for (names, 0..) |*name, index| {
        const path = paths.get(@intCast(index));
        defer path.deinit();
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const text = variants.text_of(path, &buffer) orelse "";
        name.* = arena.dupe(u8, text) catch @panic("out of memory");
    }
    story.reset(names) catch |failure| {
        director.report("reset", failure);
        return false;
    };
    return true;
}

/// Seeds the story's random streams (spec §8.13): the same seed and the same picks play the same.
/// The director seeds them at random when the game starts.
// lint: allow recursion: it calls the story's.
pub fn seed(director: *KreateDirector, value: i64) void {
    const story = director.story_for("seed") orelse return;
    story.seed(@truncate(value));
}

/// What the last `load_state`, `set_data`, `clear_data` or reload dropped, for the game's log.
pub fn get_dropped(director: *KreateDirector) PackedStringArray {
    return .copy(director.dropped);
}
