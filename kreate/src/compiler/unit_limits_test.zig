//! unit_limits.zig's tests: each limit at its maximum, then one past it. The sources are
//! written in a buffer, as a limit takes more lines than a fixture should hold.

const std = @import("std");
const assert = std.debug.assert;
const build_testing = @import("unit_build_testing.zig");
const expect_diagnostics = build_testing.expect_diagnostics;

var source_buffer: [64 * 1024]u8 = undefined;

const Shape = struct {
    head: []const u8,
    /// One item, `{d}` its number.
    item: []const u8,
    /// Written between two items, not before the first.
    separator: []const u8 = "",
    tail: []const u8,
};

/// `shape` with `count` items.
fn write(comptime shape: Shape, count: u32) ![]const u8 {
    assert(count > 0);
    var writer: std.Io.Writer = .fixed(&source_buffer);
    try writer.writeAll(shape.head);
    for (0..count) |index| {
        if (index > 0) try writer.writeAll(shape.separator);
        try writer.print(shape.item, .{index});
    }
    try writer.writeAll(shape.tail);
    assert(writer.buffered().len < source_buffer.len);
    return writer.buffered();
}

/// No diagnostic at `count_max` items, and `expected` at one more.
fn expect_limit(comptime shape: Shape, count_max: u32, expected: []const u8) !void {
    try expect_diagnostics(try write(shape, count_max), "");
    try expect_diagnostics(try write(shape, count_max + 1), expected);
}

test "an area holds at most 256 cues" {
    const shape: Shape = .{
        .head = "area a\n",
        .item = "    cue c{d}\n    end cue\n",
        .tail = "end area\n",
    };
    try expect_limit(shape, 256, "a.krt:514:5: an area holds at most 256 cues\n");
}

test "a cue or an ask holds at most 16 options" {
    const cue: Shape = .{
        .head = "area a\n    cue b\n",
        .item = "        do ? Go {d}\n",
        .tail = "    end cue\nend area\n",
    };
    try expect_limit(cue, 16, "a.krt:19:9: a cue holds at most 16 options\n");
    const ask: Shape = .{
        .head = "area a\n    cue b\n        ask\n",
        .item = "            do ? Go {d}\n",
        .tail = "        end ask\n    end cue\nend area\n",
    };
    try expect_limit(ask, 16, "a.krt:20:13: an 'ask' holds at most 16 options\n");
}

test "a cue or an option holds at most 16 needs and wants lines" {
    const cue: Shape = .{
        .head = "area a\n    cue b\n",
        .item = "        needs {d} >= 0\n",
        .tail = "    end cue\nend area\n",
    };
    try expect_limit(cue, 16, "a.krt:19:9: a cue or an option holds at most 16 'needs' and " ++
        "'wants' lines\n");
    const option: Shape = .{
        .head = "area a\n    cue b\n        do ? Go\n",
        .item = "            wants {d} >= 0\n",
        .tail = "    end cue\nend area\n",
    };
    try expect_limit(option, 16, "a.krt:20:13: a cue or an option holds at most 16 'needs' " ++
        "and 'wants' lines\n");
}

test "a cue, an option or a routine holds at most 256 rows" {
    const cue: Shape = .{
        .head = "var n = 0\narea a\n    cue b\n",
        .item = "        n = {d}\n",
        .tail = "    end cue\nend area\n",
    };
    try expect_limit(cue, 256, "a.krt:260:11: a cue, an option or a routine holds at most " ++
        "256 rows\n");
    const routine: Shape = .{
        .head = "var n = 0\nroutine r\n",
        .item = "    n = {d}\n",
        .tail = "end routine\n",
    };
    try expect_limit(routine, 256, "a.krt:259:7: a cue, an option or a routine holds at " ++
        "most 256 rows\n");
}

test "a line holds at most 8 tags" {
    const text: Shape = .{
        .head = "area a\n    cue b\n        | Hello.\n",
        .item = "        # t{d}\n",
        .tail = "        | Again.\n        # t\n    end cue\nend area\n",
    };
    try expect_limit(text, 8, "a.krt:12:9: a line holds at most 8 tags\n");
    const spoken: Shape = .{
        .head = "character mara\n    | Mara\nend character\narea a\n    cue b\n" ++
            "        mara: | Hello.\n",
        .item = "        # t{d}\n",
        .tail = "    end cue\nend area\n",
    };
    try expect_limit(spoken, 8, "a.krt:15:9: a line holds at most 8 tags\n");
}

