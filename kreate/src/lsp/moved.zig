//! Where something in one text stands in another that was edited from it (spec §11.5.4): the
//! texts an answer is made from are those of the last story that linked, and the editor's may
//! have changed since. What stands before the first difference or after the last is found, and
//! so is a line between them that both have once. Anything else isn't found.

const std = @import("std");
const assert = std.debug.assert;
const ranges = @import("ranges.zig");

const Span = ranges.Span;

/// Where the byte at `offset` of `from` is in `to`. Right where something was put in, it is
/// before that.
pub fn offset_in(from: []const u8, to: []const u8, offset: u32) ?u32 {
    return offset_beside(from, to, offset, .before);
}

/// As `offset_in`, and for `after` it is behind what was put in.
fn offset_beside(
    from: []const u8,
    to: []const u8,
    offset: u32,
    side: enum { before, after },
) ?u32 {
    assert(offset <= from.len);
    const start = std.mem.indexOfDiff(u8, from, to) orelse return offset;
    if (offset < start or (offset == start and side == .before)) return offset;
    const end_length = common_end(from[start..], to[start..]);
    const from_end = from.len - end_length;
    const to_end = to.len - end_length;
    if (offset >= from_end) return @intCast(to_end + (offset - from_end));
    // The lines the difference is in, whole.
    const from_lines = lines_around(from, start, from_end);
    const to_lines = lines_around(to, start, to_end);
    const line = lines_around(from, offset, offset);
    const text = from[line.start..line.end];
    if (only_line(from[from_lines.start..from_lines.end], text) == null) return null;
    const found = only_line(to[to_lines.start..to_lines.end], text) orelse return null;
    return to_lines.start + found + (offset - line.start);
}

/// Where what stands at `span` of `from` is in `to`, if it is the same there and no longer.
pub fn span_in(from: []const u8, to: []const u8, span: Span) ?Span {
    assert(span.start <= span.end and span.end <= from.len);
    const text = from[span.start..span.end];
    for ([_]?u32{
        offset_beside(from, to, span.start, .before),
        offset_beside(from, to, span.start, .after),
    }) |maybe_start| {
        const start = maybe_start orelse continue;
        if (!std.mem.startsWith(u8, to[start..], text)) continue;
        const end: u32 = @intCast(start + text.len);
        // `moth` isn't in `moths`, though its letters are.
        if (goes_on(from, span.end) != goes_on(to, end)) continue;
        return .{ .start = start, .end = end };
    }
    return null;
}

fn goes_on(text: []const u8, offset: u32) bool {
    return offset < text.len and ranges.is_word_byte(text[offset]);
}

/// How many bytes both texts end with.
fn common_end(a: []const u8, b: []const u8) u32 {
    const length_max = @min(a.len, b.len);
    var length: u32 = 0;
    while (length < length_max and a[a.len - 1 - length] == b[b.len - 1 - length]) length += 1;
    return length;
}

/// The lines that `text[start..end]` touches, without the last one's end.
fn lines_around(text: []const u8, start: usize, end: usize) Span {
    assert(start <= end and end <= text.len);
    const before = std.mem.lastIndexOfScalar(u8, text[0..start], '\n');
    const after = std.mem.indexOfScalarPos(u8, text, end, '\n') orelse text.len;
    return .{ .start = @intCast(if (before) |at| at + 1 else 0), .end = @intCast(after) };
}

/// Where the line `line` starts in `text`, if one line of it is so, and no more.
fn only_line(text: []const u8, line: []const u8) ?u32 {
    var found: ?u32 = null;
    var start: usize = 0;
    // Every line but the last has its end.
    for (0..text.len + 1) |_| {
        const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
        if (std.mem.eql(u8, text[start..end], line)) {
            if (found != null) return null;
            found = @intCast(start);
        }
        if (end == text.len) return found;
        start = end + 1;
    }
    unreachable;
}

test "what an edit moved is found at its new place, or not at all" {
    const from = "one\ntwo\nthree\nfour\nfive\nsix\n";
    const cases = [_]struct { []const u8, []const u8, ?u32 }{
        .{ from, "five", 19 },
        .{ "zero\n" ++ from, "one", 5 },
        .{ "zero\n" ++ from, "six", 29 },
        .{ "one\nthree\nfour\nfive\nsix\n", "one", 0 },
        .{ "one\nthree\nfour\nfive\nsix\n", "two", null },
        .{ "one\nthree\nfour\nfive\nsix\n", "five", 15 },
        // Between two edits, a line that is still there.
        .{ "ONE\ntwo\nthree\nfour\nfive\nSIX\n", "four", 14 },
        .{ "ONE\n\ntwo\nthree\nfive\nfour\nSIX\n", "four", 20 },
        .{ "ONE\ntwo\nfour\nfour\nSIX\n", "four", null },
        .{ "one\ntwo\nthree\nfours\nfive\nsix\n", "four", null },
        .{ "", "four", null },
    };
    for (cases) |case| {
        const to, const word, const expected = case;
        const start: u32 = @intCast(std.mem.indexOf(u8, from, word).?);
        const span: Span = .{ .start = start, .end = @intCast(start + word.len) };
        const found = span_in(from, to, span);
        try std.testing.expectEqual(expected, if (found) |at| at.start else null);
        if (found) |at| try std.testing.expectEqualStrings(word, to[at.start..at.end]);
    }
}
