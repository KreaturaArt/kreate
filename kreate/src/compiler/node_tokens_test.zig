//! The bytes a node stands on (node_tokens.zig). That a node's hold its children's is checked
//! of every tree the parser's tests make (`parser_testing.check_tree`), and here of the samples'.

const std = @import("std");
const testing = std.testing;
const ast = @import("ast.zig");
const node_tokens = @import("node_tokens.zig");
const sample_testing = @import("sample_testing.zig");
const testing_support = @import("parser_testing.zig");

const Case = struct { ast.Node.Tag, []const u8 };

/// Parses `source` and checks the bytes of the first node of each case's tag.
fn expect_spans(source: []const u8, cases: []const Case) !void {
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    const tree = parser.tree();
    testing_support.check_tree(&tree);
    for (cases) |case| {
        const tag, const expected = case;
        const index = std.mem.indexOfScalar(ast.Node.Tag, tree.node_tags, tag) orelse {
            std.debug.print("no {t} in\n{s}\n", .{ tag, source });
            return error.TestUnexpectedResult;
        };
        const span = node_tokens.span_of(&tree, @intCast(index));
        try testing.expectEqualStrings(expected, source[span.start..span.end]);
    }
}

test "declarations, from their first word to their last" {
    try expect_spans("var a = -(b.c + 1) // x\n", &.{
        .{ .root, "var a = -(b.c + 1)" }, .{ .@"var", "var a = -(b.c + 1)" },
        .{ .negate, "-(b.c + 1)" },       .{ .grouped, "(b.c + 1)" },
        .{ .add, "b.c + 1" },             .{ .path, "b.c" },
    });
    try expect_spans("enum A: .x = - 3, .y\nactor lamp \"L\"\n", &.{
        .{ .@"enum", "enum A: .x = - 3, .y" }, .{ .enum_item, ".x = - 3" },
        .{ .prop, "actor lamp \"L\"" },
    });
    try expect_spans("extern function f(a: .A, b)\n = f(1, 2)", &.{
        .{ .function, "extern function f(a: .A, b)\n = f(1, 2)" },
        .{ .parameter, "a: .A" },
        .{ .call, "f(1, 2)" },
    });
    try expect_spans("function f\nif a: 1\nelse if b: @min()\nelse: 2\nend function\n", &.{
        .{ .function_table, "function f\nif a: 1\nelse if b: @min()\nelse: 2\nend function" },
        .{ .table_arm, "if a: 1" },
        .{ .builtin_call, "@min()" },
    });
    const pip = "character pip\n| Pip\nactor \"P\"\non tap(a.b, .c): x or y.z\nend character";
    try expect_spans(pip, &.{
        .{ .character, pip },
        .{ .actor, "actor \"P\"" },
        .{ .answer, "on tap(a.b, .c): x or y.z" },
        .{ .answer_key, "(a.b, .c)" },
    });
}

test "routines and their headers" {
    try expect_spans("extern routine r(b: int(-1, 9), a)\nvar b = 1", &.{
        .{ .routine, "extern routine r(b: int(-1, 9), a)" },
        .{ .parameter, "b: int(-1, 9)" },
    });
    try expect_spans("extern routine r(a: int) @wait\nvar b = 1", &.{
        .{ .routine, "extern routine r(a: int) @wait" },
    });
    try expect_spans("extern routine r()\n/// note\nroutine s\nend routine", &.{
        .{ .routine, "extern routine r()\n/// note" },
    });
    try expect_spans("routine s\nend routine", &.{.{ .routine, "routine s\nend routine" }});
    // The word is an error, and the routine still has its end.
    try expect_spans("routine s @wait end routine", &.{
        .{ .routine, "routine s @wait end routine" },
    });
}

test "blocks end with their word, options with their last line" {
    const source =
        \\area road bark
        \\    cue off side again
        \\        do go_on once
        \\            ? Walk on
        \\            # quiet
        \\        say again
        \\            ? Hello
        \\            wants a
        \\            else: | No.
        \\                also: finish
        \\            ask
        \\                do ? Yes
        \\            end ask
        \\        with b, c.d
        \\    end cue
        \\    cue empty side again
        \\    end cue
        \\end area
    ;
    try expect_spans(source, &.{
        .{ .area, source },
        .{ .option, "do go_on once\n            ? Walk on\n            # quiet" },
        .{ .wants, "wants a" },
        .{ .refusal, "else: | No.\n                also: finish" },
        .{ .ask, "ask\n                do ? Yes\n            end ask" },
        .{ .join, "with b, c.d" },
    });
    try expect_spans("area a @event\nend area", &.{.{ .area, "area a @event\nend area" }});
    try expect_spans("cue", &.{});
}

test "rows, from the path before their operator" {
    const row = "area a cue b\n{s}\nend cue end area";
    const cases = [_]struct { []const u8, ast.Node.Tag }{
        .{ "| One\n# tag\n| Two {a + 1}\n/// note", .text_run },
        .{ "pip.x: (sad) | Oh.\n# tag", .spoken },
        .{ "a.b = [.x, .y]", .effect_set },
        .{ "a.b + 2 * c", .effect_add },
        .{ "f()", .call },
        .{ "go x.y", .go },
        .{ "go x.y(a = 1, b = [])", .go },
        .{ "if a: finish\nelse if b: | B.\nalso: x()\nelse: go c", .if_group },
        .{ "@stopping: | A.\nelse: | B.", .variation },
    };
    var buffer: [256]u8 = undefined;
    for (cases) |case| {
        const text, const tag = case;
        const source = try std.fmt.bufPrint(&buffer, row, .{text});
        try expect_spans(source, &.{.{ tag, text }});
    }
    try expect_spans("area a cue b if x: finish else if y: finish end cue end area", &.{
        .{ .branch, "if x: finish" }, .{ .finish, "finish" },
    });
}

test "the heads of a line stand on its bytes" {
    try expect_spans("area a cue b\n| {a.b * 2} {@plural(n): x} {@em: y} {if not c: z}", &.{
        .{ .multiply, "a.b * 2" }, .{ .form_builtin, "@plural(n)" }, .{ .form_if, "if not c" },
    });
    try expect_spans("area a cue b\n| {@em: y}", &.{.{ .form_builtin, "@em" }});
}

test "a block with a broken line, or without its end" {
    const broken =
        \\area road
        \\    cue off
        \\        do
        \\            go x )) y
        \\    end cue
        \\end area
    ;
    try expect_spans(broken, &.{ .{ .area, broken }, .{ .option, "do\n            go x" } });
    try expect_spans("extern routine r(a: x)\nvar b = 1", &.{.{ .routine, "extern routine" }});
    try expect_spans("area a\ncue b\n| Hi\narea c\nend area", &.{
        .{ .area, "area a\ncue b\n| Hi" }, .{ .cue, "cue b\n| Hi" },
    });
    const both = "area a\ncue b\n+ x\nend area";
    try expect_spans(both, &.{.{ .area, both }});
}

test "every node of the samples holds its children" {
    for (try sample_testing.load_samples()) |sample| {
        var parser = try testing_support.parser_for(sample.text);
        _ = try parser.parse_file();
        testing_support.check_tree(&parser.tree());
    }
}
