//! A story's files as they are saved, for a dev build that links its story itself (spec
//! §11.3.7): the host polls a `Watcher`, links the files a change gives and reloads its story.
//!
//! It polls the file system: a story has at most `limits.files_per_story_max` files, and
//! sizes, inodes and times work alike on every system and with editors that save by renaming.
//! A change is given once the files have been quiet for a moment, so a save of several files
//! comes as one, and a file still being written isn't taken. What decides is the bytes: a
//! file that was touched, or changed and changed back, gives nothing.
//!
//! It allocates, unlike the rest of this module: it is for dev builds, and a build that
//! doesn't use it compiles none of it.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");

const story_walk = compiler.story_walk;
const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const File = compiler.story_files.Entry;
const Listed = story_walk.Listed;
const Timestamp = std.Io.Timestamp;

/// What reading the story's folder can fail with; `NotAStory` when no story file is there.
pub const Error = story_walk.Error;

pub const Options = struct {
    /// How long no file may change before a change is given.
    quiet_ms: u32 = 100,
};

/// The story after a save. Its slices and bytes hold until the next change is given; its
/// paths until `deinit`, as a linked story keeps those of its files.
pub const Change = struct {
    /// Every file of the story, in path order, for `kreate.link`.
    files: []const File,
    /// The paths whose bytes differ from the change before, in path order.
    changed: []const []const u8,
    added: []const []const u8,
    removed: []const []const u8,
};

pub const Watcher = struct {
    allocator: Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    path: []const u8,
    quiet: std.Io.Duration,
    /// Every path ever given, once, so a story linked from an earlier change keeps its own.
    paths: std.StringHashMapUnmanaged(void) = .empty,
    /// The files of the last change, or of `init`.
    given: Snapshot,
    /// What the last scan found.
    seen: Scan,
    /// When a scan last differed from the one before, while its change is still to be given.
    unsettled_since: ?Timestamp = null,
    scanned_at: ?Timestamp = null,

    /// Watches the story at `path` under `directory`, a folder or a script, and reads its
    /// files: `files` gives them, to link the first story from. `directory` stays open as
    /// long as the watcher is used.
    pub fn init(
        allocator: Allocator,
        io: std.Io,
        directory: std.Io.Dir,
        path: []const u8,
        options: Options,
    ) Error!Watcher {
        assert(path.len > 0);
        const path_copy = try allocator.dupe(u8, path);
        var watcher: Watcher = .{
            .allocator = allocator,
            .io = io,
            .directory = directory,
            .path = path_copy,
            .quiet = .fromMilliseconds(options.quiet_ms),
            .given = .{ .arena = .init(allocator) },
            .seen = .{ .arena = .init(allocator) },
        };
        errdefer watcher.deinit();
        _ = try watcher.scan();
        if (watcher.seen.failure) |failure| return failure;
        watcher.given.files = try watcher.read_files(&watcher.given.arena);
        // A file saved while they were read: the next polls give it.
        if (try watcher.scan()) watcher.unsettled_since = .now(io, .awake);
        return watcher;
    }

    pub fn deinit(watcher: *Watcher) void {
        watcher.given.arena.deinit();
        watcher.seen.arena.deinit();
        var paths = watcher.paths.keyIterator();
        while (paths.next()) |path| watcher.allocator.free(path.*);
        watcher.paths.deinit(watcher.allocator);
        watcher.allocator.free(watcher.path);
        watcher.* = undefined;
    }

    /// Every file of the last change, or of `init`, in path order. They hold as `Change`'s.
    pub fn files(watcher: *const Watcher) []const File {
        assert(watcher.given.files.len > 0);
        return watcher.given.files;
    }

    /// The bytes of the story's file at `path`, such as one of `Reloaded.changed_data`; null
    /// when the last change has no such file.
    pub fn bytes_of(watcher: *const Watcher, path: []const u8) ?[]const u8 {
        for (watcher.files()) |file| {
            if (std.mem.eql(u8, file.path, path)) return file.bytes;
        }
        return null;
    }

    /// The story after a save, once its files are quiet; null while nothing changed. It never
    /// waits, and may be called every frame: it looks at the files twice in the quiet time at
    /// most. An error that lasts is given once, and the watcher goes on: when the files can
    /// be read again, what changed meanwhile is a change like any other.
    pub fn poll(watcher: *Watcher) Error!?Change {
        return watcher.poll_at(.now(watcher.io, .awake));
    }

    /// `poll` at the time `now` of the `awake` clock.
    pub fn poll_at(watcher: *Watcher, now: Timestamp) Error!?Change {
        const quiet = watcher.quiet.nanoseconds;
        if (watcher.scanned_at) |scanned_at| {
            if (scanned_at.durationTo(now).nanoseconds < @divTrunc(quiet, 2)) return null;
        }
        watcher.scanned_at = now;
        if (try watcher.scan()) {
            watcher.unsettled_since = now;
            return null;
        }
        const since = watcher.unsettled_since orelse return null;
        if (since.durationTo(now).nanoseconds < quiet) return null;
        if (watcher.seen.failure) |failure| {
            watcher.unsettled_since = null;
            return failure;
        }
        return watcher.give(now);
    }

    /// The change from the files given last to those seen now, or null when none differs or
    /// one was saved while they were read.
    fn give(watcher: *Watcher, now: Timestamp) Error!?Change {
        assert(watcher.unsettled_since != null);
        assert(watcher.seen.failure == null);
        var next: Snapshot = .{ .arena = .init(watcher.allocator) };
        errdefer next.arena.deinit();
        const read = watcher.read_files(&next.arena);
        if (try watcher.scan()) {
            watcher.unsettled_since = now;
            next.arena.deinit();
            return null;
        }
        next.files = read catch |failure| {
            // Given once, unless the same files may be read the next time.
            if (!is_passing(failure)) watcher.unsettled_since = null;
            return failure;
        };
        const change = try compare(next.arena.allocator(), watcher.given.files, next.files);
        watcher.unsettled_since = null;
        if (change.changed.len + change.added.len + change.removed.len == 0) {
            next.arena.deinit();
            return null;
        }
        watcher.given.arena.deinit();
        watcher.given = next;
        return change;
    }

    /// Lists the story's files again: whether they, or what listing them fails with, differ
    /// from the last time.
    fn scan(watcher: *Watcher) (Allocator.Error || std.Io.Cancelable)!bool {
        var next: Scan = .{ .arena = .init(watcher.allocator) };
        errdefer next.arena.deinit();
        if (watcher.list_files(next.arena.allocator())) |listed| {
            next.listed = listed;
        } else |failure| switch (failure) {
            error.OutOfMemory, error.Canceled => |passing| return passing,
            else => next.failure = failure,
        }
        if (next.equals(&watcher.seen)) {
            next.arena.deinit();
            return false;
        }
        watcher.seen.arena.deinit();
        watcher.seen = next;
        return true;
    }

    fn list_files(watcher: *const Watcher, arena: Allocator) Error![]const Listed {
        const source: story_walk.Source = try .open(watcher.io, watcher.directory, watcher.path);
        defer source.close(watcher.io);
        return source.list(watcher.io, arena);
    }

    /// The bytes of the files seen last, in `arena`.
    fn read_files(watcher: *Watcher, arena_state: *ArenaAllocator) Error![]const File {
        const arena = arena_state.allocator();
        const listed = watcher.seen.listed;
        assert(listed.len > 0);
        const source: story_walk.Source = try .open(watcher.io, watcher.directory, watcher.path);
        defer source.close(watcher.io);
        const read = try arena.alloc(File, listed.len);
        for (read, listed) |*file, found| {
            file.* = .{
                .path = try watcher.keep_path(found.path),
                .bytes = try source.read(watcher.io, arena, found.path),
            };
        }
        return read;
    }

    /// The watcher's own copy of `path`, the same one each time.
    fn keep_path(watcher: *Watcher, path: []const u8) Allocator.Error![]const u8 {
        if (watcher.paths.getKey(path)) |kept| return kept;
        const copy = try watcher.allocator.dupe(u8, path);
        errdefer watcher.allocator.free(copy);
        try watcher.paths.put(watcher.allocator, copy, {});
        return copy;
    }
};

