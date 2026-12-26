//! A stack of at most `capacity` items in a fixed array: the explicit stack that replaces
//! recursion (TigerStyle). Pushing past the capacity is an error the caller reports.

const std = @import("std");
const assert = std.debug.assert;

pub fn BoundedStack(comptime T: type, comptime capacity: u32) type {
    comptime assert(capacity > 0);
    return struct {
        const Stack = @This();

        items: [capacity]T = undefined,
        count: u32 = 0,

        pub fn push(stack: *Stack, item: T) error{StackFull}!void {
            assert(stack.count <= capacity);
            if (stack.count == capacity) return error.StackFull;
            stack.items[stack.count] = item;
            stack.count += 1;
        }

        pub fn pop(stack: *Stack) ?T {
            assert(stack.count <= capacity);
            if (stack.count == 0) return null;
            stack.count -= 1;
            return stack.items[stack.count];
        }

        /// The top item, which the caller may change in place.
        pub fn top(stack: *Stack) ?*T {
            assert(stack.count <= capacity);
            if (stack.count == 0) return null;
            return &stack.items[stack.count - 1];
        }

        pub fn is_empty(stack: *const Stack) bool {
            assert(stack.count <= capacity);
            return stack.count == 0;
        }
    };
}

test "a bounded stack refuses its capacity plus one" {
    var stack: BoundedStack(u8, 2) = .{};
    try stack.push(1);
    try stack.push(2);
    try std.testing.expectError(error.StackFull, stack.push(3));
    try std.testing.expectEqual(@as(?u8, 2), stack.pop());
    try std.testing.expectEqual(@as(u8, 1), stack.top().?.*);
    try std.testing.expectEqual(@as(?u8, 1), stack.pop());
    try std.testing.expect(stack.is_empty());
    try std.testing.expectEqual(@as(?u8, null), stack.pop());
}
