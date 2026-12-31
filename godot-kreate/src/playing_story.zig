//! The story that the director plays: its files, the link of them, and the state, each in memory of
//! its own. Memory is taken when a story is loaded and at no other time.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate = @import("kreate");
const Cast = @import("cast.zig").Cast;
const story_folder = @import("story_folder.zig");
const Translations = @import("translations.zig").Translations;

const alignment: std.mem.Alignment = .fromByteUnits(kreate.alignment_max);
const Block = []align(kreate.alignment_max) u8;

/// How many times a link is tried with more memory: it asks for the import's first, then for
/// all.
const link_tries_max = 4;

pub const Error = story_folder.Error || kreate.run.Error || error{
    /// The story has errors, which the writer was given.
    NotLinked,
};

pub const PlayingStory = struct {
    allocator: Allocator,
    /// The files' paths and bytes, which the linked story reads.
    arena: std.heap.ArenaAllocator,
    files: []const kreate.File = &.{},
    link_memory: Block = &.{},
    story_memory: Block = &.{},
    linking: kreate.Linking = undefined,
    story: kreate.Story = undefined,
    translations: Translations,
    cast: Cast = .{},

    /// Where a story's files come from.
    pub const Source = union(enum) {
        /// A folder of the project.
        folder: []const u8,
        /// Files that someone else holds: the story keeps a copy.
        files: []const kreate.File,
    };

    /// Links the story of `source` and starts its state, bound to `host`. `errors` takes the
    /// story's errors, a line each. On an error nothing is held.
    pub fn init(
        playing: *PlayingStory,
        allocator: Allocator,
        source: Source,
        host: kreate.Host,
        errors: *std.Io.Writer,
    ) Error!void {
        try playing.prepare(allocator, source, errors);
        errdefer playing.deinit();
        const linked = playing.linking.linked.?;
        const story_bytes = kreate.Story.memory_bytes(linked);
        playing.story_memory = try allocator.alignedAlloc(u8, alignment, @intCast(story_bytes));
        playing.story = try .init(linked, playing.story_memory, host);
    }

    /// Links the story of `source`, and gives it no state yet.
    pub fn prepare(
        playing: *PlayingStory,
        allocator: Allocator,
        source: Source,
        errors: *std.Io.Writer,
    ) Error!void {
        playing.* = .{
            .allocator = allocator,
            .arena = .init(allocator),
            .translations = .init(allocator),
        };
        errdefer playing.deinit();
        const files = switch (source) {
            .folder => |root| try story_folder.read(playing.arena.allocator(), root),
            .files => |files| try copy_files(playing.arena.allocator(), files),
        };
        playing.files = files;
        try playing.link(files);
        if (playing.linking.linked == null) {
            playing.linking.write_diagnostics(errors) catch {};
            return error.NotLinked;
        }
        try playing.translations.ready(files, &playing.linking);
        playing.cast = try .of(playing.arena.allocator(), files);
    }

    /// Takes over the state of `before`, a story that plays, between two of its steps (spec
    /// §8.11). `dropped` takes the first of what this one has no place for. `before` has no story
    /// then, and is to be let go; on an error it plays on as it was.
    pub fn take_over(
        playing: *PlayingStory,
        before: *PlayingStory,
        dropped: []kreate.Story.Dropped,
    ) (Allocator.Error || kreate.Story.ReloadError)!kreate.Story.Reloaded {
        assert(playing.story_memory.len == 0);
        const linked = playing.linking.linked.?;
        const size: usize = @intCast(try before.story.reload_memory_bytes(linked));
        const memory = try playing.allocator.alignedAlloc(u8, alignment, size);
        errdefer playing.allocator.free(memory);
        const reloaded = try before.story.reload(linked, memory, dropped);
        playing.story_memory = memory;
        playing.story = before.story;
        before.story = undefined;
        return reloaded;
    }

    pub fn deinit(playing: *PlayingStory) void {
        playing.translations.deinit();
        playing.allocator.free(playing.story_memory);
        playing.allocator.free(playing.link_memory);
        playing.arena.deinit();
        playing.* = undefined;
    }

    /// Whether it was linked from these `files`, in whatever order.
    pub fn is_of(playing: *const PlayingStory, files: []const kreate.File) bool {
        if (files.len != playing.files.len) return false;
        for (files) |file| {
            for (playing.files) |own| {
                if (!std.mem.eql(u8, own.path, file.path)) continue;
                if (!std.mem.eql(u8, own.bytes, file.bytes)) return false;
                break;
            } else return false;
        }
        return true;
    }

    fn copy_files(arena: Allocator, files: []const kreate.File) Allocator.Error![]kreate.File {
        const copies = try arena.alloc(kreate.File, files.len);
        for (copies, files) |*copy, file| copy.* = .{
            .path = try arena.dupe(u8, file.path),
            .bytes = try arena.dupe(u8, file.bytes),
        };
        return copies;
    }

    fn link(playing: *PlayingStory, files: []const kreate.File) Allocator.Error!void {
        assert(playing.link_memory.len == 0);
        var bytes: u64 = kreate.link_memory_bytes_before_link(files);
        for (0..link_tries_max) |_| {
            const size: usize = @intCast(bytes);
            playing.link_memory = try playing.allocator.alignedAlloc(u8, alignment, size);
            var needed: u64 = 0;
            playing.linking = kreate.link(files, playing.link_memory, &needed) catch {
                playing.allocator.free(playing.link_memory);
                playing.link_memory = &.{};
                assert(needed > bytes);
                bytes = needed;
                continue;
            };
            return;
        }
        // A link says at once what the import left it to need.
        unreachable;
    }
};
