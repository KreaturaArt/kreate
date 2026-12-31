//! The story's folder in the project, as whatever program saves its files: for the editor and for
//! a game that runs from it.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const settings = @import("settings.zig");
const variants = @import("variants.zig");

const ProjectSettings = godot.class.ProjectSettings;

/// How often it looks for a story where there was none, or at another setting `kreate/story`.
const look_seconds = 1.0;

/// The story's files, its translations among them, until the next call.
pub const Seen = union(enum) {
    nothing,
    /// The files as they are found first.
    first: []const kreate.File,
    changed: []const kreate.File,
};

pub const StoryWatch = struct {
    allocator: Allocator,
    threaded: std.Io.Threaded,
    watcher: ?kreate.Watcher = null,
    folder_buffer: [variants.text_bytes_max]u8 = undefined,
    /// The folder in the project that it watches: `res://story`.
    folder: []const u8 = "",
    until_look_seconds: f64 = 0,

    /// At its place for good: the watcher keeps a pointer to it.
    pub fn init(watch: *StoryWatch, allocator: Allocator) void {
        watch.* = .{ .allocator = allocator, .threaded = .init(allocator, .{}) };
    }

    // lint: allow recursion: it calls its parts'.
    pub fn deinit(watch: *StoryWatch) void {
        watch.forget();
        watch.threaded.deinit();
        watch.* = undefined;
    }

    fn forget(watch: *StoryWatch) void {
        if (watch.watcher) |*watcher| watcher.deinit();
        watch.watcher = null;
    }

    /// Called each frame, `seconds` after the last.
    // lint: allow recursion: it calls the watcher's.
    pub fn poll(watch: *StoryWatch, seconds: f64) Seen {
        assert(seconds >= 0);
        watch.until_look_seconds -= seconds;
        if (watch.until_look_seconds <= 0) {
            watch.until_look_seconds = look_seconds;
            if (watch.look()) return .{ .first = watch.watcher.?.files() };
        }
        const watcher = if (watch.watcher) |*watcher| watcher else return .nothing;
        const change = watcher.poll() catch |failure| {
            reports.failed("the story in {s} can't be read: {t}", .{ watch.folder, failure });
            return .nothing;
        };
        return .{ .changed = (change orelse return .nothing).files };
    }

    /// Watches the folder of the project's setting, if it doesn't yet and a story is there.
    fn look(watch: *StoryWatch) bool {
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const folder = settings.story_folder(&buffer);
        if (watch.watcher != null and std.mem.eql(u8, folder, watch.folder)) return false;
        watch.forget();
        @memcpy(watch.folder_buffer[0..folder.len], folder);
        watch.folder = watch.folder_buffer[0..folder.len];
        var path = variants.string_of(folder);
        defer path.deinit();
        var whole = ProjectSettings.globalizePath(path);
        defer whole.deinit();
        const place = variants.bytes_of(whole, &buffer) orelse return false;
        const io = watch.threaded.io();
        const options: kreate.WatcherOptions = .{ .catalogs = true };
        const made = kreate.Watcher.init(watch.allocator, io, .cwd(), place, options);
        watch.watcher = made catch |failure| switch (failure) {
            // A project may have no story yet.
            error.NotAStory, error.FileNotFound => return false,
            else => {
                reports.failed("the story in {s} can't be read: {t}", .{ watch.folder, failure });
                return false;
            },
        };
        return true;
    }
};
