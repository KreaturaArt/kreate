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

    /// The Zig integer that a host gets a number of the range as: the smallest of these that
    /// holds all of it, an unsigned one where it can be.
    pub fn word(range: WholeRange) Word {
        assert(range.is_valid());
        inline for (comptime std.enums.values(Word)) |candidate| {
            const Type = candidate.Type();
            const holds_first = range.first >= std.math.minInt(Type);
            if (holds_first and range.last <= std.math.maxInt(Type)) return candidate;
        }
        unreachable;
    }

    /// In the order in which they are tried.
    pub const Word = enum {
        u8,
        i8,
        u16,
        i16,
        i32,

        pub fn Type(comptime of: Word) type {
            return switch (of) {
                .u8 => u8,
                .i8 => i8,
                .u16 => u16,
                .i16 => i16,
                .i32 => i32,
            };
        }
    };
};

test "a range's word is the smallest that holds it" {
    const cases = [_]struct { i32, i32, WholeRange.Word }{
        .{ 0, 255, .u8 },         .{ 1, 256, .u16 },   .{ 0, 65535, .u16 },
        .{ -1, 127, .i8 },        .{ -1, 128, .i16 },  .{ -128, 0, .i8 },
        .{ -129, 0, .i16 },       .{ 0, 65536, .i32 }, .{ -1, 32768, .i32 },
        .{ -32768, 32767, .i16 }, .{ 7, 7, .u8 },
    };
    for (cases) |case| {
        const range: WholeRange = .{ .first = case[0], .last = case[1] };
        try std.testing.expectEqual(case[2], range.word());
    }
    try std.testing.expectEqual(.i32, WholeRange.any.word());
}

test "a range holds both its ends" {
    const range: WholeRange = .{ .first = -2, .last = 3 };
    try std.testing.expect(range.contains(-2) and range.contains(3));
    try std.testing.expect(!range.contains(-3) and !range.contains(4));
    try std.testing.expect(!range.is_any() and WholeRange.any.is_any());
    try std.testing.expect(!(WholeRange{ .first = 1, .last = 0 }).is_valid());
}
