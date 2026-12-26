//! Where a byte stands in a source: its line and its column, both from 1, the column in code
//! points. kreate_data's and the compiler's diagnostics both use it.

const std = @import("std");
const assert = std.debug.assert;

pub const Place = struct { line: u32, column: u32 };

/// The line and the column of byte `offset`.
pub fn place_of(source: []const u8, offset: u32) Place {
    assert(offset <= source.len);
    const line_start: u32 = if (std.mem.lastIndexOfScalar(u8, source[0..offset], '\n')) |index|
        @intCast(index + 1)
    else
        0;
    const line: u32 = @intCast(std.mem.count(u8, source[0..line_start], "\n") + 1);
    const before = source[line_start..offset];
    const column = std.unicode.utf8CountCodepoints(before) catch before.len;
    assert(line >= 1);
    return .{ .line = line, .column = @as(u32, @intCast(column)) + 1 };
}

test "lines and columns count from 1, columns in code points" {
    const source = "ab\nçd\n";
    try std.testing.expectEqual(Place{ .line = 1, .column = 1 }, place_of(source, 0));
    try std.testing.expectEqual(Place{ .line = 2, .column = 2 }, place_of(source, 5));
    try std.testing.expectEqual(Place{ .line = 3, .column = 1 }, place_of(source, 7));
}
