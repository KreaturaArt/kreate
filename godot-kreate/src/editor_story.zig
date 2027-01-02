//! The story as the editor has it (spec §12.5.1): linked again after each save, with what is wrong
//! with it in Godot's output. The last story without an error stays in use.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate = @import("kreate");
const reports = @import("reports.zig");
const PlayingStory = @import("playing_story.zig").PlayingStory;
const StoryWatch = @import("story_watch.zig").StoryWatch;
const Trial = @import("trial.zig").Trial;

pub const EditorStory = struct {
    allocator: Allocator,
    watch: StoryWatch,
    /// The last that linked.
    good: ?*PlayingStory = null,
    /// Whether the files as they are now don't link.
    failing: bool = false,
    /// What is wrong with them then, a line each.
    errors_buffer: [reports.text_bytes_max]u8 = undefined,
    errors: []const u8 = "",
    /// The story that someone tries an event on, the good one's: it goes with it.
    trial: ?*Trial = null,

    /// At its place for good, as the watch is.
    // lint: allow recursion: it calls the watch's.
    pub fn init(editor: *EditorStory, allocator: Allocator) void {
        editor.* = .{ .allocator = allocator, .watch = undefined };
        editor.watch.init(allocator);
    }

    // lint: allow recursion: it calls its parts'.
    pub fn deinit(editor: *EditorStory) void {
        editor.forget_good();
        assert(editor.trial == null);
        editor.watch.deinit();
        editor.* = undefined;
    }

    fn forget_good(editor: *EditorStory) void {
        editor.end_trial();
        const good = editor.good orelse return;
        good.deinit();
        editor.allocator.destroy(good);
        editor.good = null;
    }

    /// A new trial of the good story, in place of the one before; null without a story.
    // lint: allow recursion: it calls the trial's.
    pub fn begin_trial(editor: *EditorStory, place: []const u8) ?*Trial {
        const good = editor.good orelse return null;
        editor.end_trial();
        const trial = editor.allocator.create(Trial) catch @panic("out of memory");
        const io = editor.watch.threaded.io();
        trial.init(editor.allocator, io, place, &good.linking.?) catch |failure| {
            editor.allocator.destroy(trial);
            reports.failed("the story can't be tried: {t}", .{failure});
            return null;
        };
        editor.trial = trial;
        return trial;
    }

    pub fn end_trial(editor: *EditorStory) void {
        const trial = editor.trial orelse return;
        trial.deinit();
        editor.allocator.destroy(trial);
        editor.trial = null;
    }

    /// Called each frame, `seconds` after the last: whether the story was linked again.
    // lint: allow recursion: it calls the watch's.
    pub fn poll(editor: *EditorStory, seconds: f64) bool {
        switch (editor.watch.poll(seconds)) {
            .nothing => return false,
            .first, .changed => |files| editor.link(files),
        }
        return true;
    }

    /// Links the story from `files`. Where it has errors, the last good one stays.
    // lint: allow recursion: it calls its parts'.
    fn link(editor: *EditorStory, files: []const kreate.File) void {
        var errors: std.Io.Writer = .fixed(&editor.errors_buffer);
        const folder = editor.watch.folder;
        const next = editor.allocator.create(PlayingStory) catch @panic("out of memory");
        next.init(editor.allocator, .{ .files = files }, .unbound, &errors) catch |failure| {
            editor.allocator.destroy(next);
            editor.failing = true;
            editor.errors = errors.buffered();
            if (failure == error.NotLinked) return reports.story_errors(folder, errors.buffered());
            return reports.failed("the story in {s} can't be loaded: {t}", .{ folder, failure });
        };
        if (editor.failing) reports.told("the story in {s} has no errors now", .{folder});
        editor.failing = false;
        editor.errors = "";
        editor.forget_good();
        editor.good = next;
    }
};
