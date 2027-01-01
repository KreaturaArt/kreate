//! What the player (player.zig) plays: a link of the story's files that is its own, as the
//! language server writes over its links, and a take, which is a fresh story of a link with the
//! console that plays it. Each has an arena, freed once another takes its place, so a session
//! of any length takes no more memory than two stories.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const cli = @import("kreate_cli");
const facts_module = @import("facts.zig");

const Allocator = std.mem.Allocator;
const Arena = std.heap.ArenaAllocator;
const Console = kreate.console.Console;
const File = kreate.File;
const Story = kreate.Story;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

pub const Error = error{
    OutOfMemory,
    /// The story can't begin: a starting value fails, which data can make one do.
    StoryBroken,
};

pub const Link = struct {
    arena: Arena,
    linking: kreate.Linking,
    /// Another one for each link.
    number: u64,
    /// What a story of it holds.
    facts: []const facts_module.Known,
    /// Of each of the linked story's files.
    texts: []const Text,
    /// The languages' packs, made once they are asked for from the files on the disk.
    shelf: cli.PackShelf,
    context: cli.Context,
    /// What the shelf says of them.
    said: std.Io.Writer.Allocating,

    /// Links copies of `files`, which link, of the story at `path`: a folder or a script.
    pub fn link_files(
        io: std.Io,
        path: []const u8,
        files: []const File,
        number: u64,
    ) Error!*Link {
        assert(files.len > 0);
        const pages = std.heap.page_allocator;
        const link = try pages.create(Link);
        link.arena = .init(pages);
        errdefer link.close();
        link.said = .init(std.heap.smp_allocator);
        const arena = link.arena.allocator();
        const copies = try arena.alloc(File, files.len);
        for (copies, files) |*copy, file| copy.* = .{
            .path = try arena.dupe(u8, file.path),
            .bytes = try arena.dupe(u8, file.bytes),
        };
        link.linking = try link_copies(arena, copies);
        const linked = link.linking.linked orelse return error.StoryBroken;
        link.number = number;
        link.facts = try facts_module.list(arena, &link.linking);
        const texts = try arena.alloc(Text, linked.files.len);
        for (texts, linked.files) |*text, file| {
            text.* = .{ .bytes = bytes_of(copies, file.path), .starts = &.{} };
            if (file.kind == .script) text.starts = try line_starts(arena, text.bytes);
        }
        link.texts = texts;
        link.context = .{
            .io = io,
            .arena = arena,
            .gpa = std.heap.smp_allocator,
            .cwd = .cwd(),
            .out = &link.said.writer,
            .err = &link.said.writer,
        };
        link.shelf = try .init(&link.context, try arena.dupe(u8, path), &link.linking);
        return link;
    }

    pub fn close(link: *Link) void {
        link.said.deinit();
        var arena = link.arena;
        arena.deinit();
        std.heap.page_allocator.destroy(link);
    }

    /// The story's path of a place's file, and the place as fizzy has it: the line and its
    /// byte, both from 0.
    pub fn spot_of(link: *const Link, place: kreate.page.Place) Spot {
        const text = &link.texts[place.file];
        assert(place.line >= 1 and place.column >= 1);
        const path = link.linking.linked.?.files[place.file].path;
        return .{ .path = path, .line = place.line - 1, .column = text.byte_of(place) };
    }
};

pub const Spot = struct { path: []const u8, line: u32, column: u32 };

const Text = struct {
    bytes: []const u8,
    /// Where each line starts, in a script.
    starts: []const u32,

    /// The byte of a place in its line.
    fn byte_of(text: *const Text, place: kreate.page.Place) u32 {
        if (place.line > text.starts.len) return 0;
        const line = text.bytes[text.starts[place.line - 1]..];
        return byte_of_column(line, place.column);
    }
};

/// The byte at which the code point `column` of `line` stands, from 1, or the line's end.
pub fn byte_of_column(line: []const u8, column: u32) u32 {
    assert(column >= 1);
    var byte: u32 = 0;
    for (1..column) |_| {
        if (byte >= line.len or line[byte] == '\n') break;
        // A script is UTF-8, or else it has no places.
        byte += std.unicode.utf8ByteSequenceLength(line[byte]) catch 1;
    }
    return @min(byte, @as(u32, @intCast(line.len)));
}

fn bytes_of(files: []const File, path: []const u8) []const u8 {
    for (files) |file| {
        if (std.mem.eql(u8, file.path, path)) return file.bytes;
    }
    unreachable;
}

fn line_starts(arena: Allocator, text: []const u8) Error![]const u32 {
    const starts = try arena.alloc(u32, std.mem.count(u8, text, "\n") + 1);
    starts[0] = 0;
    var count: u32 = 1;
    for (text, 0..) |byte, index| {
        if (byte != '\n') continue;
        starts[count] = @intCast(index + 1);
        count += 1;
    }
    assert(count == starts.len);
    return starts;
}

fn link_copies(arena: Allocator, files: []const File) Error!kreate.Linking {
    var needed: u64 = kreate.link_memory_bytes_before_link(files);
    // The first try sizes the link's own memory, the second links.
    for (0..2) |_| {
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        return kreate.link(files, memory, &needed) catch |failure| switch (failure) {
            error.MemoryTooSmall => continue,
        };
    }
    unreachable;
}

/// What a take needs beside its link.
pub const Setting = struct {
    io: std.Io,
    /// The story's folder or script, absolute.
    path: []const u8,
    session: *kreate.session.Session,
    page: *kreate.page.Page,
    follower: kreate.console.Follower,
    out: *std.Io.Writer,
};

pub const Take = struct {
    arena: Arena,
    console: *Console,
    changes: facts_module.Changes,

    /// A fresh story of `link`, which outlives it.
    pub fn set_up(link: *Link, setting: *const Setting) Error!*Take {
        const pages = std.heap.page_allocator;
        const take = try pages.create(Take);
        take.arena = .init(pages);
        errdefer take.strike();
        const arena = take.arena.allocator();
        const linked = link.linking.linked.?;
        const story_bytes: usize = @intCast(Story.memory_bytes(linked));
        const story = try arena.create(Story);
        const console = try arena.create(Console);
        console.init(.{
            .story = story,
            .fields = try kreate.krtest_check.fields_of(arena, &link.linking),
            .folder = .of(setting.io, .cwd(), setting.path, arena),
            // A save holds less than the story's memory.
            .saved = try arena.alloc(u8, story_bytes),
            .packs = link.shelf.source(),
            .linking = link.linking,
            .session = setting.session,
            .page = setting.page,
            .follower = setting.follower,
            .out = setting.out,
        });
        const memory = try arena.alignedAlloc(u8, alignment, story_bytes);
        story.* = Story.init(linked, memory, console.runner.host()) catch
            return error.StoryBroken;
        console.attach();
        take.console = console;
        take.changes = try .init(arena, link.facts.len);
        return take;
    }

    pub fn strike(take: *Take) void {
        var arena = take.arena;
        arena.deinit();
        std.heap.page_allocator.destroy(take);
    }

    pub fn story_of(take: *const Take) *const Story {
        return take.console.runner.story;
    }
};

test "a column in code points is a byte of its line" {
    const cases = [_]struct { u32, u32 }{ .{ 1, 0 }, .{ 2, 2 }, .{ 3, 3 }, .{ 4, 4 }, .{ 9, 4 } };
    for (cases) |case| {
        try std.testing.expectEqual(case[1], byte_of_column("äbc\nd", case[0]));
    }
    try std.testing.expectEqual(0, byte_of_column("", 3));
}
