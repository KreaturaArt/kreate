//! Where an error happened and what it is: the file, the line and column (both from 1), and a
//! message of at most `message_bytes_max` bytes. The caller owns it; every reader fills it in
//! before it returns an error.

const std = @import("std");
const assert = std.debug.assert;

pub const message_bytes_max = 256;

pub const Diagnostic = struct {
    path: []const u8 = "",
    line: u32 = 0,
    column: u32 = 0,
    message_buffer: [message_bytes_max]u8 = undefined,
    message_length: u32 = 0,

    pub fn message(diagnostic: *const Diagnostic) []const u8 {
        assert(diagnostic.message_length <= message_bytes_max);
        return diagnostic.message_buffer[0..diagnostic.message_length];
    }

    /// Records an error at byte `offset` of `source`; a message too long is cut at the limit.
    pub fn set(
        diagnostic: *Diagnostic,
        path: []const u8,
        source: []const u8,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) void {
        assert(offset <= source.len);
        const place = line_and_column(source, offset);
        diagnostic.path = path;
        diagnostic.line = place.line;
        diagnostic.column = place.column;
        const written = std.fmt.bufPrint(&diagnostic.message_buffer, format, arguments) catch
            diagnostic.message_buffer[0..];
        diagnostic.message_length = @intCast(written.len);
        assert(diagnostic.line >= 1 and diagnostic.column >= 1);
    }
};

pub const Place = struct { line: u32, column: u32 };

/// The line and the column, in code points, of byte `offset`; both count from 1.
pub fn line_and_column(source: []const u8, offset: u32) Place {
    assert(offset <= source.len);
    var line: u32 = 1;
    var line_start: u32 = 0;
    for (source[0..offset], 0..) |byte, index| {
        if (byte == '\n') {
            line += 1;
            line_start = @intCast(index + 1);
        }
    }
    const before = source[line_start..offset];
    const column = std.unicode.utf8CountCodepoints(before) catch before.len;
    return .{ .line = line, .column = @as(u32, @intCast(column)) + 1 };
}

test "line and column count lines and code points from 1" {
    const source = "ab\nçd\n";
    try std.testing.expectEqual(Place{ .line = 1, .column = 1 }, line_and_column(source, 0));
    try std.testing.expectEqual(Place{ .line = 2, .column = 2 }, line_and_column(source, 5));
    var diagnostic: Diagnostic = .{};
    diagnostic.set("x.ziggy", source, 3, "bad {s}", .{"value"});
    try std.testing.expectEqualStrings("bad value", diagnostic.message());
    try std.testing.expectEqual(@as(u32, 2), diagnostic.line);
}
