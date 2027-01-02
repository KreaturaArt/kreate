//! The file events of a story's folder, for watcher.zig: nightwatch says that a story file or
//! folder may have changed, and the watcher lists the files then, instead of every few
//! milliseconds. An event says only that something may have changed: the listing and the
//! bytes still decide, so a missed event costs a delay (the watcher's safety rescan), never a
//! wrong story.
//!
//! What wakes it is what `story_walk` lists: a story file, a folder that may hold one, and the
//! lock file `l10n/lines.ziggy`, which the link reads although `l10n/` is skipped; and the
//! catalogs and the languages' data files there, and the tests of `tests/`, for a watcher that
//! gives them. A swap file, the rest of `tests/` and of `l10n/` wake nothing, and folders that
//! hold no story file aren't watched. For a script on its own, only the files beside it and
//! those of `l10n/` and `tests/` count.
//!
//! nightwatch calls the handler on a thread of its own, which touches only an atomic flag and
//! the folder's path, both fixed until `destroy`. The state is allocated once, so its address
//! holds however the `Watcher` that owns it moves.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const nightwatch = @import("nightwatch");
const compiler = @import("compiler");
const limits = @import("core").limits;

const story_files = compiler.story_files;
const Allocator = std.mem.Allocator;
const ObjectType = nightwatch.ObjectType;
const Extras = @import("watcher.zig").Extras;

/// inotify on Linux, `ReadDirectoryChangesW` on Windows, and kqueue with a watch per file
/// elsewhere: the directory-only variant misses a save that writes in place.
const Backend = nightwatch.Create(switch (builtin.os.tag) {
    .linux => .threaded,
    .windows => .windows,
    else => .kqueue,
});

/// The folder of the story's lock file (spec §10.2), whose one file is the story's.
const lock_folder = std.fs.path.dirnamePosix(story_files.lock_path).?;

comptime {
    assert(std.mem.eql(u8, lock_folder, "l10n"));
}

/// The folder of a story's tests (spec §11.2.1).
const tests_folder = std.fs.path.dirnamePosix("tests/x" ++ story_files.test_extension).?;

pub const Events = struct {
    allocator: Allocator,
    handler: Backend.Handler,
    backend: Backend,
    /// The watched folder, absolute, as nightwatch reports paths under it.
    folder: [:0]const u8,
    /// Whether the story is a script on its own, which takes only the files beside it.
    script: bool,
    /// Whether a catalog of `l10n/` counts.
    catalogs: bool,
    /// Whether a test of `tests/` counts.
    tests: bool,
    /// Set by an event that may change the story, taken by the watcher's next poll.
    pending: std.atomic.Value(bool) = .init(false),

    const vtable: Backend.Handler.VTable = .{
        .change = on_change,
        .rename = on_rename,
        .should_watch = should_watch,
    };

    /// Watches the story at `path` under `directory`, a folder or a script. Null when the
    /// system can't watch it, for any reason but memory: then the watcher scans by time.
    // lint: allow recursion: `allocator.create` is the allocator's, not this `create`.
    pub fn create(
        allocator: Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        path: []const u8,
        extras: Extras,
    ) Allocator.Error!?*Events {
        assert(path.len > 0);
        const stat = directory.statFile(io, path, .{}) catch return null;
        const script = stat.kind != .directory;
        const folder_path = if (script) std.fs.path.dirname(path) orelse "." else path;
        const folder = directory.realPathFileAlloc(io, folder_path, allocator) catch |failure|
            switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return null,
            };
        errdefer allocator.free(folder);
        const events = try allocator.create(Events);
        errdefer allocator.destroy(events);
        // A real path ends in a separator only at the file system's root, which no story is.
        if (folder.len < 2 or std.fs.path.isSep(folder[folder.len - 1])) {
            allocator.free(folder);
            allocator.destroy(events);
            return null;
        }
        events.* = .{
            .allocator = allocator,
            .handler = .{ .vtable = &vtable },
            .backend = undefined,
            .folder = folder,
            .script = script,
            .catalogs = extras.catalogs,
            .tests = extras.tests,
        };
        if (!events.start(io)) {
            allocator.free(folder);
            allocator.destroy(events);
            return null;
        }
        assert(events.folder.len > 0);
        return events;
    }

    /// Starts nightwatch on the folder; false, with nothing left running, when it can't.
    fn start(events: *Events, io: std.Io) bool {
        assert(std.fs.path.isAbsolute(events.folder));
        events.backend = Backend.init(io, events.allocator, &events.handler) catch return false;
        events.backend.watch(events.folder) catch {
            events.backend.deinit();
            return false;
        };
        return true;
    }

    /// Stops the watch, joining nightwatch's thread, and frees the state.
    // lint: allow recursion: `allocator.destroy` is the allocator's, not this `destroy`.
    pub fn destroy(events: *Events) void {
        assert(events.folder.len > 0);
        const allocator = events.allocator;
        // No event comes once nightwatch's thread is joined.
        events.backend.deinit();
        allocator.free(events.folder);
        allocator.destroy(events);
    }

    /// Whether an event came since the last call, which takes it.
    pub fn take(events: *Events) bool {
        return events.pending.swap(false, .acq_rel);
    }

    fn note(events: *Events, path: []const u8, object_type: ObjectType) void {
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const relative = relative_path(events.folder, path, &buffer) orelse return;
        const wakes = switch (object_type) {
            .dir => events.is_watched(relative),
            .file => events.is_taken(relative),
            .unknown => events.is_watched(relative) or events.is_taken(relative),
        };
        if (wakes) events.pending.store(true, .release);
    }

    /// Whether the folder at `relative` may hold a file that is taken: with the translations, a
    /// language's folder of data files too.
    fn is_watched(events: *const Events, relative: []const u8) bool {
        if (events.catalogs and is_language_folder(relative)) return true;
        if (events.tests and std.mem.eql(u8, relative, tests_folder)) return true;
        return is_watched_folder(relative, events.script);
    }

    fn is_taken(events: *const Events, relative: []const u8) bool {
        if (events.catalogs) {
            if (story_files.is_catalog(relative) or story_files.is_overlay(relative)) return true;
        }
        // Beside a script, a test of another script too: the listing decides.
        if (events.tests and story_files.is_test(relative)) return true;
        return is_story_file(relative, events.script);
    }

    fn on_change(
        handler: *Backend.Handler,
        path: []const u8,
        _: nightwatch.EventType,
        object_type: ObjectType,
    ) error{HandlerFailed}!void {
        const events: *Events = @alignCast(@fieldParentPtr("handler", handler));
        events.note(path, object_type);
    }

    fn on_rename(
        handler: *Backend.Handler,
        source: []const u8,
        destination: []const u8,
        object_type: ObjectType,
    ) error{HandlerFailed}!void {
        const events: *Events = @alignCast(@fieldParentPtr("handler", handler));
        events.note(source, object_type);
        events.note(destination, object_type);
    }

    fn should_watch(handler: *Backend.Handler, path: []const u8, object_type: ObjectType) bool {
        const events: *Events = @alignCast(@fieldParentPtr("handler", handler));
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const relative = relative_path(events.folder, path, &buffer) orelse return false;
        return switch (object_type) {
            .dir => events.is_watched(relative),
            .file, .unknown => events.is_taken(relative),
        };
    }
};

