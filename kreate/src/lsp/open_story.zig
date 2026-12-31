//! A story the editor has open (spec §11.5.2–4): its files as they are on the disk, the image
//! of each script's unit, and the last link that worked. All of it lives in the story's share
//! of the memory: a quarter is a region for what comes and goes, and the rest holds the last
//! link that worked and, beside it, the one being made. A link has its own copy of the files,
//! so it still stands when they change.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate = @import("kreate");
const Host = @import("host.zig").Host;
const limits = @import("limits.zig");
const Region = @import("region.zig").Region;

const memory_carver = compiler.memory_carver;
const story_files = compiler.story_files;
const story_import = compiler.story_import;
const story_link = compiler.story_link;
const Block = []align(memory_carver.alignment_max) u8;
const Carver = memory_carver.Carver;
const Entry = story_files.Entry;
const Image = story_import.Image;
const Imported = story_import.Imported;
const Sink = compiler.story_diagnostics.Sink;
const Timestamp = std.Io.Timestamp;
const file_bytes_max = core.limits.file_bytes_max;

/// The files a story may be linked from: those a walk lists, which is one more than a story may
/// have, its lock file, and those only the editor has.
pub const entries_max = core.limits.files_per_story_max + 2 + limits.documents_max;

/// What every story's import takes for a moment, so it is there once.
pub const Scratch = struct {
    build: Block,
    image: Block,
    entries: []Entry,
    kept: []?Image,
    diagnostics: compiler.story_diagnostics.Buffers,

    pub fn carve(carver: *Carver) Scratch {
        const image_bytes = compiler.unit_image.image_bytes_max(file_bytes_max);
        return .{
            .build = carver.take_aligned_bytes(story_import.build_memory_bytes(file_bytes_max)),
            .image = carver.take_aligned_bytes(image_bytes),
            .entries = carver.take(Entry, entries_max),
            .kept = carver.take(?Image, entries_max),
            .diagnostics = .carve(carver),
        };
    }
};

/// Where a story is.
pub const Place = struct {
    /// Its folder, or the one its script is in: absolute, with a `/` at its end.
    root: []const u8,
    /// The script of a single-file story, a name in `root`.
    script: ?[]const u8,

    pub fn equals(place: Place, other: Place) bool {
        if (!std.mem.eql(u8, place.root, other.root)) return false;
        const script = place.script orelse return other.script == null;
        return std.mem.eql(u8, script, other.script orelse return false);
    }
};

/// A link of a story, whether it worked or not.
pub const Link = struct {
    /// The files it was made from.
    entries: []const Entry,
    /// With the diagnostics of the import and the link.
    imported: Imported,
    /// Null when the import failed.
    linking: ?story_link.Linking,
    /// No other link of the server's has it.
    number: u64,
    /// Where it lives in the story's memory for links.
    start: u64,
    end: u64,

    pub fn worked(link: *const Link) bool {
        const linking = link.linking orelse return false;
        assert((linking.story != null) == (link.imported.sink.total() == 0));
        return linking.story != null;
    }
};

/// A script's unit, by what it was built from.
const KeptUnit = struct {
    source_len: u64,
    source_hash: u64,
    image: []align(memory_carver.alignment_max) u8,

    fn is_of(kept: *const KeptUnit, bytes: []const u8) bool {
        if (kept.source_len != bytes.len) return false;
        return kept.source_hash == std.hash.Wyhash.hash(0, bytes);
    }
};

/// A file's list of diagnostics in the editor, which isn't empty.
pub const Published = struct {
    /// What the editor calls the file.
    uri: []const u8,
    /// Whether reading the file alone gave some of them.
    has_own: bool,
};

pub const Error = error{
    /// It needs more than its share of the memory: `needed_bytes` says how much at least, for
    /// a link.
    StoryTooBig,
};

/// When a change on the disk counts: once no file changed for a moment, or at once, as it was
/// said that they are quiet.
pub const When = enum { once_quiet, now };

