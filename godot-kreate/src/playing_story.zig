//! The story that the director plays: its files and the link of them, or the bundle of an exported
//! game, and the state, each in memory of its own. Memory is taken when a story is loaded and at no
//! other time.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const Cast = @import("cast.zig").Cast;
const story_folder = @import("story_folder.zig");
const Translations = @import("translations.zig").Translations;
const variants = @import("variants.zig");

const FileAccess = godot.class.FileAccess;

const alignment: std.mem.Alignment = .fromByteUnits(kreate.alignment_max);
const Block = []align(kreate.alignment_max) u8;

/// How many times a link is tried with more memory: it asks for the import's first, then for
/// all.
const link_tries_max = 4;

pub const Error = story_folder.Error || kreate.run.Error || kreate.BundleFault || error{
    /// The story has errors, which the writer was given.
    NotLinked,
    /// An exported game has no bundle where its story should be.
    NoBundle,
};

pub const PlayingStory = struct {
    allocator: Allocator,
    /// The files' paths and bytes, or the bundle's, which the linked story reads.
    arena: std.heap.ArenaAllocator,
    files: []const kreate.File = &.{},
    /// What the link or the bundle's load takes.
    link_memory: Block = &.{},
    story_memory: Block = &.{},
    /// The link of the files, or null for a story that a bundle has.
    linking: ?kreate.Linking = null,
    linked: *const kreate.Linked = undefined,
    story: kreate.Story = undefined,
    translations: Translations,
    cast: Cast = .{},

    /// Where a story's files come from.
    pub const Source = union(enum) {
        /// A folder of the project.
        folder: []const u8,
        /// Files that someone else holds: the story keeps a copy.
        files: []const kreate.File,
        /// The bundle of an exported game, by its path there.
        bundle: []const u8,
    };

    /// Links or loads the story of `source` and starts its state, bound to `host`. `errors` takes
    /// the story's errors, a line each. On an error nothing is held.
    pub fn init(
        playing: *PlayingStory,
        allocator: Allocator,
        source: Source,
        host: kreate.Host,
        errors: *std.Io.Writer,
    ) Error!void {
        try playing.prepare(allocator, source, errors);
        errdefer playing.deinit();
        const story_bytes = kreate.Story.memory_bytes(playing.linked);
        playing.story_memory = try allocator.alignedAlloc(u8, alignment, @intCast(story_bytes));
        playing.story = try .init(playing.linked, playing.story_memory, host);
    }

    /// Links or loads the story of `source`, and gives it no state yet.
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
            .bundle => |path| return playing.load(path),
        };
        playing.files = files;
        try playing.link(files);
        const linking = &playing.linking.?;
        playing.linked = linking.linked orelse {
            linking.write_diagnostics(errors) catch {};
            return error.NotLinked;
        };
        try playing.translations.ready(files, linking);
        playing.cast = try .of(playing.arena.allocator(), files);
    }

    /// Takes the story, its packs and its cast from the bundle at `path`. It comes with the game,
    /// whose files anyone can change, so everything in it is checked.
    fn load(playing: *PlayingStory, path: []const u8) Error!void {
        assert(playing.link_memory.len == 0);
        const arena = playing.arena.allocator();
        const bytes = try read_bundle(arena, path);
        const size = try kreate.Bundle.memory_bytes(bytes, null);
        playing.link_memory = try playing.allocator.alignedAlloc(u8, alignment, @intCast(size));
        const bundle: kreate.Bundle = try .load(bytes, playing.link_memory, null);
        assert(bundle.packs.len == bundle.linked.languages.len -| 1);
        playing.linked = bundle.linked;
        playing.translations.bundled = bundle.packs;
        playing.cast = try .of(arena, bundle.files);
        assert(playing.linking == null);
    }

    fn read_bundle(arena: Allocator, path: []const u8) Error![]const u8 {
        assert(path.len > 0);
        var place = variants.string_of(path);
        defer place.deinit();
        if (!FileAccess.fileExists(place)) return error.NoBundle;
        var bytes = FileAccess.getFileAsBytes(place);
        defer bytes.deinit();
        if (FileAccess.getOpenError() != .ok) return error.Unreadable;
        return arena.dupe(u8, variants.slice_of(&bytes));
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
        const linked = playing.linked;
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
