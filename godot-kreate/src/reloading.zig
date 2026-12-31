//! Hot reload (spec §12.5.5): a game that runs from the editor swaps to the story as it was
//! saved, between two steps, with its state (§8.11). A story with errors is reported and not
//! taken up. An exported game has no such files, and none of this happens there.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const bindings_module = @import("bindings.zig");
const reports = @import("reports.zig");
const saving = @import("saving.zig");
const variants = @import("variants.zig");
const Actors = @import("actors.zig").Actors;
const KreateDirector = @import("director.zig").KreateDirector;
const PlayingStory = @import("playing_story.zig").PlayingStory;
const StoryWatch = @import("story_watch.zig").StoryWatch;

const Os = godot.class.Os;
const String = godot.builtin.String;

pub const Reloading = struct {
    watch: StoryWatch,
    /// The story that was saved, linked, while it waits for the right moment.
    next: ?*PlayingStory = null,

    /// None for a game that was exported.
    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: Allocator) ?*Reloading {
        var feature: String = .fromLatin1("editor");
        defer feature.deinit();
        if (!Os.hasFeature(feature)) return null;
        const reloading = allocator.create(Reloading) catch @panic("out of memory");
        reloading.* = .{ .watch = undefined };
        reloading.watch.init(allocator);
        return reloading;
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn destroy(reloading: *Reloading, allocator: Allocator) void {
        reloading.forget_next(allocator);
        reloading.watch.deinit();
        allocator.destroy(reloading);
    }

    fn forget_next(reloading: *Reloading, allocator: Allocator) void {
        const next = reloading.next orelse return;
        next.deinit();
        allocator.destroy(next);
        reloading.next = null;
    }
};

/// Each frame: looks for a save, and takes the story up once it may.
pub fn process(director: *KreateDirector, seconds: f64) void {
    const reloading = director.reloading orelse return;
    // No handler of a signal is on the way: Godot calls this between them.
    assert(!director.sending and !director.asking);
    switch (reloading.watch.poll(seconds)) {
        .nothing => {},
        .first, .changed => |files| {
            if (director.playing) |playing| {
                // Saved and changed back, or the story that the game began with.
                reloading.forget_next(director.allocator);
                if (!playing.is_of(files)) prepare(director, reloading, files);
            } else director.load_story();
        },
    }
    if (reloading.next != null) take_up(director, reloading);
}

// lint: allow recursion: it calls the story's.
fn prepare(
    director: *KreateDirector,
    reloading: *Reloading,
    files: []const kreate.File,
) void {
    assert(reloading.next == null);
    const allocator = director.allocator;
    var buffer: [reports.text_bytes_max]u8 = undefined;
    var errors: std.Io.Writer = .fixed(&buffer);
    const next = allocator.create(PlayingStory) catch @panic("out of memory");
    next.prepare(allocator, .{ .files = files }, &errors) catch |failure| {
        allocator.destroy(next);
        const folder = reloading.watch.folder;
        if (failure == error.NotLinked) return reports.story_errors(folder, errors.buffered());
        return reports.failed("the story in {s} can't be loaded: {t}", .{ folder, failure });
    };
    reloading.next = next;
}

/// Puts the story that waits in the place of the one that plays, unless that is in the middle of
/// something: then the next frame tries again.
fn take_up(director: *KreateDirector, reloading: *Reloading) void {
    const allocator = director.allocator;
    const next = reloading.next.?;
    const before = director.playing.?;
    const linked = next.linking.linked.?;
    const old = before.linking.linked.?;
    const was_running = !before.story.idle();
    var area = director.path_of(.{ .area = director.current_area() });
    defer area.deinit();

    // The new story asks at once which externs are bound, by its own records.
    var bindings = director.bindings;
    director.bindings = bindings.carried(allocator, old, linked) catch @panic("out of memory");
    var lost: [saving.dropped_max]kreate.Story.Dropped = undefined;
    const reloaded = next.take_over(before, &lost) catch |failure| {
        director.bindings.deinit(allocator);
        director.bindings = bindings;
        switch (failure) {
            error.UseWaiting, error.StepPending, error.EventInStep => return,
            else => reports.failed("the saved story can't take over: {t}", .{failure}),
        }
        return reloading.forget_next(allocator);
    };
    bindings.deinit(allocator);
    director.data_files.hand_over(allocator, old, linked, reloaded.dropped_data) catch
        @panic("out of memory");
    director.actors.deinit(allocator);
    director.actors = Actors.init(allocator, linked) catch @panic("out of memory");
    director.playing = next;
    reloading.next = null;
    director.forget_dropped();
    saving.note_lost(director, reloaded.dropped);
    for (reloaded.dropped_data) |path| director.note_dropped("data {s}", .{path});
    const dropped_count = reloaded.dropped_count + reloaded.dropped_data.len;
    // What was dropped has its names in the old story and the new one's memory.
    before.deinit();
    allocator.destroy(before);
    reports.told("the story was reloaded", .{});
    director.report_dropped("the reload", @intCast(dropped_count));
    go_on(director, if (was_running) area else null);
}

/// The new story is told of its scene and its language, and the game of what waits.
// lint: allow recursion: it calls the director's.
fn go_on(director: *KreateDirector, area: ?String) void {
    director.language_due = true;
    director.forget_menu();
    director.look_at_scene_again();
    if (area) |ended| {
        // The area that ran is gone from the story, and its run with it.
        if (director.playing.?.story.idle()) director.announce(.{ .run_finished = .copy(ended) });
    }
    director.announce_what_waits();
    director.go_on();
}
