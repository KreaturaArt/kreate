//! fizzy's text editor, as the plugin asks it by its commands: where the person is, the text of
//! an open file, and a file's new text as one step that can be undone.

const std = @import("std");
const assert = std.debug.assert;
const sdk = @import("fizzy_sdk");
const snippets = @import("snippets.zig");
const Place = @import("jumps.zig").Place;

const Allocator = std.mem.Allocator;

/// What `text.read` answers, of which the caret counts from 1.
const Read = struct {
    path: []const u8,
    caret: struct { line: u32, column: u32 },
};

/// Where the caret is in the text file that the person sees, or null where that is none.
pub fn caret(arena: Allocator) ?Place {
    // One line of the text comes along, which is as little as there can be.
    const outcome = sdk.host().callCommand("text.read", ".{ .to_line = 1 }", arena);
    const result = switch (outcome) {
        .ok => |result| result orelse return null,
        .unknown, .disabled, .bad_args, .failed => return null,
    };
    const source = arena.dupeSentinel(u8, result, 0) catch return null;
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const read = std.zon.parse.fromSlice(Read, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    }) catch return null;
    if (read.caret.line == 0 or read.caret.column == 0) return null;
    return .{ .path = read.path, .line = read.caret.line - 1, .column = read.caret.column - 1 };
}

/// The text of an open file, with what isn't saved yet.
pub fn text_of(path: []const u8, arena: Allocator) ?[]const u8 {
    const document = sdk.host().docFromPath(path) orelse return null;
    return document.owner.documentBytes(document, path, arena) catch null;
}

/// Makes `text` the text of the open file at `path`. The caret stays on its line, where fizzy
/// would put it behind the last change.
pub fn write(path: []const u8, text: []const u8, arena: Allocator) bool {
    const here = caret(arena);
    if (!call("text.write", .{ .text = text, .path = path }, arena)) return false;
    const place = here orelse return true;
    if (!std.mem.eql(u8, place.path, path)) return true;
    // The text is written, wherever the caret is.
    _ = call("text.goToLine", .{
        .line = place.line + 1,
        .column = place.column + 1,
        .path = path,
    }, arena);
    return true;
}

/// Puts `text` at `place`, as one step, with the caret behind it.
pub fn insert(place: *const Place, text: []const u8, arena: Allocator) bool {
    assert(text.len > 0);
    return call("text.insert", .{
        .text = text,
        .line = place.line + 1,
        .column = place.column + 1,
        .path = place.path,
    }, arena);
}

/// Puts the lines `text` where the caret is, or below its line if that has something on it, or
/// says why not.
pub fn insert_snippet(text: []const u8, arena: Allocator) ?[]const u8 {
    const here = caret(arena) orelse return "No text is open.";
    const whole = text_of(here.path, arena) orelse return "No text is open.";
    const offset = offset_of(whole, here.line, here.column);
    const found = snippets.insertion(arena, whole, offset, text) catch
        return "There is no memory for it.";
    const place = place_of(here.path, whole, found.offset);
    return if (insert(&place, found.text, arena)) null else "The text can't be changed.";
}

fn call(command: []const u8, args: anytype, arena: Allocator) bool {
    var written: std.Io.Writer.Allocating = .init(arena);
    std.zon.stringify.serialize(args, .{}, &written.writer) catch return false;
    return sdk.host().callCommand(command, written.written(), arena) == .ok;
}

/// The byte offset of a line and a column in `text`, both from 0, or the nearest there is.
pub fn offset_of(text: []const u8, line: u32, column: u32) usize {
    var start: usize = 0;
    for (0..line) |_| {
        const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse break;
        start = end + 1;
    }
    const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
    assert(start <= end);
    return @min(start + column, end);
}

/// The line and the column of a byte in `text`, as `offset_of` takes them.
pub fn place_of(path: []const u8, text: []const u8, offset: usize) Place {
    assert(offset <= text.len);
    const before = text[0..offset];
    const start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |end| end + 1 else 0;
    return .{
        .path = path,
        .line = @intCast(std.mem.countScalar(u8, before, '\n')),
        .column = @intCast(offset - start),
    };
}

test "places in a text" {
    const text = "one\n\n  two";
    for (0..text.len + 1) |offset| {
        const place = place_of("a.krt", text, offset);
        try std.testing.expectEqual(offset, offset_of(text, place.line, place.column));
    }
    try std.testing.expectEqual(3, offset_of(text, 0, 9));
    try std.testing.expectEqual(text.len, offset_of(text, 9, 9));
}
