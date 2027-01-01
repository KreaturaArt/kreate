//! The bytes a document or a schema may hold, as stock ziggy has it: UTF-8, and no control byte
//! but a tab and the end of a line, `\n` or `\r\n`.

const std = @import("std");
const assert = std.debug.assert;

/// Where a file holds a byte that it may not, and why.
pub const Fault = struct {
    start: u32,
    kind: Kind,

    pub const Kind = enum { control_byte, not_utf8, unicode_escape };

    pub fn message(fault: Fault) []const u8 {
        return switch (fault.kind) {
            .control_byte => "a control byte can't stand here",
            .not_utf8 => "not valid UTF-8",
            .unicode_escape => "a character is written '\\u00e9', four hex digits, and one " ++
                "above U+FFFF as two halves: '\\ud83d\\ude00'",
        };
    }
};

/// The first fault from `start` to `end`, which is inside one line. A tab is none.
pub fn find_fault(source: []const u8, start: u32, end: u32) ?Fault {
    assert(start <= end and end <= source.len);
    const is_line_end = end < source.len and source[end] == '\n';
    for (source[start..end], start..) |byte, index| {
        if (byte == '\t' or !is_control(byte)) continue;
        // The `\r` of a line's end.
        if (byte == '\r' and index + 1 == end and is_line_end) continue;
        return .{ .start = @intCast(index), .kind = .control_byte };
    }
    if (std.unicode.utf8ValidateSlice(source[start..end])) return null;
    return .{ .start = first_not_utf8(source, start, end), .kind = .not_utf8 };
}

/// Where the first byte of `start` to `end` that is no UTF-8 stands; there is one.
fn first_not_utf8(source: []const u8, start: u32, end: u32) u32 {
    assert(start < end and end <= source.len);
    var index = start;
    while (index < end) {
        const length = std.unicode.utf8ByteSequenceLength(source[index]) catch return index;
        if (index + length > end) return index;
        if (!std.unicode.utf8ValidateSlice(source[index..][0..length])) return index;
        index += length;
    }
    unreachable;
}

/// Stock ziggy takes 0x7f as any other character.
pub fn is_control(byte: u8) bool {
    return byte < 0x20;
}

test "the first byte that can't stand in a file" {
    const cases = [_]struct { []const u8, ?Fault }{
        .{ "plain\t\x7f\xc3\xa9\r\n", null },
        .{ "a\rb\n", .{ .start = 1, .kind = .control_byte } },
        .{ "\xc3\xa9\xe2\x82\n", .{ .start = 2, .kind = .not_utf8 } },
        .{ "a\xff\x00\n", .{ .start = 2, .kind = .control_byte } },
        .{ "\xed\xa0\x80\n", .{ .start = 0, .kind = .not_utf8 } },
        .{ "\n", null },
    };
    for (cases) |case| {
        const end: u32 = @intCast(case[0].len - 1);
        try std.testing.expectEqual(case[1], find_fault(case[0], 0, end));
    }
}
