//! unit_dump.zig's tests: a unit's dump against a golden file in `test/units/`. A mismatch
//! prints what the dump gave, so a golden file is written by running its test once and
//! reading the output.

const unit_testing = @import("unit_testing.zig");

test "a hand-built unit's dump is its golden file" {
    const unit = try unit_testing.hand_built();
    try unit_testing.expect_golden(&unit, "hand_built.dump");
}
