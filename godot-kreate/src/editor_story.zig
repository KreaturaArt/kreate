//! The story as the editor has it (spec §12.5.1): linked again after each save, with what is wrong
//! with it in Godot's output. The last story without an error stays in use.

const std = @import("std");
const Allocator = std.mem.Allocator;
const kreate = @import("kreate");
const reports = @import("reports.zig");
const PlayingStory = @import("playing_story.zig").PlayingStory;
const StoryWatch = @import("story_watch.zig").StoryWatch;

pub const EditorStory = struct {
    allocator: Allocator,
    watch: StoryWatch,
    /// The last that linked.
    good: ?*PlayingStory = null,
    /// Whether the files as they are now don't link.
    failing: bool = false,

    /// At its place for good, as the watch is.
    // lint: allow recursion: it calls the watch's.
    pub fn init(editor: *EditorStory, allocator: Allocator) void {
        editor.* = .{ .allocator = allocator, .watch = undefined };
        editor.watch.init(allocator);
    }

    // lint: allow recursion: it calls its parts'.
    pub fn deinit(editor: *EditorStory) void {
        editor.forget_good();
        editor.watch.deinit();
        editor.* = undefined;
    }

    fn forget_good(editor: *EditorStory) void {
        const good = editor.good orelse return;
        good.deinit();
        editor.allocator.destroy(good);
        editor.good = null;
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
        var buffer: [reports.text_bytes_max]u8 = undefined;
        var errors: std.Io.Writer = .fixed(&buffer);
        const folder = editor.watch.folder;
        const next = editor.allocator.create(PlayingStory) catch @panic("out of memory");
        next.init(editor.allocator, .{ .files = files }, .unbound, &errors) catch |failure| {
            editor.allocator.destroy(next);
            editor.failing = true;
            if (failure == error.NotLinked) return reports.story_errors(folder, errors.buffered());
            return reports.failed("the story in {s} can't be loaded: {t}", .{ folder, failure });
        };
        if (editor.failing) reports.told("the story in {s} has no errors now", .{folder});
        editor.failing = false;
        editor.forget_good();
        editor.good = next;
    }
};
