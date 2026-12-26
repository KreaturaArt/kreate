//! What the compiler, the runtime and `kreate_data` share: the limits of spec §13.1 and the
//! bounded stack their parsers use instead of recursion.

pub const limits = @import("limits.zig");
pub const BoundedStack = @import("bounded_stack.zig").BoundedStack;

test {
    _ = limits;
    _ = @import("bounded_stack.zig");
}
