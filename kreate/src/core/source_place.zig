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

/// The starts of a source's lines, found in one pass, so many places cost a binary search and
/// a count within one line each, where `place_of` scans the source before each.
pub const LineStarts = struct {
    source: []const u8,
    starts: []const u32,

    /// The line starts of `source`, in `buffer`, which holds at least one more than the
    /// source's newlines (`source.len + 1` always does).
    pub fn init(source: []const u8, buffer: []u32) LineStarts {
        assert(buffer.len >= 1);
        assert(source.len < std.math.maxInt(u32));
        buffer[0] = 0;
        var count: u32 = 1;
        for (source, 0..) |byte, index| {
            if (byte != '\n') continue;
            assert(count < buffer.len);
            buffer[count] = @intCast(index + 1);
            count += 1;
        }
        return .{ .source = source, .starts = buffer[0..count] };
    }

    /// What `place_of` gives for `offset`.
    pub fn place(line_starts: *const LineStarts, offset: u32) Place {
        assert(offset <= line_starts.source.len);
        const starts = line_starts.starts;
        // The last line start at or before `offset`.
        var low: u32 = 0;
        var high: u32 = @intCast(starts.len);
        while (high - low > 1) {
            const middle = low + (high - low) / 2;
            if (starts[middle] <= offset) low = middle else high = middle;
        }
        const before = line_starts.source[starts[low]..offset];
        const column = std.unicode.utf8CountCodepoints(before) catch before.len;
        assert(starts[low] <= offset);
        return .{ .line = low + 1, .column = @as(u32, @intCast(column)) + 1 };
    }
};

test "line starts give the places place_of gives" {
    const sources = [_][]const u8{ "", "\n", "ab\nçd\n", "a\n\n\nb", "\xff\xfe\nx", "é\n\né" };
    var buffer: [16]u32 = undefined;
    for (sources) |source| {
        const line_starts: LineStarts = .init(source, &buffer);
        for (0..source.len + 1) |offset| {
            const expected = place_of(source, @intCast(offset));
            try std.testing.expectEqual(expected, line_starts.place(@intCast(offset)));
        }
    }
}

test "line starts agree with place_of on random sources" {
    var prng: std.Random.DefaultPrng = .init(0x1173);
    const random = prng.random();
    const alphabet = [_]u8{ 'a', ' ', '\n', '\n', 0xc3, 0xa7, 0xff, '\r' };
    var source_buffer: [64]u8 = undefined;
    var buffer: [65]u32 = undefined;
    for (0..2000) |_| {
        const length = random.uintAtMost(usize, source_buffer.len);
        for (source_buffer[0..length]) |*byte| byte.* = alphabet[random.uintLessThan(usize, 8)];
        const source = source_buffer[0..length];
        const line_starts: LineStarts = .init(source, &buffer);
        for (0..length + 1) |offset| {
            const expected = place_of(source, @intCast(offset));
            try std.testing.expectEqual(expected, line_starts.place(@intCast(offset)));
        }
    }
}

test "lines and columns count from 1, columns in code points" {
    const source = "ab\nçd\n";
    try std.testing.expectEqual(Place{ .line = 1, .column = 1 }, place_of(source, 0));
    try std.testing.expectEqual(Place{ .line = 2, .column = 2 }, place_of(source, 5));
    try std.testing.expectEqual(Place{ .line = 3, .column = 1 }, place_of(source, 7));
}
