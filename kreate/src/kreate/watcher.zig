//! A story's files as they are saved, for a dev build that links its story itself (spec
//! §11.3.7): the host polls a `Watcher`, links the files a change gives and reloads its story.
//!
//! The system's file events, through nightwatch (watcher_events.zig), say when to look: a
//! poll lists the story's files only after an event, while a change settles, and once every
//! safety interval, as an event can be lost (inotify's queue may overflow unreported). Where
//! the system can't watch the folder, or while it is gone, a poll lists them every time. A
//! listing compares sizes, inodes and times, which work alike on every system and with
//! editors that save by renaming. A change is given once the files have been quiet for a
//! moment, so a save of several files comes as one, and a file still being written isn't
//! taken. What decides is the bytes: a file that was touched, or changed and changed back,
//! gives nothing.
//!
//! It allocates, unlike the rest of this module, and nightwatch runs a thread: it is for dev
//! builds, and a build that doesn't use it compiles none of it.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const compiler = @import("compiler");

const story_walk = compiler.story_walk;
const Events = if (has_events)
    @import("watcher_events.zig").Events
else
    @import("watcher_no_events.zig").Events;
const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const File = compiler.story_files.Entry;
const Listed = story_walk.Listed;
const Timestamp = std.Io.Timestamp;

/// Whether nightwatch knows the system.
const has_events = switch (builtin.os.tag) {
    .linux, .windows, .macos, .freebsd, .netbsd, .openbsd, .dragonfly => true,
    else => false,
};

/// What reading the story's folder can fail with; `NotAStory` when no story file is there.
pub const Error = story_walk.Error;

pub const Options = struct {
    /// How long no file may change before a change is given.
    quiet_ms: u32 = 100,
    /// How often a poll lists the files without an event, in case one was lost.
    rescan_ms: u32 = 1000,
    /// Whether to take the system's file events; without them a poll always lists the files,
    /// which a test that takes the time itself wants.
    events: bool = true,
    /// Whether the catalogs, `l10n/CODE.po`, and the languages' data files,
    /// `l10n/CODE/PATH.ziggy`, are among the files, for a game that makes its language packs
    /// from them (`kreate.Packs`): a saved translation is a change then.
    catalogs: bool = false,
    /// Whether the story's tests are among the files (`story_walk.Source.list_tests`), for a
    /// host that runs them on each save: a saved test is a change then.
    tests: bool = false,
};

/// The files that a watcher's events wake it for besides the story's own, as `Options` asks.
pub const Extras = struct {
    catalogs: bool = false,
    tests: bool = false,
};

