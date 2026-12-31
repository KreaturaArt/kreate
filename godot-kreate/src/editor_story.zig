//! The story as the editor has it (spec §12.5.1): linked again after each save, from whatever
//! program, with what is wrong with it in Godot's output. The last story without an error stays
//! in use.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const settings = @import("settings.zig");
const variants = @import("variants.zig");
const PlayingStory = @import("playing_story.zig").PlayingStory;

const ProjectSettings = godot.class.ProjectSettings;

/// How often the editor looks for a story where there was none.
const look_seconds = 1.0;

pub const EditorStory = struct {
    allocator: Allocator,
    threaded: std.Io.Threaded,
    watcher: ?kreate.Watcher = null,
    /// The setting `kreate/story` that the watcher watches.
    folder_buffer: [variants.text_bytes_max]u8 = undefined,
    folder: []const u8 = "",
    until_look_seconds: f64 = 0,
    /// The last that linked.
    good: ?*PlayingStory = null,
    /// Whether the files as they are now don't link.
    failing: bool = false,

    /// At its place for good: the watcher keeps a pointer to it.
    pub fn init(editor: *EditorStory, allocator: Allocator) void {
        editor.* = .{ .allocator = allocator, .threaded = .init(allocator, .{}) };
    }

    // lint: allow recursion: it calls its parts'.
    pub fn deinit(editor: *EditorStory) void {
        editor.forget();
        editor.forget_good();
        editor.threaded.deinit();
        editor.* = undefined;
    }

    fn forget(editor: *EditorStory) void {
        if (editor.watcher) |*watcher| watcher.deinit();
        editor.watcher = null;
    }

    fn forget_good(editor: *EditorStory) void {
        const good = editor.good orelse return;
        good.deinit();
        editor.allocator.destroy(good);
        editor.good = null;
    }

    /// Called each frame: whether the story was linked again.
    // lint: allow recursion: it calls the watcher's.
    pub fn poll(editor: *EditorStory, seconds: f64) bool {
        assert(seconds >= 0);
        editor.until_look_seconds -= seconds;
        if (editor.until_look_seconds <= 0) {
            editor.until_look_seconds = look_seconds;
            if (editor.look()) return true;
        }
        const watcher = if (editor.watcher) |*watcher| watcher else return false;
        const change = watcher.poll() catch |failure| {
            reports.failed("the story in {s} can't be read: {t}", .{ editor.folder, failure });
            return false;
        };
        if (change == null) return false;
        editor.link(change.?.files);
        return true;
    }

    /// Watches the folder of the project's setting, if it doesn't yet and a story is there.
    fn look(editor: *EditorStory) bool {
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const folder = settings.story_folder(&buffer);
        if (editor.watcher != null and std.mem.eql(u8, folder, editor.folder)) return false;
        editor.forget();
        @memcpy(editor.folder_buffer[0..folder.len], folder);
        editor.folder = editor.folder_buffer[0..folder.len];
        var path = variants.string_of(folder);
        defer path.deinit();
        var whole = ProjectSettings.globalizePath(path);
        defer whole.deinit();
        const place = variants.bytes_of(whole, &buffer) orelse return false;
        editor.watcher = kreate.Watcher.init(
            editor.allocator,
            editor.threaded.io(),
            .cwd(),
            place,
            .{ .catalogs = true },
        ) catch |failure| switch (failure) {
            // A project may have no story yet.
            error.NotAStory, error.FileNotFound => return false,
            else => {
                reports.failed("the story in {s} can't be read: {t}", .{ folder, failure });
                return false;
            },
        };
        editor.link(editor.watcher.?.files());
        return true;
    }

    /// Links the story from `files`. Where it has errors, the last good one stays.
    // lint: allow recursion: it calls its parts'.
    fn link(editor: *EditorStory, files: []const kreate.File) void {
        var buffer: [reports.text_bytes_max]u8 = undefined;
        var errors: std.Io.Writer = .fixed(&buffer);
        const next = editor.allocator.create(PlayingStory) catch @panic("out of memory");
        next.init(editor.allocator, .{ .files = files }, .unbound, &errors) catch |failure| {
            editor.allocator.destroy(next);
            editor.failing = true;
            if (failure == error.NotLinked) {
                return reports.story_errors(editor.folder, errors.buffered());
            }
            return reports.failed("the story in {s} can't be loaded: {t}", .{
                editor.folder, failure,
            });
        };
        if (editor.failing) reports.told("the story in {s} has no errors now", .{editor.folder});
        editor.failing = false;
        editor.forget_good();
        editor.good = next;
    }
};
