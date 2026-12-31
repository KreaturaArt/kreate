//! The stories the editor has open (spec §11.5.2–4), at most `limits.stories_max`: which one
//! a file belongs to, and when each is linked. One more closes the one used longest ago; it is
//! read again when one of its files is touched.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate = @import("kreate");
const Host = @import("host.zig").Host;
const limits = @import("limits.zig");
const Documents = @import("documents.zig").Documents;
const open_story = @import("open_story.zig");

const story_files = compiler.story_files;
const memory_carver = compiler.memory_carver;
const Block = []align(memory_carver.alignment_max) u8;
const Entry = story_files.Entry;
const OpenStory = open_story.OpenStory;
const Place = open_story.Place;
const Scratch = open_story.Scratch;
const Timestamp = std.Io.Timestamp;

const root_scripts = [_][]const u8{ "story.krt", "story.kreate" };

/// Which story an open file belongs to. The story itself may be closed.
const Home = struct {
    kind: enum {
        /// None: a file that isn't on the disk, or a Ziggy file outside a folder's story,
        /// unless a script beside it is open.
        none,
        /// The folder's story.
        folder,
        /// The story of the file itself, a script.
        script,
        /// The story of a script beside it.
        beside,
    } = .none,
    /// The length of the path's folder that is the story's, with its `/`.
    root_len: u32 = 0,
};