const Snapshot = struct {
    arena: ArenaAllocator,
    files: []const File = &.{},
};

const Scan = struct {
    arena: ArenaAllocator,
    listed: []const Listed = &.{},
    failure: ?Error = null,

    fn equals(left: *const Scan, right: *const Scan) bool {
        assert(left.failure == null or left.listed.len == 0);
        if (left.failure != null or right.failure != null) {
            const left_failure = left.failure orelse return false;
            return left_failure == (right.failure orelse return false);
        }
        if (left.listed.len != right.listed.len) return false;
        for (left.listed, right.listed) |one, other| {
            if (!std.meta.eql(one.stamp, other.stamp)) return false;
            if (!std.mem.eql(u8, one.path, other.path)) return false;
        }
        return true;
    }
};

/// Whether the same files may be read the next time, though nothing about them changes.
fn is_passing(failure: Error) bool {
    return failure == error.OutOfMemory or failure == error.Canceled;
}

/// What differs from `before` to `after`, both in path order.
fn compare(arena: Allocator, before: []const File, after: []const File) !Change {
    var changed: std.ArrayList([]const u8) = .empty;
    var added: std.ArrayList([]const u8) = .empty;
    var removed: std.ArrayList([]const u8) = .empty;
    var before_index: u32 = 0;
    var after_index: u32 = 0;
    while (before_index < before.len or after_index < after.len) {
        const order: std.math.Order = if (before_index == before.len)
            .gt
        else if (after_index == after.len)
            .lt
        else
            std.mem.order(u8, before[before_index].path, after[after_index].path);
        switch (order) {
            .lt => try removed.append(arena, before[before_index].path),
            .gt => try added.append(arena, after[after_index].path),
            .eq => if (!std.mem.eql(u8, before[before_index].bytes, after[after_index].bytes)) {
                try changed.append(arena, after[after_index].path);
            },
        }
        before_index += @intFromBool(order != .gt);
        after_index += @intFromBool(order != .lt);
    }
    assert(before_index == before.len and after_index == after.len);
    return .{
        .files = after,
        .changed = changed.items,
        .added = added.items,
        .removed = removed.items,
    };
}
