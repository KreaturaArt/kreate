//! The code of each row form (spec §5), as the dump writes it.

const std = @import("std");
const assert = std.debug.assert;
const unit_build_testing = @import("unit_build_testing.zig");
const unit_dump_tables = @import("unit_dump_tables.zig");
const diagnostics = @import("diagnostics.zig");
const ReferenceForm = @import("unit.zig").ReferenceForm;

/// Whether the body of `rows`, as the only routine's, or as the only cue's when `cue`, builds
/// without diagnostics and has exactly the code `expected`.
fn expect_rows(comptime rows: []const u8, comptime cue: bool, expected: []const u8) !void {
    const source = if (cue)
        "area a\n    cue c\n" ++ rows ++ "    end cue\nend area\n"
    else
        "routine r\n" ++ rows ++ "end routine\n";
    const unit = try unit_build_testing.build("a.krt", source);
    var buffer: [4 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_unit(&writer, &unit);
    try std.testing.expectEqualStrings("", writer.buffered());
    const code = if (cue) unit.tables.cues[0].rows else unit.tables.routines[0].body;
    try unit_dump_tables.write_instructions(&unit, &writer, code);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "text, spoken lines and tags print their messages" {
    try expect_rows(
        \\    # mood: dim
        \\    | One.
        \\    | Two.
        \\        # k: v
        \\    m: (warm) | Hi.
        \\
    , false,
        \\  0 tag 0
        \\  1 say 1
        \\  2 say 2
        \\  3 say 4
        \\
    );
}

test "effects set a variable, and + and - set it from its value" {
    try expect_rows(
        \\    x = 1
        \\    x + 2
        \\    x - y * 3
        \\
    , false,
        \\  0 integer 1
        \\  1 store 0 x
        \\  2 load 1 x
        \\  3 integer 2
        \\  4 add
        \\  5 store 1 x
        \\  6 load 2 x
        \\  7 load 3 y
        \\  8 integer 3
        \\  9 multiply
        \\  10 subtract
        \\  11 store 2 x
        \\
    );
}

test "uses run a routine or a built-in routine with their arguments" {
    try expect_rows(
        \\    weigh(1, "a")
        \\    @seed_random(7)
        \\
    , false,
        \\  0 integer 1
        \\  1 text "a"
        \\  2 run 0 weigh
        \\  3 integer 7
        \\  4 run_builtin @seed_random 1
        \\
    );
}

test "a move works out its settings first; finish ends the run" {
    try expect_rows(
        \\    if true: go b(who = .x, n = 2)
        \\    else: finish
        \\
    , false,
        \\  0 true
        \\  1 jump_if_false to 8
        \\  2 load 1 x
        \\  3 setting 2 who
        \\  4 integer 2
        \\  5 setting 3 n
        \\  6 go 0 b
        \\  7 jump to 9
        \\  8 finish
        \\
    );
}

test "a row group runs the first branch whose condition holds, with its also rows" {
    try expect_rows(
        \\    if a: | A.
        \\        also: x = 1
        \\    else if b: | B.
        \\    | After.
        \\
    , false,
        \\  0 load 0 a
        \\  1 jump_if_false to 6
        \\  2 say 0
        \\  3 integer 1
        \\  4 store 1 x
        \\  5 jump to 9
        \\  6 load 2 b
        \\  7 jump_if_false to 9
        \\  8 say 1
        \\  9 say 2
        \\
    );
}

test "an ask is offered where it stands, its options' rows apart" {
    const rows =
        \\        | Before.
        \\        ask
        \\            do ? Yes
        \\                | Yes.
        \\        end ask
        \\        | After.
        \\
    ;
    try expect_rows(rows, true,
        \\  1 say 0
        \\  2 ask 0
        \\  3 say 3
        \\
    );
}

test "an option's refusal and rows have their own code" {
    const source =
        \\area a
        \\    cue c
        \\        do ? Go
        \\            wants n > 1
        \\            else: | No.
        \\            n - 1
        \\    end cue
        \\end area
        \\
    ;
    const unit = try unit_build_testing.build("a.krt", source);
    try std.testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const option = unit.tables.options[0];
    var buffer: [1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try unit_dump_tables.write_instructions(&unit, &writer, option.refusal);
    try unit_dump_tables.write_instructions(&unit, &writer, option.rows);
    try std.testing.expectEqualStrings(
        \\  3 say 1
        \\  4 load 1 n
        \\  5 integer 1
        \\  6 subtract
        \\  7 store 1 n
        \\
    , writer.buffered());
}

test "a call in a branch's condition is a call, its branch's row a use" {
    try expect_rows(
        \\    if f(1): g(2)
        \\
    , false,
        \\  0 integer 1
        \\  1 call 0 f
        \\  2 jump_if_false to 5
        \\  3 integer 2
        \\  4 run 1 g
        \\
    );
}

test "a branch's condition makes a call reference, its row a branch's use" {
    const source = "routine r\n    if f(1): g(2)\n    h()\nend routine\n";
    const unit = try unit_build_testing.build("a.krt", source);
    try std.testing.expectEqual(ReferenceForm.call, unit.references[0].form_of());
    try std.testing.expectEqual(ReferenceForm.branch_use, unit.references[1].form_of());
    try std.testing.expectEqual(ReferenceForm.use, unit.references[2].form_of());
}

test "a call's item arguments follow its reference, each with its place plus one" {
    const source = "enum E: .a, .b\nvar x = f(.a, g(.b), 1, .E.b)\n";
    const unit = try unit_build_testing.build("a.krt", source);
    const expected = [_]struct { ReferenceForm, u32 }{
        .{ .call, 4 },
        .{ .item, 1 },
        .{ .item, 4 },
        .{ .call, 1 },
        .{ .item, 1 },
    };
    try std.testing.expectEqual(expected.len, unit.references.len);
    for (expected, unit.references) |pair, reference| {
        const form, const detail = pair;
        try std.testing.expectEqual(form, reference.form_of());
        try std.testing.expectEqual(detail, reference.detail);
    }
}

test "a variation row is `vary` and a jump table: one jump per choice, one past them all" {
    try expect_rows(
        \\    @cycle: | One.
        \\    else: | Two.
        \\        also: x = 1
        \\    | After.
        \\
    , false,
        \\  0 vary 0
        \\  1 jump to 4
        \\  2 jump to 6
        \\  3 jump to 10
        \\  4 say 0
        \\  5 jump to 10
        \\  6 say 1
        \\  7 integer 1
        \\  8 store 0 x
        \\  9 jump to 10
        \\  10 say 2
        \\
    );
}