/// The story after a save. Its slices and bytes hold until the next change is given; its
/// paths until `deinit`, as a linked story keeps those of its files.
pub const Change = struct {
    /// Every file of the story, in path order, for `kreate.link`, and its translations and its
    /// tests if they were asked for (`Options.catalogs`, `Options.tests`), which the link
    /// passes over.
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
    rescan: std.Io.Duration,
    /// Whether to take file events, as `Options.events` said.
    events_wanted: bool,
    /// Whether to give the translations, as `Options.catalogs` said.
    catalogs: bool,
    /// Whether to give the tests, as `Options.tests` said.
    tests: bool,
    /// The file events of the story's folder; null where the system can't watch it.
    events: ?*Events = null,
    /// How many times the files were listed, for the tests.
    scan_count: u64 = 0,
    /// Every path ever given, once, so a story linked from an earlier change keeps its own.
    paths: std.StringHashMapUnmanaged(void) = .empty,
    /// The files of the last change, or of `init`.
    given: Snapshot,
    /// What the last scan found.
    seen: Scan,
    /// When a scan last differed from the one before, while its change is still to be given.
    unsettled_since: ?Timestamp = null,
    /// Whether `notice` was called since the last scan, or that scan was in vain.
    is_noticed: bool = false,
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
            .rescan = .fromMilliseconds(@max(options.rescan_ms, options.quiet_ms)),
            .events_wanted = options.events,
            .catalogs = options.catalogs,
            .tests = options.tests,
            .given = .{ .arena = .init(allocator) },
            .seen = .{ .arena = .init(allocator) },
        };
        errdefer watcher.deinit();
        // Before the first listing, so that a save while it runs is an event.
        if (options.events) try watcher.watch_events();
        _ = try watcher.scan();
        if (watcher.seen.failure) |failure| return failure;
        watcher.given.files = try watcher.read_files(&watcher.given.arena);
        // A file saved while they were read: the next polls give it.
        if (try watcher.scan()) {
            watcher.unsettled_since = .now(io, .awake);
            watcher.is_noticed = true;
        }
        return watcher;
    }

    pub fn deinit(watcher: *Watcher) void {
        if (watcher.events) |events| events.destroy();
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

    /// Says that files may have changed, as a host may know from elsewhere: the next poll that
    /// is due lists them, as after an event.
    pub fn notice(watcher: *Watcher) void {
        watcher.is_noticed = true;
    }

    /// The story after a save, once its files are quiet; null while nothing changed. It never
    /// waits, and may be called every frame: it lists the files twice in the quiet time at
    /// most, and with file events only after one, while a change settles, or once a rescan
    /// interval. An error that lasts is given once, and the watcher goes on: when the files
    /// can be read again, what changed meanwhile is a change like any other.
    pub fn poll(watcher: *Watcher) Error!?Change {
        return watcher.poll_at(.now(watcher.io, .awake));
    }

    /// `poll` at the time `now` of the `awake` clock.
    pub fn poll_at(watcher: *Watcher, now: Timestamp) Error!?Change {
        const quiet = watcher.quiet.nanoseconds;
        if (watcher.scanned_at) |scanned_at| {
            const since_scan = scanned_at.durationTo(now).nanoseconds;
            if (since_scan < @divTrunc(quiet, 2)) return null;
            if (!watcher.is_scan_due(since_scan)) return null;
        }
        watcher.scanned_at = now;
        watcher.is_noticed = false;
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

    /// The story as it is now, for a host that knows that its files are quiet, or doesn't poll:
    /// as `poll` once they are. What was saved while they were read is for the next call.
    pub fn refresh(watcher: *Watcher, now: Timestamp) Error!?Change {
        watcher.scanned_at = now;
        watcher.is_noticed = false;
        if (try watcher.scan()) watcher.unsettled_since = now;
        if (watcher.unsettled_since == null) return null;
        if (watcher.seen.failure) |failure| {
            watcher.unsettled_since = null;
            return failure;
        }
        defer watcher.is_noticed = watcher.unsettled_since != null;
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

    /// Whether a poll `since_scan` nanoseconds after the last listing lists the files: always
    /// without file events, and while a change settles or the folder can't be read; with
    /// them after an event, which it takes, or once the rescan interval is over.
    fn is_scan_due(watcher: *Watcher, since_scan: i96) bool {
        assert(since_scan >= 0);
        const events = watcher.events orelse return true;
        if (watcher.unsettled_since != null) return true;
        if (watcher.seen.failure != null) return true;
        if (watcher.is_noticed or events.take()) return true;
        return since_scan >= watcher.rescan.nanoseconds;
    }

    /// Watches the folder again once it can be read after it couldn't: a folder that was
    /// gone and is back is another folder to the system.
    fn rewatch(watcher: *Watcher) Allocator.Error!void {
        assert(watcher.events_wanted);
        if (watcher.events) |events| events.destroy();
        watcher.events = null;
        try watcher.watch_events();
    }

    fn watch_events(watcher: *Watcher) Allocator.Error!void {
        assert(watcher.events == null);
        watcher.events = try Events.create(
            watcher.allocator,
            watcher.io,
            watcher.directory,
            watcher.path,
            .{ .catalogs = watcher.catalogs, .tests = watcher.tests },
        );
    }

    /// Lists the story's files again: whether they, or what listing them fails with, differ
    /// from the last time.
    fn scan(watcher: *Watcher) (Allocator.Error || std.Io.Cancelable)!bool {
        watcher.scan_count += 1;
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
        const recovered = watcher.seen.failure != null and next.failure == null;
        watcher.seen.arena.deinit();
        watcher.seen = next;
        if (recovered and watcher.events_wanted) try watcher.rewatch();
        return true;
    }

    fn list_files(watcher: *const Watcher, arena: Allocator) Error![]const Listed {
        const source: story_walk.Source = try .open(watcher.io, watcher.directory, watcher.path);
        defer source.close(watcher.io);
        const listed = try source.list(watcher.io, arena);
        if (!watcher.catalogs and !watcher.tests) return listed;
        const catalogs = if (watcher.catalogs)
            try source.list_translations(watcher.io, arena)
        else
            &.{};
        const tests = if (watcher.tests) try source.list_tests(watcher.io, arena) else &.{};
        const all = try std.mem.concat(arena, Listed, &.{ listed, catalogs, tests });
        std.mem.sort(Listed, all, {}, path_less);
        return all;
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

fn path_less(_: void, left: Listed, right: Listed) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}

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

test {
    _ = @import("watcher_events.zig");
    _ = @import("watcher_no_events.zig");
}
