//! kreate's runtime: plays a linked story (spec §8, §11). So far its values, operators and
//! evaluator (M3.1.7), which the linker uses too.

const core = @import("core");

pub const values = @import("values.zig");
pub const operators = @import("operators.zig");
pub const evaluate = @import("evaluate.zig");

comptime {
    _ = core.limits;
}

test {
    _ = values;
    _ = operators;
    _ = evaluate;
    _ = @import("operators_test.zig");
}