test "a cue joins at most 16 side cues" {
    const shape: Shape = .{
        .head = "area a\n    cue b\n        with ",
        .item = "c{d}",
        .separator = ", ",
        .tail = "\n    end cue\nend area\n",
    };
    try expect_limit(shape, 16, "a.krt:3:84: a cue joins at most 16 side cues\n");
}

test "an on line names at most 16 areas" {
    const shape: Shape = .{
        .head = "on near: ",
        .item = "a{d}",
        .separator = " or ",
        .tail = "\n",
    };
    try expect_limit(shape, 16, "a.krt:1:112: an 'on' line names at most 16 areas\n");
}

test "a variation holds at most 16 choices" {
    const shape: Shape = .{
        .head = "area a\n    cue b\n        | {@shuffle: ",
        .item = "c{d}",
        .separator = " / ",
        .tail = "}\n    end cue\nend area\n",
    };
    try expect_limit(shape, 16, "a.krt:3:106: a variation holds at most 16 choices\n");
    // Only a variation's choices count, and each form's its own.
    const nested: Shape = .{
        .head = "var x = true\narea a\n    cue b\n        | {@once: {if x: a / b} ",
        .item = "/ c{d}",
        .separator = " ",
        .tail = "}\n    end cue\nend area\n",
    };
    try expect_limit(nested, 15, "a.krt:4:113: a variation holds at most 16 choices\n");
    const rows: Shape = .{
        .head = "area a\n    cue b\n        @cycle: | c\n",
        .item = "        else: | c{d}\n",
        .tail = "    end cue\nend area\n",
    };
    try expect_limit(rows, 15, "a.krt:19:9: a variation holds at most 16 choices\n");
}

test "'@reset' names at most 16 folders" {
    const shape: Shape = .{
        .head = "area a\n    cue b\n        @reset(",
        .item = "f{d}",
        .separator = ", ",
        .tail = ")\n    end cue\nend area\n",
    };
    try expect_limit(shape, 16, "a.krt:3:86: '@reset' names at most 16 folders\n");
}

test "a text holds at most 1024 bytes, an escape counted as one" {
    var long: [1100]u8 = undefined;
    @memset(&long, 'x');
    var writer: std.Io.Writer = .fixed(&source_buffer);
    try writer.print("var t = \"\\\"{s}\"\n", .{long[0..1023]});
    try expect_diagnostics(writer.buffered(), "");
    writer = .fixed(&source_buffer);
    try writer.print("var t = \"\\\"{s}\"\n", .{long[0..1024]});
    try expect_diagnostics(writer.buffered(), "a.krt:1:9: a text holds at most 1024 bytes\n");
}

test "a handle is 1 to 64 bytes of letters, digits and underscores" {
    const handle_max: [64]u8 = @splat('h');
    try expect_diagnostics("actor gate \"" ++ handle_max ++ "\"\n", "");
    try expect_diagnostics("actor gate \"" ++ handle_max ++ "h\"\n",
        \\a.krt:1:12: a handle is 1 to 64 bytes of [A-Za-z0-9_]
        \\
    );
    try expect_diagnostics("actor gate \"Market_Gate_2\"\n", "");
    try expect_diagnostics("actor gate \"Market Gate\"\n",
        \\a.krt:1:12: a handle is 1 to 64 bytes of [A-Za-z0-9_]
        \\
    );
    try expect_diagnostics("actor gate \"Tor\u{e9}\"\n",
        \\a.krt:1:12: a handle is 1 to 64 bytes of [A-Za-z0-9_]
        \\
    );
    try expect_diagnostics("actor gate \"\"\n",
        \\a.krt:1:12: a handle is 1 to 64 bytes of [A-Za-z0-9_]
        \\
    );
    try expect_diagnostics("character mara\n    | Mara\n    actor \"\"\nend character\n",
        \\a.krt:3:11: a handle is 1 to 64 bytes of [A-Za-z0-9_]
        \\
    );
}
