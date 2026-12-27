//! unit_names.zig's tests: each name rule, what it leaves to the linker, and its messages.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const limits = @import("core").limits;
const build_testing = @import("unit_build_testing.zig");
const unit_names = @import("unit_names.zig");

const expect_diagnostics = build_testing.expect_diagnostics;

test "a name twice in one scope, in each kind of scope" {
    try expect_diagnostics("var a = 1\nfunction a = 2\n", "a.krt:2:10: 'a' is already " ++
        "declared in this folder, at 1:5\n");
    try expect_diagnostics("function f(x, x) = x\n", "a.krt:1:15: 'x' is already declared " ++
        "in function 'f', at 1:12\n");
    try expect_diagnostics(
        \\character mara
        \\    | Mara
        \\    var aside = 1
        \\    cue aside side
        \\    end cue
        \\end character
        \\
    , "a.krt:4:9: 'aside' is already declared in character 'mara', at 3:9\n");
    // Options of two cues, and of two asks, share their area.
    try expect_diagnostics(
        \\area pier
        \\    cue a
        \\        do look ? Look
        \\    end cue
        \\    cue b
        \\        ask
        \\            do look ? Look again
        \\        end ask
        \\    end cue
        \\end area
        \\
    , "a.krt:7:16: 'look' is already declared in area 'pier', at 3:12\n");
}

test "names in different scopes, actors and answers are no duplicates here" {
    // Shadowing is the linker's to report (spec §3.2.1), and so are an actor's handle and
    // one answer per event and key (§4.10.3, §4.11.3).
    try expect_diagnostics(
        \\var coins = 1
        \\function f(coins) = coins
        \\area pier
        \\    var coins = 2
        \\end area
        \\character mara
        \\    | Mara
        \\    actor "Mara"
        \\    on talk: pier
        \\    on talk: pier
        \\end character
        \\actor gate "Mara"
        \\enum Room: .pier
        \\
    , "");
}

test "the item namespace: enums and items of one file, apart from other names" {
    try expect_diagnostics(
        \\enum Lamp: .dark, .lit
        \\enum Light: .lit
        \\enum dark: .Lamp
        \\var Lamp = .dark
        \\
    ,
        \\a.krt:2:13: '.lit' is already an item of enum 'Lamp', at 1:19
        \\a.krt:3:6: '.dark' is already an item of enum 'Lamp', at 1:12
        \\a.krt:3:12: '.Lamp' is already an enum, at 1:6
        \\
    );
}

test "true and false can't be declared, but @\"true\" and the item .true can" {
    try expect_diagnostics(
        \\var true = 1
        \\area false
        \\end area
        \\
    ,
        \\a.krt:1:5: a name can't be 'true': write @"true" or another name
        \\a.krt:2:6: a name can't be 'false': write @"false" or another name
        \\
    );
    // `@"true"` is the name `true`, without the truth value (spec §2.5).
    try expect_diagnostics("var @\"true\" = 2\nenum Truth: .true, .false\n", "");
}

test "items count on from the item before, and a repeated value is an error" {
    try expect_diagnostics("enum Tide: .a = 5, .b, .c = 6, .d = -1, .e, .f = 0\n",
        \\a.krt:1:24: '.c' has the value 6, as '.b' has, at 1:20
        \\a.krt:1:45: '.f' has the value 0, as '.e' has, at 1:41
        \\
    );
}

test "an item's value is a 32-bit whole number, written or counted" {
    try expect_diagnostics("enum A: .a = 2147483647, .b = -2147483648\n", "");
    try expect_diagnostics("enum A: .a = 2147483648, .b, .c = 1, .d\n",
        \\a.krt:1:9: an item's value is a whole number, from -2147483648 to 2147483647
        \\
    );
    try expect_diagnostics("enum A: .a = 2147483647, .b, .c\n",
        \\a.krt:1:26: an item's value is a whole number, from -2147483648 to 2147483647
        \\
    );
    try expect_diagnostics("enum A: .a = -2147483649\n",
        \\a.krt:1:9: an item's value is a whole number, from -2147483648 to 2147483647
        \\
    );
}

test "an enum holds at most 1024 items" {
    const head = "enum Many: ";
    var buffer: [head.len + 8 * (limits.items_per_enum_max + 1)]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try writer.writeAll(head);
    for (0..limits.items_per_enum_max + 1) |index| {
        if (index > 0) try writer.writeAll(", ");
        try writer.print(".i{d}", .{index});
    }
    try writer.writeAll("\n");
    try expect_diagnostics(writer.buffered(), "a.krt:1:6: enum 'Many' has more than 1024 " ++
        "items\n");
}

test "a long name is cut in a message, at a code point" {
    // 40 two-byte code points, 80 bytes: cut to 30 of them, which end before byte 61.
    var source_buffer: [256]u8 = undefined;
    var source: std.Io.Writer = .fixed(&source_buffer);
    var expected_buffer: [256]u8 = undefined;
    var expected: std.Io.Writer = .fixed(&expected_buffer);
    try expected.writeAll("a.krt:2:5: '");
    for (0..2) |line| {
        try source.writeAll("var @\"");
        for (0..40) |_| try source.writeAll("ä");
        try source.print("\" = {d}\n", .{line});
    }
    for (0..30) |_| try expected.writeAll("ä");
    try expected.writeAll("...' is already declared in this folder, at 1:5\n");
    try testing.expect(30 * 2 <= unit_names.quoted_name_bytes_max - 3);
    try expect_diagnostics(source.buffered(), expected.buffered());
}
