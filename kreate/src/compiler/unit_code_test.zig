//! The code of each operator and form of an expression (spec §6), as the dump writes it.

const std = @import("std");
const assert = std.debug.assert;
const unit_build_testing = @import("unit_build_testing.zig");
const unit_dump_tables = @import("unit_dump_tables.zig");
const diagnostics = @import("diagnostics.zig");

/// Whether the last variable of `source`, which builds without diagnostics, has exactly the
/// code `expected`.
fn expect_code(source: []const u8, expected: []const u8) !void {
    assert(source.len > 0);
    const unit = try unit_build_testing.build("a.krt", source);
    var buffer: [4 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_unit(&writer, &unit);
    try std.testing.expectEqualStrings("", writer.buffered());
    const variables = unit.tables.variables;
    assert(variables.len > 0);
    try unit_dump_tables.write_instructions(&unit, &writer, variables[variables.len - 1].value);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "literals: whole numbers, decimals, texts, truth values and sets" {
    try expect_code("var a = 7\n", "  0 integer 7\n");
    try expect_code("var a = -2147483648\n", "  0 integer -2147483648\n");
    try expect_code("var a = 1.5\n", "  0 decimal 1.5\n");
    try expect_code("var a = -0.25\n", "  0 decimal -0.25\n");
    try expect_code("var a = \"hi\"\n", "  0 text \"hi\"\n");
    try expect_code("var a = true\n", "  0 true\n");
    try expect_code("var a = false\n", "  0 false\n");
    try expect_code("var a = []\n", "  0 set 0\n");
    try expect_code("enum e: .x, .y\nvar a = [.x, .y]\n",
        \\  0 load 0 x
        \\  1 load 1 y
        \\  2 set 2
        \\
    );
}

test "the unary operators" {
    try expect_code("var b = 1\nvar a = -b\n",
        \\  1 load 0 b
        \\  2 negate
        \\
    );
    try expect_code("var a = not true\n", "  0 true\n  1 not\n");
    try expect_code("var a = -(1)\n", "  0 integer 1\n  1 negate\n");
}

test "the binary operators keep their precedence" {
    try expect_code("var a = 1 + 2 * 3\n",
        \\  0 integer 1
        \\  1 integer 2
        \\  2 integer 3
        \\  3 multiply
        \\  4 add
        \\
    );
    try expect_code("var a = (1 - 2) / 3\n",
        \\  0 integer 1
        \\  1 integer 2
        \\  2 subtract
        \\  3 integer 3
        \\  4 divide
        \\
    );
    const comparisons = [_]struct { []const u8, []const u8 }{
        .{ "==", "equal" },  .{ "!=", "not_equal" },
        .{ "<", "less" },    .{ "<=", "less_equal" },
        .{ ">", "greater" }, .{ ">=", "greater_equal" },
    };
    for (comparisons) |comparison| {
        var source: [64]u8 = undefined;
        var expected: [64]u8 = undefined;
        try expect_code(
            try std.fmt.bufPrint(&source, "var a = 1 {s} 2\n", .{comparison[0]}),
            try std.fmt.bufPrint(&expected, "  0 integer 1\n  1 integer 2\n  2 {s}\n", .{
                comparison[1],
            }),
        );
    }
    try expect_code("enum e: .x\nvar s = [.x]\nvar a = s has .x and s lacks .x\n",
        \\  2 load 1 s
        \\  3 load 2 x
        \\  4 has
        \\  5 jump_if_false_or_pop to 9
        \\  6 load 3 s
        \\  7 load 4 x
        \\  8 lacks
        \\
    );
}

test "and and or jump past their right operand" {
    try expect_code("var a = true or false and true\n",
        \\  0 true
        \\  1 jump_if_true_or_pop to 5
        \\  2 false
        \\  3 jump_if_false_or_pop to 5
        \\  4 true
        \\
    );
    try expect_code("var a = (true or false) and true\n",
        \\  0 true
        \\  1 jump_if_true_or_pop to 3
        \\  2 false
        \\  3 jump_if_false_or_pop to 5
        \\  4 true
        \\
    );
}

test "calls: functions and built-ins" {
    try expect_code("function f(x) = x\nvar a = f(1)\n",
        \\  1 integer 1
        \\  2 call 1 f
        \\
    );
    try expect_code("var a = @min(1, 2)\n",
        \\  0 integer 1
        \\  1 integer 2
        \\  2 builtin @min 2
        \\
    );
}

test "a number past its type is a limit diagnostic" {
    try unit_build_testing.expect_diagnostics("var a = 2147483648\n",
        \\a.krt:1:9: a whole number is from -2147483648 to 2147483647
        \\
    );
    const decimal = "var a = 1000000000000000000000000000000000000000.0\n";
    try unit_build_testing.expect_diagnostics(decimal,
        \\a.krt:1:9: a decimal is a 32-bit float: this one is too large
        \\
    );
}

test "§4.5.8: a parameter's range has whole numbers, the lower one first" {
    try unit_build_testing.expect_diagnostics(
        \\function f(a: int(3, 3), b: int(-2147483648, 2147483647)) = a + b
        \\function g(a: int(-1, -5)) = a
        \\function h(a: int(0, 2147483648), b: int(-99999999999, 0)) = a + b
        \\
    ,
        \\a.krt:2:20: a range has its lower number first: none is from -1 to -5
        \\a.krt:3:22: a whole number is from -2147483648 to 2147483647
        \\a.krt:3:43: a whole number is from -2147483648 to 2147483647
        \\
    );
}

test "a function's text line is its message" {
    try expect_code("function f = | hi\nvar a = 1\n", "  1 integer 1\n");
    const unit = try unit_build_testing.build("a.krt", "function f = | hi {1}\n");
    const value = unit.tables.functions[0].value;
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try unit_dump_tables.write_instructions(&unit, &writer, value);
    try std.testing.expectEqualStrings("  1 message 0\n", writer.buffered());
}
