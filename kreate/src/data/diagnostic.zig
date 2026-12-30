//! Where an error happened and what it is: the file, the line and column (both from 1), and a
//! message of at most `message_bytes_max` bytes. The caller owns it; every reader fills it in
//! before it returns an error.

const std = @import("std");
const assert = std.debug.assert;
const source_place = @import("core").source_place;

pub const message_bytes_max = 256;

pub const Diagnostic = struct {
    path: []const u8 = "",
    line: u32 = 0,
    column: u32 = 0,
    message_buffer: [message_bytes_max]u8 = undefined,
    message_length: u32 = 0,
    suggestion: ?Suggestion = null,

    /// What the bytes `start` to `end` of the file were meant to be (spec §13.2.10).
    pub const Suggestion = struct {
        start: u32,
        end: u32,
        /// Of the file, or a word of kreate's.
        text: []const u8,
    };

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
        diagnostic.suggestion = null;
        assert(diagnostic.line >= 1 and diagnostic.column >= 1);
    }
};

pub const Place = source_place.Place;

/// The line and the column, in code points, of byte `offset`; both count from 1.
pub const line_and_column = source_place.place_of;

test "line and column count lines and code points from 1" {
    const source = "ab\nçd\n";
    try std.testing.expectEqual(Place{ .line = 1, .column = 1 }, line_and_column(source, 0));
    try std.testing.expectEqual(Place{ .line = 2, .column = 2 }, line_and_column(source, 5));
    var diagnostic: Diagnostic = .{};
    diagnostic.set("x.ziggy", source, 3, "bad {s}", .{"value"});
    try std.testing.expectEqualStrings("bad value", diagnostic.message());
    try std.testing.expectEqual(@as(u32, 2), diagnostic.line);
}
