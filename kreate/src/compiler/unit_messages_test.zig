//! The messages of lines (spec §2.3, §6.2, §9.1), as the dump writes them.

const std = @import("std");
const assert = std.debug.assert;
const unit_build_testing = @import("unit_build_testing.zig");
const unit_dump_tables = @import("unit_dump_tables.zig");

/// Whether `source`'s messages, pieces and notes dump as exactly `expected`.
fn expect_messages(source: []const u8, expected: []const u8) !void {
    assert(source.len > 0);
    const unit = try unit_build_testing.build("a.krt", source);
    var buffer: [4 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try unit_dump_tables.write_messages(&unit, &writer);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "a choice is trimmed where it starts and ends, around the logic it holds" {
    try expect_messages("routine r\n    | A {if true: {1} waved / gone } end\nend routine\n",
        \\messages 1
        \\  0 text at 2:5 pieces 0+9 tags 0+0 notes 0+0 owner decl 0 "r"
        \\message pieces 9
        \\  0 text "A "
        \\  1 form_if code 0+1
        \\  2 value code 1+1
        \\  3 close
        \\  4 text " waved"
        \\  5 separator
        \\  6 text "gone"
        \\  7 close
        \\  8 text " end"
        \\notes 0
        \\
    );
}

test "an empty choice has no piece, escapes are decoded, and glue keeps the spaces" {
    try expect_messages("routine r\n    | {if true: / b} \\{x\\} \\\nend routine\n",
        \\messages 1
        \\  0 text at 2:5 pieces 0+6 tags 0+0 notes 0+0 owner decl 0 "r"
        \\message pieces 6
        \\  0 form_if code 0+1
        \\  1 separator
        \\  2 text "b"
        \\  3 close
        \\  4 text " {x} "
        \\  5 glue
        \\notes 0
        \\
    );
}

test "a title's tags and notes go with it, and a tag that follows no line has its own" {
    const source =
        \\area a
        \\    cue c
        \\        # mood: {1}
        \\        do ? Go
        \\            # k: v
        \\            /// The player's line.
        \\    end cue
        \\end area
        \\
    ;
    try expect_messages(source,
        \\messages 3
        \\  0 tag at 3:9 pieces 0+3 tags 0+0 notes 0+0 owner decl 1 "c"
        \\  1 title at 4:12 pieces 3+1 tags 2+1 notes 0+1 owner decl 1 "c"
        \\  2 tag at 5:13 pieces 4+1 tags 0+0 notes 0+0 owner decl 1 "c"
        \\message pieces 5
        \\  0 text "mood: "
        \\  1 value code 0+1
        \\  2 close
        \\  3 text "Go"
        \\  4 text "k: v"
        \\notes 1
        \\  0 "The player's line."
        \\
    );
}

test "an unknown built-in's form is broken" {
    try expect_messages("routine r\n    | {@nope: x}\nend routine\n",
        \\messages 1
        \\  0 text at 2:5 pieces 0+3 tags 0+0 notes 0+0 owner decl 0 "r"
        \\message pieces 3
        \\  0 broken
        \\  1 text "x"
        \\  2 close
        \\notes 0
        \\
    );
}

test "the heads after one with a syntax error are broken, on a row and in a form" {
    try expect_messages("routine r\n    | {1 +} and {2}\nend routine\n",
        \\messages 1
        \\  0 text at 2:5 pieces 0+5 tags 0+0 notes 0+0 owner decl 0 "r"
        \\message pieces 5
        \\  0 broken
        \\  1 close
        \\  2 text " and "
        \\  3 broken
        \\  4 close
        \\notes 0
        \\
    );
    try expect_messages("function f(n)\n    if n: | {@plural(n: {n}}\n",
        \\messages 1
        \\  0 text at 2:11 pieces 0+4 tags 0+0 notes 0+0 owner decl 0 "f"
        \\message pieces 4
        \\  0 broken
        \\  1 broken
        \\  2 close
        \\  3 close
        \\notes 0
        \\
    );
}

test "a variation site's holder: the innermost function, routine, character, cue or named option" {
    const unit = try unit_build_testing.build("a.krt",
        \\function f = | {@cycle: a / b}
        \\character m
        \\    | {@cycle: M / N}
        \\end character
        \\routine r
        \\    @cycle: | R.
        \\end routine
        \\area a
        \\    cue c
        \\        | {@once: c}
        \\        do ? {@cycle: unnamed / option}
        \\            @stopping: | In the unnamed option.
        \\        do named ? Named
        \\            | {@cycle: in / named}
        \\    end cue
        \\end area
        \\
    );
    try std.testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const expected = [_][]const u8{ "f", "m", "r", "c", "c", "c", "named" };
    var names: [expected.len][]const u8 = undefined;
    const sites = unit.tables.variation_sites;
    try std.testing.expectEqual(expected.len, sites.len);
    for (sites, &names) |site, *name| {
        name.* = unit.strings.get(unit.declarations[site.holder.to_int()].name);
    }
    // Sorted, as the record order follows the nodes' and the rows' lowering.
    std.mem.sort([]const u8, &names, {}, less);
    var sorted = expected;
    std.mem.sort([]const u8, &sorted, {}, less);
    for (sorted, names) |want, got| try std.testing.expectEqualStrings(want, got);
}

fn less(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.lessThan(u8, left, right);
}