pub const Stories = struct {
    host: Host,
    scratch: Scratch,
    memory: [limits.stories_max]Block,
    stories: [limits.stories_max]OpenStory = undefined,
    is_open: [limits.stories_max]bool = @splat(false),
    homes: [limits.documents_max]Home = @splat(.{}),
    /// Counts the uses, so that each story's `used_at` orders them.
    uses: u64 = 0,
    watch_options: kreate.WatcherOptions = .{
        .quiet_ms = kreate_quiet_ms,
        .rescan_ms = limits.rescan_ms,
    },

    const kreate_quiet_ms = 100;

    pub fn init(host: Host, scratch: Scratch, memory: [limits.stories_max]Block) Stories {
        for (memory) |block| assert(block.len > 0);
        assert(scratch.entries.len == open_story.entries_max);
        return .{ .host = host, .scratch = scratch, .memory = memory };
    }

    /// Closes every story, which ends its watcher.
    pub fn deinit(stories: *Stories) void {
        for (0..limits.stories_max) |index| {
            if (stories.is_open[index]) stories.stories[index].close();
        }
        stories.* = undefined;
    }

    /// Finds out where the file belongs that was just opened in `slot`.
    pub fn settle(stories: *Stories, documents: *const Documents, slot: u32) void {
        const path = documents.path_of(slot) orelse {
            stories.homes[slot] = .{};
            return;
        };
        stories.homes[slot] = stories.home_of(path);
        assert(stories.homes[slot].root_len < path.len);
    }

    fn home_of(stories: *Stories, path: []const u8) Home {
        const folder_len = std.mem.lastIndexOfScalar(u8, path, '/') orelse return .{};
        const own_folder: u32 = @intCast(folder_len + 1);
        if (own_folder == path.len) return .{};
        const name = path[own_folder..];
        // A story's own script, though it may not be saved yet.
        for (root_scripts) |root_script| {
            if (std.mem.eql(u8, name, root_script)) {
                return .{ .kind = .folder, .root_len = own_folder };
            }
        }
        var root_len = own_folder;
        for (0..core.limits.folder_depth_max + 1) |_| {
            if (stories.has_root_script(path[0..root_len])) {
                const in_story = path[root_len..];
                // A file of `tests/`, say, is in the folder and not of its story.
                if (!is_of_story(in_story)) break;
                return .{ .kind = .folder, .root_len = root_len };
            }
            const above = std.mem.lastIndexOfScalar(u8, path[0 .. root_len - 1], '/') orelse break;
            root_len = @intCast(above + 1);
        }
        const kind = story_files.kind_of(name) orelse return .{};
        return .{ .kind = if (kind == .script) .script else .beside, .root_len = own_folder };
    }

    fn has_root_script(stories: *Stories, root: []const u8) bool {
        var buffer: [limits.uri_bytes_max + 16]u8 = undefined;
        for (root_scripts) |name| {
            const path = std.fmt.bufPrint(&buffer, "{s}{s}", .{ root, name }) catch return false;
            const place = stories.host.place_of(path) orelse return false;
            const stat = place.dir.statFile(stories.host.io, place.path, .{}) catch continue;
            if (stat.kind != .directory) return true;
        }
        return false;
    }

    /// The story that must close for that of the open file in `slot` to open: the one used
    /// longest ago, if there is no place for one more.
    pub fn one_too_many(stories: *const Stories, documents: *const Documents, slot: u32) ?u32 {
        const kind = stories.homes[slot].kind;
        if (kind == .none or kind == .beside) return null;
        if (stories.find(documents, slot) != null or stories.free_slot() != null) return null;
        var oldest: u32 = 0;
        for (stories.stories, 0..) |story, index| {
            if (story.used_at < stories.stories[oldest].used_at) oldest = @intCast(index);
        }
        return oldest;
    }

    pub fn close(stories: *Stories, index: u32) void {
        assert(stories.is_open[index]);
        stories.stories[index].close();
        stories.is_open[index] = false;
    }

    /// The story of the open file in `slot`, as the one used last. It is opened if it isn't,
    /// for which there must be a place (`one_too_many`).
    pub fn use(
        stories: *Stories,
        documents: *const Documents,
        slot: u32,
        now: Timestamp,
    ) ?u32 {
        const index = stories.find(documents, slot) orelse index: {
            const home = stories.homes[slot];
            if (home.kind == .none or home.kind == .beside) return null;
            const path = documents.path_of(slot).?;
            const index = stories.free_slot() orelse unreachable;
            stories.is_open[index] = true;
            stories.stories[index].open(stories.memory[index], .{
                .root = path[0..home.root_len],
                .script = if (home.kind == .script) path[home.root_len..] else null,
            }, stories.watch_options, now);
            break :index index;
        };
        stories.uses += 1;
        stories.stories[index].used_at = stories.uses;
        return index;
    }

    /// Says that the open file in `slot` changed, to each open story it is in: a Ziggy file is
    /// in those of all the scripts beside it.
    pub fn mark_changed(
        stories: *Stories,
        documents: *const Documents,
        slot: u32,
        now: Timestamp,
    ) void {
        for (0..limits.stories_max) |position| {
            const index: u32 = @intCast(position);
            if (!stories.is_open[index] or !stories.holds(index, documents, slot)) continue;
            stories.stories[index].changed_at = now;
        }
    }

    /// The open story of the file in `slot`.
    pub fn find(stories: *const Stories, documents: *const Documents, slot: u32) ?u32 {
        for (0..limits.stories_max) |index| {
            if (stories.is_open[index] and stories.holds(@intCast(index), documents, slot)) {
                return @intCast(index);
            }
        }
        return null;
    }

    /// Whether the open file in `slot` is one of the open story's.
    pub fn holds(stories: *const Stories, index: u32, documents: *const Documents, slot: u32) bool {
        assert(stories.is_open[index]);
        const place = stories.stories[index].place;
        const home = stories.homes[slot];
        const path = documents.path_of(slot) orelse return false;
        const root = path[0..home.root_len];
        return switch (home.kind) {
            .none => false,
            .folder => place.equals(.{ .root = root, .script = null }),
            .script => place.equals(.{ .root = root, .script = path[home.root_len..] }),
            .beside => place.script != null and std.mem.eql(u8, place.root, root),
        };
    }

    /// A place for one more story.
    fn free_slot(stories: *const Stories) ?u32 {
        const index = std.mem.indexOfScalar(bool, &stories.is_open, false) orelse return null;
        return @intCast(index);
    }

    /// The slot of the open file at `path` in the open story at `index`.
    pub fn slot_of(
        stories: *const Stories,
        documents: *const Documents,
        index: u32,
        path: []const u8,
    ) ?u32 {
        for (documents.documents, 0..) |document, position| {
            const slot: u32 = @intCast(position);
            if (!document.is_open or !stories.holds(index, documents, slot)) continue;
            if (std.mem.eql(u8, stories.path_in_story(documents, slot), path)) return slot;
        }
        return null;
    }

    /// The path in its story of the open file in `slot`, which has one.
    pub fn path_in_story(
        stories: *const Stories,
        documents: *const Documents,
        slot: u32,
    ) []const u8 {
        assert(stories.homes[slot].kind != .none);
        return documents.path_of(slot).?[stories.homes[slot].root_len..];
    }

    /// The files of an open story, in `scratch.entries`: those on the disk, but the editor's
    /// text for each it has open, and those only the editor has. They hold until a file
    /// changes. A file too long for a story is the disk's, whose own length says so.
    pub fn files_of(stories: *Stories, documents: *const Documents, index: u32) []const Entry {
        assert(stories.is_open[index]);
        const entries = stories.scratch.entries;
        var count: u32 = 0;
        for (documents.documents, 0..) |document, position| {
            const slot: u32 = @intCast(position);
            if (!document.is_open or !stories.holds(index, documents, slot)) continue;
            const text = documents.text_of(slot) orelse continue;
            entries[count] = .{ .path = stories.path_in_story(documents, slot), .bytes = text };
            count += 1;
        }
        const open_count = count;
        for (stories.stories[index].disk_files()) |file| {
            for (entries[0..open_count]) |open| {
                if (std.mem.eql(u8, open.path, file.path)) break;
            } else {
                entries[count] = file;
                count += 1;
            }
        }
        return entries[0..count];
    }

    /// Whether the open story at `index` has waited long enough for its link.
    pub fn is_due(stories: *const Stories, index: u32, now: Timestamp) bool {
        assert(stories.is_open[index]);
        const changed_at = stories.stories[index].changed_at orelse return false;
        return changed_at.durationTo(now).nanoseconds >= limits.quiet_ms * std.time.ns_per_ms;
    }

    /// How long there is nothing to do at most, after a `tick` at `now`; null without a story.
    pub fn wait(stories: *const Stories, now: Timestamp) ?std.Io.Duration {
        var result: ?std.Io.Duration = null;
        for (0..limits.stories_max) |index| {
            if (!stories.is_open[index]) continue;
            var until: std.Io.Duration = result orelse .fromMilliseconds(limits.poll_ms);
            if (stories.stories[index].changed_at) |changed_at| {
                const due = changed_at.addDuration(.fromMilliseconds(limits.quiet_ms));
                const left = @max(now.durationTo(due).nanoseconds, 0);
                until.nanoseconds = @min(until.nanoseconds, left);
            }
            result = until;
        }
        return result;
    }
};

/// Whether a file at `path` in a story's folder is one the link reads.
fn is_of_story(path: []const u8) bool {
    assert(path.len > 0);
    return story_files.kind_of(path) != null or story_files.is_lock(path);
}
