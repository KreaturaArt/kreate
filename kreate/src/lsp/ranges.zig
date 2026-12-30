//! From kreate's places in a text to the editor's: a line and a column from 1, in code points,
//! to a line and a column from 0, in what the editor counts; and how far what stands at a place
//! goes. Any bytes will do, as a file on the disk need not be UTF-8.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const lsp = @import("lsp");

const Encoding = lsp.offsets.Encoding;
const Place = core.source_place.Place;
const Position = lsp.types.Position;
const Range = lsp.types.Range;

/// The bytes from `start` to `end` of a text.
pub const Span = struct { start: u32, end: u32 };

/// The byte at `place` in `text`, or the last one there is before it: the place may be from
/// an older text.
pub fn offset_of(text: []const u8, place: Place) u32 {
    assert(place.line >= 1 and place.column >= 1);
    const start = line_start(text, place.line - 1) orelse return @intCast(text.len);
    const line = line_at(text, start);
    // As `source_place.place_of` counts, bytes when they aren't UTF-8.
    const is_text = std.unicode.utf8ValidateSlice(line);
    var offset: u32 = 0;
    for (1..place.column) |_| {
        if (offset == line.len) break;
        const length = std.unicode.utf8ByteSequenceLength(line[offset]) catch 1;
        offset += if (is_text) length else 1;
    }
    assert(offset <= line.len);
    return start + offset;
}

/// Where line `number`, from 0, starts.
fn line_start(text: []const u8, number: u32) ?u32 {
    var start: usize = 0;
    for (0..number) |_| {
        start = 1 + (std.mem.indexOfScalarPos(u8, text, start, '\n') orelse return null);
    }
    return @intCast(start);
}

/// The line that starts at `start`, without its end.
fn line_at(text: []const u8, start: u32) []const u8 {
    const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
    const line = text[start..end];
    return if (std.mem.endsWith(u8, line, "\r")) line[0 .. line.len - 1] else line;
}

/// The editor's position of byte `offset`.
pub fn position_of(text: []const u8, offset: u32, encoding: Encoding) Position {
    assert(offset <= text.len);
    const before = text[0..offset];
    const start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |at| at + 1 else 0;
    return .{
        .line = @intCast(std.mem.count(u8, before[0..start], "\n")),
        .character = units_of(before[start..], encoding),
    };
}

fn units_of(bytes: []const u8, encoding: Encoding) u32 {
    if (encoding == .@"utf-8") return @intCast(bytes.len);
    var units: u32 = 0;
    for (bytes) |byte| {
        const is_start = byte & 0xc0 != 0x80;
        // A code point of four bytes is a surrogate pair in UTF-16.
        const is_pair = byte >= 0xf0 and encoding == .@"utf-16";
        units += @as(u32, @intFromBool(is_start)) + @intFromBool(is_pair);
    }
    // More than its bytes only for what isn't UTF-8, where any count will do.
    return @min(units, @as(u32, @intCast(bytes.len)));
}

/// The byte at the editor's `position`, or the last of its line, or of the text.
pub fn offset_at(text: []const u8, position: Position, encoding: Encoding) u32 {
    const start = line_start(text, position.line) orelse return @intCast(text.len);
    const line = line_at(text, start);
    var low: u32 = 0;
    // The first byte that has as many units before it, at the start of a code point.
    while (low < line.len and units_of(line[0..low], encoding) < position.character) low += 1;
    while (low < line.len and line[low] & 0xc0 == 0x80) low += 1;
    return start + low;
}

pub fn range_of(text: []const u8, span: Span, encoding: Encoding) Range {
    assert(span.start <= span.end);
    return .{
        .start = position_of(text, span.start, encoding),
        .end = position_of(text, span.end, encoding),
    };
}

/// What stands at byte `offset`, as a mark under it wants it: a string with its quotes, a word
/// or a path with the sign before it, a comment, or one character; nothing at a line's end.
pub fn span_at(text: []const u8, offset: u32) Span {
    assert(offset <= text.len);
    const line_end = std.mem.indexOfScalarPos(u8, text, offset, '\n') orelse text.len;
    const rest = std.mem.trimEnd(u8, text[offset..line_end], " \t\r");
    return .{ .start = offset, .end = offset + length_of(rest) };
}

