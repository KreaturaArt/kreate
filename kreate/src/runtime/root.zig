//! What works out a story's code (spec §6): values, operators and the evaluator. The linker
//! uses it for starting values, and the kreate module for a story in play (§8).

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
