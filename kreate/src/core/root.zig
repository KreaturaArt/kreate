//! What the compiler, the runtime and `kreate_data` share: the limits of spec §13.1, the
//! keywords of §2.5, and the bounded stack their parsers use instead of recursion.

pub const limits = @import("limits.zig");
pub const keywords = @import("keywords.zig");
pub const source_place = @import("source_place.zig");
pub const BoundedStack = @import("bounded_stack.zig").BoundedStack;

test {
    _ = limits;
    _ = keywords;
    _ = source_place;
    _ = @import("bounded_stack.zig");
}