/// `path` under `folder`, with `/` separators, or null when it is elsewhere; empty for the
/// folder itself.
pub fn relative_path(folder: []const u8, path: []const u8, buffer: []u8) ?[]const u8 {
    assert(folder.len > 0);
    if (!std.mem.startsWith(u8, path, folder)) return null;
    const rest = path[folder.len..];
    if (rest.len == 0) return "";
    if (!std.fs.path.isSep(rest[0])) return null;
    const relative = rest[1..];
    if (relative.len > buffer.len) return null;
    for (relative, buffer[0..relative.len]) |byte, *out| out.* = if (byte == '\\') '/' else byte;
    return buffer[0..relative.len];
}

/// Whether the folder at `relative` may hold a story file, so its events count: the story's
/// own folders, as deep as the walk goes, and `l10n/` at the root for the lock file.
pub fn is_watched_folder(relative: []const u8, script: bool) bool {
    if (relative.len == 0) return true;
    if (std.mem.eql(u8, relative, lock_folder)) return true;
    if (script) return false;
    // The walk lists one level deeper than the limit, so the import can report it.
    if (story_files.depth_of(relative) > limits.folder_depth_max) return false;
    var parts = std.mem.splitScalar(u8, relative, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or story_files.is_skipped(part)) return false;
    }
    return true;
}

/// Whether the folder at `relative` is a language's, `l10n/de`, or in one: it holds data files
/// where the story has them.
pub fn is_language_folder(relative: []const u8) bool {
    if (!std.mem.startsWith(u8, relative, lock_folder ++ "/")) return false;
    return is_watched_folder(relative[lock_folder.len + 1 ..], false);
}

/// Whether the file at `relative` is one the story's listing holds.
pub fn is_story_file(relative: []const u8, script: bool) bool {
    if (relative.len == 0) return false;
    if (story_files.is_lock(relative)) return true;
    if (script and std.mem.indexOfScalar(u8, relative, '/') != null) return false;
    return story_files.kind_of(relative) != null;
}

const testing = std.testing;

test relative_path {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("", relative_path("/s", "/s", &buffer).?);
    try testing.expectEqualStrings("a/b.krt", relative_path("/s", "/s/a/b.krt", &buffer).?);
    try testing.expectEqual(null, relative_path("/s", "/story/a.krt", &buffer));
    try testing.expectEqual(null, relative_path("/s", "/t/a.krt", &buffer));
}

test is_watched_folder {
    for ([_][]const u8{ "", "fair", "fair/stalls", lock_folder }) |relative| {
        try testing.expect(is_watched_folder(relative, false));
    }
    for ([_][]const u8{ ".git", "tests", "l10n/de", "fair/.cache", "fair/tests" }) |relative| {
        try testing.expect(!is_watched_folder(relative, false));
    }
    try testing.expect(is_watched_folder("", true));
    try testing.expect(is_watched_folder(lock_folder, true));
    try testing.expect(!is_watched_folder("fair", true));
}

test is_language_folder {
    for ([_][]const u8{ "l10n/de", "l10n/de/table" }) |relative| {
        try testing.expect(is_language_folder(relative));
    }
    for ([_][]const u8{ "", "l10n", "l10n/.git", "l10n/de/tests", "fair/l10n/de" }) |relative| {
        try testing.expect(!is_language_folder(relative));
    }
}

test is_story_file {
    const story = [_][]const u8{ "story.krt", "fair/a.krt", "cards.ziggy", "cards.ziggy-schema" };
    for (story) |relative| try testing.expect(is_story_file(relative, false));
    try testing.expect(is_story_file(story_files.lock_path, false));
    try testing.expect(is_story_file(story_files.lock_path, true));
    for ([_][]const u8{ ".story.krt.swp", "notes.txt", "tests/a.krt", "l10n/de.po" }) |relative| {
        try testing.expect(!is_story_file(relative, false));
    }
    try testing.expect(is_story_file("cast.ziggy", true));
    try testing.expect(!is_story_file("fair/fair.krt", true));
}