pub const OpenStory = struct {
    region: Region,
    links: Block,
    place: Place,
    /// Null while the files can't be read; the story is then what the editor has open.
    watcher: ?kreate.Watcher = null,
    watch_options: kreate.WatcherOptions,
    /// When to try again, while there is no watcher.
    watch_at: Timestamp,
    /// What reading the files failed with the last time.
    watch_failure: ?kreate.WatcherError = null,
    units: std.StringHashMapUnmanaged(KeptUnit) = .empty,
    /// The last link that worked.
    linked: ?*const Link = null,
    /// The last link, if there was the memory for it.
    last: ?*const Link = null,
    /// The files the editor has diagnostics of (publishing.zig), by their paths.
    published: std.StringHashMapUnmanaged(Published) = .empty,
    needed_bytes: u64 = 0,
    is_said_too_big: bool = false,
    /// The last change, while it isn't linked yet.
    changed_at: ?Timestamp,
    /// When it was used last, as `Stories` counts.
    used_at: u64,

    /// Opens the story in `memory`, which it has to itself. It must stay where it is, as its
    /// watcher does. `watch` reads the files.
    pub fn open(
        story: *OpenStory,
        memory: Block,
        place: Place,
        options: kreate.WatcherOptions,
        now: Timestamp,
    ) void {
        assert(place.root.len > 0 and place.root[place.root.len - 1] == '/');
        const alignment = memory_carver.alignment_max;
        const region_bytes = std.mem.alignBackward(usize, memory.len / 4, alignment);
        assert(region_bytes > 2 * limits.uri_bytes_max);
        story.* = .{
            .region = .init(memory[0..region_bytes]),
            .links = @alignCast(memory[region_bytes..]),
            .place = undefined,
            .watch_options = options,
            .watch_at = now,
            .changed_at = now,
            .used_at = 0,
        };
        // The first two pieces of the region, which is longer than any path.
        const allocator = story.region.allocator();
        story.place.root = allocator.dupe(u8, place.root) catch unreachable;
        story.place.script = null;
        if (place.script) |name| {
            story.place.script = allocator.dupe(u8, name) catch unreachable;
        }
    }

    /// Frees what isn't in its memory: the watcher's thread and what it has of the system.
    pub fn close(story: *OpenStory) void {
        if (story.watcher) |*watcher| watcher.deinit();
        story.* = undefined;
    }

    /// Starts to watch the files, and reads them.
    fn start_watch(story: *OpenStory, host: *const Host) kreate.WatcherError!void {
        assert(story.watcher == null);
        const allocator = story.region.allocator();
        const place = story.place;
        const path = try std.mem.concat(allocator, u8, &.{ place.root, place.script orelse "" });
        defer allocator.free(path);
        const found = host.place_of(path) orelse return error.FileNotFound;
        const options = story.watch_options;
        story.watcher = try .init(allocator, host.io, found.dir, found.path, options);
    }

    /// Looks whether files changed on the disk, `when` saying whether to wait until they are
    /// quiet. When they can't be read, it says why, once, and the story goes on with the files
    /// it has.
    pub fn watch(
        story: *OpenStory,
        host: *const Host,
        now: Timestamp,
        when: When,
    ) ?kreate.WatcherError {
        const last = story.watch_failure;
        story.watch_failure = null;
        story.watch_files(host, now, when) catch |failure| {
            story.watch_failure = failure;
            if (last != null and last.? == failure) return null;
            // The next link says that they are too much.
            if (failure == error.OutOfMemory) story.changed_at = now;
            return failure;
        };
        // Until it is tried again, it still fails.
        if (story.watcher == null) story.watch_failure = last;
        return null;
    }

    /// Says that files of the story may have changed on the disk: they are looked at next.
    pub fn look_again(story: *OpenStory, now: Timestamp) void {
        if (story.watcher) |*watcher| watcher.notice() else story.watch_at = now;
    }

    /// Whether there may be something to see: with `look_again`, only what it said.
    pub fn is_noticed(story: *const OpenStory) bool {
        return if (story.watcher) |*watcher| watcher.is_noticed else true;
    }

    fn watch_files(
        story: *OpenStory,
        host: *const Host,
        now: Timestamp,
        when: When,
    ) kreate.WatcherError!void {
        if (story.watcher) |*watcher| {
            const polled = switch (when) {
                .once_quiet => watcher.poll_at(now),
                .now => watcher.refresh(now),
            };
            if (polled) |change| {
                if (change != null) story.changed_at = now;
                return;
            } else |failure| if (failure != error.OutOfMemory) return failure;
            // It reads the files beside those it has. Without those there may be room.
            watcher.deinit();
            story.watcher = null;
            story.watch_at = now;
            story.forget_all();
        }
        if (when == .once_quiet and story.watch_at.nanoseconds > now.nanoseconds) return;
        const rescan: std.Io.Duration = .fromMilliseconds(story.watch_options.rescan_ms);
        story.watch_at = now.addDuration(rescan);
        try story.start_watch(host);
        story.changed_at = now;
    }

    /// The files on the disk, as they were read last.
    pub fn disk_files(story: *const OpenStory) []const Entry {
        const watcher = if (story.watcher) |*watcher| watcher else return &.{};
        return watcher.files();
    }

    /// Reads a changed script, and keeps its image for the next link; its diagnostics go to
    /// `sink`.
    pub fn read_script(
        story: *OpenStory,
        scratch: *const Scratch,
        entry: Entry,
        sink: *Sink,
    ) void {
        assert(story_files.kind_of(entry.path) == .script);
        if (story.kept_image(entry) != null) return;
        // A folder's rules are the stricter ones, so an image kept by them fits any story.
        const shape: story_files.Shape = if (story.place.script == null) .folder else .single_file;
        const image = story_import.import_script(entry, shape, sink, scratch.build, scratch.image);
        story.keep(entry, image orelse return);
    }

    fn kept_image(story: *const OpenStory, entry: Entry) ?Image {
        const kept = story.units.getPtr(entry.path) orelse return null;
        return if (kept.is_of(entry.bytes)) kept.image else null;
    }

    /// Keeps the image of a script. Without the room for it, the next link builds it again.
    fn keep(story: *OpenStory, entry: Entry, image: Image) void {
        assert(image.len > 0);
        story.forget(entry.path);
        const allocator = story.region.allocator();
        const alignment = comptime std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
        const copy = allocator.alignedAlloc(u8, alignment, image.len) catch return;
        @memcpy(copy, image);
        const path = allocator.dupe(u8, entry.path) catch return allocator.free(copy);
        story.units.putNoClobber(allocator, path, .{
            .source_len = entry.bytes.len,
            .source_hash = std.hash.Wyhash.hash(0, entry.bytes),
            .image = copy,
        }) catch {
            allocator.free(copy);
            allocator.free(path);
        };
    }

    fn forget(story: *OpenStory, path: []const u8) void {
        const removed = story.units.fetchRemove(path) orelse return;
        const allocator = story.region.allocator();
        allocator.free(removed.value.image);
        allocator.free(removed.key);
    }

    fn forget_all(story: *OpenStory) void {
        const allocator = story.region.allocator();
        var units = story.units.iterator();
        while (units.next()) |unit| {
            allocator.free(unit.value_ptr.image);
            allocator.free(unit.key_ptr.*);
        }
        story.units.clearAndFree(allocator);
        assert(story.units.count() == 0);
    }

    /// Links the story from `entries`, in `scratch.entries` or elsewhere. The result stands
    /// until the next call, or as long as it is the last that worked. No other link has its
    /// `number`.
    pub fn relink(
        story: *OpenStory,
        scratch: *const Scratch,
        entries: []const Entry,
        number: u64,
    ) Error!*const Link {
        story.last = null;
        if (story.watch_failure) |failure| if (failure == error.OutOfMemory) {
            // What the files on the disk need isn't known: more than there is.
            story.needed_bytes = story.links.len + 1;
            story.linked = null;
            return error.StoryTooBig;
        };
        const kept = story.kept_images(scratch, entries);
        const link = story.make_link(scratch, entries, kept, number) catch again: {
            // With the last one's memory there may be room: then only the new one stands.
            if (story.linked == null) return error.StoryTooBig;
            story.linked = null;
            break :again try story.make_link(scratch, entries, kept, number);
        };
        if (link.worked()) story.linked = link;
        story.last = link;
        story.drop_units(entries);
        return link;
    }

    /// Links the story from `entries`, which are the last link's with an edit that the editor
    /// may make, beside that link, which worked and still stands. The result stands until the
    /// next call.
    pub fn try_link(
        story: *OpenStory,
        scratch: *const Scratch,
        entries: []const Entry,
        number: u64,
    ) Error!*const Link {
        assert(story.last != null and story.last == story.linked);
        assert(entries.len == story.last.?.entries.len);
        const kept = story.kept_images(scratch, entries);
        return story.make_link(scratch, entries, kept, number);
    }

    /// The images of the scripts, built where they aren't kept: before the link, as one that
    /// builds them makes room for the longest there may be.
    fn kept_images(
        story: *OpenStory,
        scratch: *const Scratch,
        entries: []const Entry,
    ) []const ?Image {
        assert(entries.len > 0 and entries.len <= entries_max);
        for (entries) |entry| {
            if (story_files.kind_of(entry.path) != .script) continue;
            // The link gives the diagnostics again.
            var sink: Sink = .init(scratch.diagnostics);
            story.read_script(scratch, entry, &sink);
        }
        const kept = scratch.kept[0..entries.len];
        for (kept, entries) |*image, entry| image.* = story.kept_image(entry);
        return kept;
    }

    /// The larger part of the links' memory that the last link leaves free: where it starts,
    /// and its bytes.
    fn free_links(story: *OpenStory) struct { u64, Block } {
        const linked = story.linked orelse return .{ 0, story.links };
        assert(linked.start <= linked.end and linked.end <= story.links.len);
        const end = std.mem.alignForward(u64, linked.end, memory_carver.alignment_max);
        if (end >= story.links.len or linked.start >= story.links.len - end) {
            return .{ 0, story.links[0..@intCast(linked.start)] };
        }
        return .{ end, @alignCast(story.links[@intCast(end)..]) };
    }

    fn make_link(
        story: *OpenStory,
        scratch: *const Scratch,
        entries: []const Entry,
        kept: []const ?Image,
        number: u64,
    ) Error!*const Link {
        const start, const memory = story.free_links();
        var counter: Carver = .counting_only;
        _ = counter.take(Link, 1);
        _ = counter.take(Entry, entries.len);
        for (entries) |entry| _ = counter.take(u8, entry.path.len + entry.bytes.len);
        _ = counter.take_aligned_bytes(story_import.memory_bytes_kept(entries, kept));
        story.needed_bytes = counter.used;
        if (counter.used > memory.len) return error.StoryTooBig;
        var carver: Carver = .init(memory);
        const link = &carver.take(Link, 1)[0];
        const copies = carver.take(Entry, entries.len);
        for (copies, entries) |*copy, entry| copy.* = copy_entry(&carver, entry);
        const import_bytes = story_import.memory_bytes_kept(copies, kept);
        link.* = .{
            .entries = copies,
            .imported = story_import.import_kept(
                copies,
                kept,
                carver.take_aligned_bytes(import_bytes),
                scratch.build,
            ),
            .linking = null,
            .number = number,
            .start = start,
            .end = undefined,
        };
        if (!link.imported.failed()) {
            var rest = carver.rest();
            const link_bytes = story_link.memory_bytes(&link.imported);
            story.needed_bytes = memory.len - rest.memory.len + link_bytes;
            if (link_bytes > rest.memory.len) return error.StoryTooBig;
            link.linking = story_link.link(&link.imported, rest.take_aligned_bytes(link_bytes));
            carver.used = memory.len - rest.memory.len + rest.used;
        }
        link.end = start + carver.used;
        assert(link.end <= story.links.len);
        return link;
    }

    fn copy_entry(carver: *Carver, entry: Entry) Entry {
        const copy = carver.take(u8, entry.path.len + entry.bytes.len);
        @memcpy(copy[0..entry.path.len], entry.path);
        @memcpy(copy[entry.path.len..], entry.bytes);
        return .{ .path = copy[0..entry.path.len], .bytes = copy[entry.path.len..] };
    }

    /// Drops the images of files that are gone.
    fn drop_units(story: *OpenStory, entries: []const Entry) void {
        // Each turn but the last drops one.
        for (0..story.units.count() + 1) |_| {
            story.forget(path_without_file(story.units.keyIterator(), entries) orelse return);
        }
        unreachable;
    }

    /// A file that has diagnostics in the editor and is none of `entries`.
    pub fn published_without_file(story: *const OpenStory, entries: []const Entry) ?[]const u8 {
        return path_without_file(story.published.keyIterator(), entries);
    }

    /// Notes that the editor has diagnostics of the file at `path`.
    pub fn note_published(
        story: *OpenStory,
        path: []const u8,
        uri: []const u8,
        has_own: bool,
    ) std.mem.Allocator.Error!void {
        if (story.published.getPtr(path)) |published| {
            assert(std.mem.eql(u8, published.uri, uri));
            published.has_own = has_own;
            return;
        }
        const allocator = story.region.allocator();
        const path_copy = try allocator.dupe(u8, path);
        errdefer allocator.free(path_copy);
        const uri_copy = try allocator.dupe(u8, uri);
        errdefer allocator.free(uri_copy);
        const published: Published = .{ .uri = uri_copy, .has_own = has_own };
        try story.published.putNoClobber(allocator, path_copy, published);
    }

    pub fn forget_published(story: *OpenStory, path: []const u8) void {
        const removed = story.published.fetchRemove(path) orelse unreachable;
        const allocator = story.region.allocator();
        allocator.free(removed.value.uri);
        allocator.free(removed.key);
    }
};

/// The first of a table's paths that none of `entries` has.
fn path_without_file(paths: anytype, entries: []const Entry) ?[]const u8 {
    var left = paths;
    while (left.next()) |path| {
        for (entries) |entry| {
            if (std.mem.eql(u8, entry.path, path.*)) break;
        } else return path.*;
    }
    return null;
}
