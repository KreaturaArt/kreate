//! Typed `u32` indices, after inkz `src/core/index.zig`. Each index type is a distinct
//! non-exhaustive enum, so a declaration index can't be passed where a string id is expected.
//! `.none` is the largest `u32` and means "no index"; it is never a valid position.

const std = @import("std");
const assert = std.debug.assert;

/// A distinct index type. `name` only makes the type unique and readable in errors.
pub fn Index(comptime name: []const u8) type {
    comptime assert(name.len > 0);
    return enum(u32) {
        none = std.math.maxInt(u32),
        _,

        const Self = @This();
        /// Uses `name`, which makes each index type distinct (an unused one would not be).
        pub const type_name = name;

        /// Wraps a position, which must not be the `.none` bit pattern.
        pub fn from_int(value: u32) Self {
            assert(value != @backingInt(Self.none));
            return @fromBackingInt(value);
        }

        /// Unwraps a position. `.none` has none.
        pub fn to_int(index: Self) u32 {
            assert(index != .none);
            return @backingInt(index);
        }

        pub fn is_none(index: Self) bool {
            return index == .none;
        }

        /// Like `from_int`, but `.none` for `null`.
        pub fn from_optional(value: ?u32) Self {
            return if (value) |position| from_int(position) else .none;
        }

        /// Like `to_int`, but `null` for `.none`.
        pub fn to_optional(index: Self) ?u32 {
            return if (index == .none) null else index.to_int();
        }

        comptime {
            assert(@sizeOf(Self) == 4);
        }
    };
}

test "from_int and to_int round-trip, the extremes included" {
    const Test = Index("test");
    const values = [_]u32{ 0, 1, 12345, std.math.maxInt(u32) - 1 };
    for (values) |value| {
        const index = Test.from_int(value);
        try std.testing.expectEqual(value, index.to_int());
        try std.testing.expect(!index.is_none());
    }
}

test "none and optionals map onto each other" {
    const Test = Index("test");
    try std.testing.expect(Test.none.is_none());
    try std.testing.expectEqual(Test.none, Test.from_optional(null));
    try std.testing.expectEqual(@as(?u32, null), Test.none.to_optional());
    try std.testing.expectEqual(@as(?u32, 7), Test.from_optional(7).to_optional());
}

test "index types are distinct and 4 bytes" {
    try std.testing.expect(Index("a") != Index("b"));
    try std.testing.expectEqual(4, @sizeOf(Index("a")));
}
