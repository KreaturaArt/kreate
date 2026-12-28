//! kreate's runtime: plays a linked story (spec §8, §11). So far its values and operators
//! (M3.1.7), which the linker's tests use too.

const core = @import("core");

pub const values = @import("values.zig");
pub const operators = @import("operators.zig");

comptime {
    _ = core.limits;
}

test {
    _ = values;
    _ = operators;
    _ = @import("operators_test.zig");
}
