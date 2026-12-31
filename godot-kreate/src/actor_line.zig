//! The `actor` line that a character needs for a node (spec §4.9, §12.5.2): the change to its file,
//! for the editor to make, and to take back.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate = @import("kreate");
const PlayingStory = @import("playing_story.zig").PlayingStory;

/// The bytes of a handle, at most (spec §13.1).
const handle_bytes_max = 64;

pub const HandleBuffer = [handle_bytes_max]u8;

pub const Change = struct {
    /// The file's place among the story's.
    file: u32,
    before: []const u8,
    after: []const u8,
};

pub const Error = Allocator.Error || error{
    /// The writer has the errors that the story would have.
    NotLinked,
    /// Nothing has that path, or not a character without an actor.
    NotOffstage,
};

/// The handle for a node called `name`: its letters, digits and underscores.
pub fn handle_of(name: []const u8, buffer: *HandleBuffer) []const u8 {
    var length: u32 = 0;
    for (name) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') continue;
        if (length == handle_bytes_max) break;
        buffer[length] = byte;
        length += 1;
    }
    return buffer[0..length];
}

/// The change that gives the character at `path` the line `actor "HANDLE"`, once the story links
/// with it. What it gives is `arena`'s, and the story's for the text before.
pub fn propose(
    arena: Allocator,
    playing: *const PlayingStory,
    path: []const u8,
    handle: []const u8,
    errors: *std.Io.Writer,
) Error!Change {
    assert(handle.len > 0);
    const linked = playing.linking.linked.?;
    const declaration = for (linked.tables.characters) |character| {
        const declaration = character.declaration.to_int();
        const found: kreate.places.Path = .of(&linked.tree, declaration);
        var buffer: [kreate.places.Path.bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        found.write(&linked.tree, &writer) catch unreachable;
        if (!std.mem.eql(u8, writer.buffered(), path)) continue;
        if (character.actor != kreate.state.none) return error.NotOffstage;
        break linked.tree.declarations[declaration];
    } else return error.NotOffstage;
    const file_path = linked.files[declaration.file].path;
    const files = try arena.dupe(kreate.File, playing.files);
    const file = for (files, 0..) |file, index| {
        if (std.mem.eql(u8, file.path, file_path)) break index;
    } else unreachable;
    const before = files[file].bytes;
    files[file].bytes = try with_line(arena, before, declaration.place.line, handle);
    const changed = try arena.create(PlayingStory);
    changed.prepare(arena, .{ .files = files }, errors) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotLinked => return error.NotLinked,
        // The files are here, and nothing runs.
        else => unreachable,
    };
    changed.deinit();
    return .{ .file = @intCast(file), .before = before, .after = files[file].bytes };
}

/// `source` with the actor's line below the name line of the character that `line` begins, and
/// below that one's tags and notes.
fn with_line(
    arena: Allocator,
    source: []const u8,
    line: u32,
    handle: []const u8,
) Allocator.Error![]const u8 {
    assert(line >= 1);
    var number: u32 = 0;
    var start: u32 = 0;
    var end: u32 = 0;
    var indent: []const u8 = "";
    // Each line has a byte at least, but for the last.
    for (0..source.len) |_| {
        if (start >= source.len) break;
        const rest = source[start..];
        const length = if (std.mem.indexOfScalar(u8, rest, '\n')) |at| at + 1 else rest.len;
        number += 1;
        const text = std.mem.trimStart(u8, rest[0..length], " ");
        start += @intCast(length);
        if (number <= line) continue;
        const is_name = text.len > 0 and text[0] == '|';
        const is_comment = std.mem.startsWith(u8, text, "//") and
            !std.mem.startsWith(u8, text, "///");
        const is_blank = std.mem.trim(u8, text, "\r\n").len == 0;
        if (is_blank or is_comment) continue;
        const is_more = text[0] == '#' or std.mem.startsWith(u8, text, "///");
        if (!is_name and !is_more) break;
        if (is_name) indent = rest[0 .. length - text.len];
        end = start;
    }
    // A character that links has a name, and an end after it.
    assert(end > 0 and end < source.len);
    const ending = if (std.mem.endsWith(u8, source[0..end], "\r\n")) "\r\n" else "\n";
    return std.mem.concat(arena, u8, &.{
        source[0..end], indent, "actor \"", handle, "\"", ending, source[end..],
    });
}
