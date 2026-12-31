//! A range of whole numbers, both ends in it: an `int` parameter's, `int(1, 999)` (spec
//! §4.5.8), or a data field's, `/// kreate: range 1 999` (§3.6.3).

const std = @import("std");
const assert = std.debug.assert;

pub const WholeRange = extern struct {
    first: i32,
    last: i32,

    /// Every whole number: what a type without a range takes.
    pub const any: WholeRange = .{ .first = std.math.minInt(i32), .last = std.math.maxInt(i32) };

    pub fn is_any(range: WholeRange) bool {
        assert(range.is_valid());
        return range.first == any.first and range.last == any.last;
    }

    /// Whether a number is in it at all: the lower one stands first.
    pub fn is_valid(range: WholeRange) bool {
        return range.first <= range.last;
    }

    pub fn contains(range: WholeRange, whole: i32) bool {
        assert(range.is_valid());
        return whole >= range.first and whole <= range.last;
    }
};

test "a range holds both its ends" {
    const range: WholeRange = .{ .first = -2, .last = 3 };
    try std.testing.expect(range.contains(-2) and range.contains(3));
    try std.testing.expect(!range.contains(-3) and !range.contains(4));
    try std.testing.expect(!range.is_any() and WholeRange.any.is_any());
    try std.testing.expect(!(WholeRange{ .first = 1, .last = 0 }).is_valid());
}