fn length_of(rest: []const u8) u32 {
    if (rest.len == 0) return 0;
    if (rest[0] == '"') return string_length(rest);
    if (std.mem.startsWith(u8, rest, "//")) return @intCast(rest.len);
    var end: u32 = 0;
    // `.item`, `@builtin`, `#tag`, `$root`, `@"quoted"`.
    if (std.mem.indexOfScalar(u8, ".@#$", rest[0]) != null) end = 1;
    if (end < rest.len and rest[end] == '"') return end + string_length(rest[end..]);
    while (end < rest.len) {
        const is_word = is_word_byte(rest[end]);
        const is_step = rest[end] == '.' and end + 1 < rest.len and is_word_byte(rest[end + 1]);
        if (!is_word and !(is_step and end > 0)) break;
        end += 1;
    }
    if (end > 0) return end;
    const length = std.unicode.utf8ByteSequenceLength(rest[0]) catch 1;
    return @intCast(@min(length, rest.len));
}

fn string_length(rest: []const u8) u32 {
    assert(rest[0] == '"');
    var end: u32 = 1;
    while (end < rest.len) : (end += 1) {
        if (rest[end] == '"') return end + 1;
        // The byte after it is the string's, whatever it is.
        if (rest[end] == '\\' and end + 1 < rest.len) end += 1;
    }
    return @intCast(rest.len);
}

pub fn is_word_byte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_' or byte >= 0x80;
}

test "a place gives its byte and the editor's position, and back" {
    const text = "ab\né𝄞x\n\r\nlast";
    // The place's line and column, its byte, and the editor's column in bytes and in units.
    const cases = [_][5]u32{
        .{ 1, 1, 0, 0, 0 }, .{ 2, 2, 5, 2, 1 }, .{ 2, 3, 9, 6, 3 }, .{ 4, 5, 17, 4, 4 },
    };
    for (cases) |case| {
        const line, const column, const offset, const bytes, const units = case;
        const place: Place = .{ .line = line, .column = column };
        const in_bytes: Position = .{ .line = line - 1, .character = bytes };
        const in_units: Position = .{ .line = line - 1, .character = units };
        try std.testing.expectEqual(offset, offset_of(text, place));
        try std.testing.expectEqual(place, core.source_place.place_of(text, offset));
        try std.testing.expectEqual(in_bytes, position_of(text, offset, .@"utf-8"));
        try std.testing.expectEqual(in_units, position_of(text, offset, .@"utf-16"));
        try std.testing.expectEqual(offset, offset_at(text, in_bytes, .@"utf-8"));
        try std.testing.expectEqual(offset, offset_at(text, in_units, .@"utf-16"));
    }
    // Past a line's end, past the text, and where the bytes are no UTF-8.
    try std.testing.expectEqual(2, offset_of(text, .{ .line = 1, .column = 9 }));
    try std.testing.expectEqual(11, offset_of(text, .{ .line = 3, .column = 2 }));
    try std.testing.expectEqual(17, offset_of(text, .{ .line = 9, .column = 1 }));
    try std.testing.expectEqual(17, offset_at(text, .{ .line = 9, .character = 1 }, .@"utf-8"));
    try std.testing.expectEqual(2, offset_at(text, .{ .line = 0, .character = 7 }, .@"utf-16"));
    try std.testing.expectEqual(2, offset_of("\xff\xe2b", .{ .line = 1, .column = 3 }));
    _ = position_of("\xff\xf0", 2, .@"utf-16");
}

test "a mark goes under a word, a path or a string" {
    const cases = [_][2][]const u8{
        .{ "fair.booth again", "fair.booth" },       .{ "fair. x", "fair" },
        .{ "\"a \\\" b\" c", "\"a \\\" b\"" },       .{ "\"open", "\"open" },
        .{ ".moth,", ".moth" },                      .{ "@times(x)", "@times" },
        .{ "@\"bark\": x", "@\"bark\"" },            .{ "(x", "(" },
        .{ "über-", "über" },
        .{ "/// kreate: x \r\ny", "/// kreate: x" }, .{ "  \nx", "" },
        .{ "12.5 x", "12.5" },                       .{ ". x", "." },
        .{ "", "" },
    };
    for (cases) |case| {
        const text, const expected = case;
        const span = span_at(text, 0);
        try std.testing.expectEqualStrings(expected, text[span.start..span.end]);
    }
}
