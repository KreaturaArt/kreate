//! What may stand at the end of a script's beginning: some places by hand, and every place of
//! the samples, where whatever stands there must be among it.

const std = @import("std");
const testing = std.testing;
const ast = @import("ast.zig");
const expected_module = @import("expected.zig");
const parser_testing = @import("parser_testing.zig");
const sample_testing = @import("sample_testing.zig");
const core = @import("core");
const Expected = expected_module.Expected;
const Parser = @import("parser.zig").Parser;

/// `NAMES`, `.` for items, the words, `end WORD`, the built-ins' classes, and what it says of
/// the names around.
fn write(writer: *std.Io.Writer, parser: *const Parser, expected: *const Expected) !void {
    const tree = parser.tree();
    if (expected.names != .none) try writer.print("{t} ", .{expected.names});
    if (expected.items) try writer.writeAll(". ");
    var words = expected.words.iterator();
    while (words.next()) |word| {
        if (word == .keyword_end and expected.end_word != null) {
            try writer.print("end-{s} ", .{expected.end_word.?.keyword().?});
        } else try writer.print("{s} ", .{word.keyword().?});
    }
    try write_builtins(writer, expected);
    if (expected.path) |path| {
        const end = tree.token_starts[path.last] + tree.token_text(path.last).len;
        try writer.print("of {s} ", .{tree.source[tree.token_starts[path.first]..end]});
    }
    if (expected.scope) |scope| try writer.print("in {s} ", .{tree.token_text(scope)});
}

/// The classes that are there whole, as `@value`, and the names of the other built-ins.
fn write_builtins(writer: *std.Io.Writer, expected: *const Expected) !void {
    for (std.enums.values(core.builtins.Class)) |class| {
        var count: u32 = 0;
        var expected_count: u32 = 0;
        for (core.builtins.builtins, 0..) |builtin, id| {
            if (builtin.class != class) continue;
            count += 1;
            expected_count += @intFromBool(expected.builtins.isSet(id));
        }
        if (expected_count == count) try writer.print("@{t} ", .{class});
        if (expected_count == count) continue;
        for (core.builtins.builtins, 0..) |builtin, id| {
            if (builtin.class != class or !expected.builtins.isSet(id)) continue;
            try writer.print("{s} ", .{builtin.name});
        }
    }
}

const operators = "and has lacks or";
const value = "value . not @value";
const rows = "finish go if @routine @variation";
const declarations = "actor area character enum extern function on routine var";
const cue = "area a\ncue c\n";

test "what may stand at the end of a script's beginning" {
    const cases = [_][2][]const u8{
        .{ "", declarations },
        .{ "# tag\n", declarations },
        .{ "extern ", "function routine" },
        .{ "var ", "" },
        .{ "var x = ", value },
        .{ "var x = 1 ", operators },
        .{ "var x = 1\n", declarations },
        .{ "var x = (1 + ", value },
        .{ "var x = (1 ", operators },
        .{ "var x = [.a, ", value },
        .{ "var x = f(@min(1, 2), ", value },
        .{ "var x = @times(", "history" },
        .{ "enum E: ", "" },
        .{ "function f(a", "in f" },
        .{ "function f(a: ", "parameter_type . in f" },
        .{ "function f(a, ", "in f" },
        .{ "function f(a) ", "if in f" },
        .{ "function f(a) = ", value ++ " in f" },
        .{ "function f(a) if a: 1\n", "else in f" },
        .{ "function f(a) if a: 1\nelse ", "if in f" },
        .{ "function f(a) if a: 1\nelse: 1\n", "end-function in f" },
        .{ "extern routine r(a) ", "@header_word in r" },
        .{ "actor gate \"Gate\"\n", declarations },
        .{ "on ", "event" },
        .{ "on use(", "actor ." },
        .{ "on use(gate, ", "." },
        .{ "on use(gate, .lamp): ", "area" },
        .{ "on talk: a ", "or" },
        .{ "on talk: a or ", "area" },
        .{ "area ", "" },
        .{ "area a ", "bark @shuffle @play_word in a" },
        .{ "area a bark ", "@shuffle in a" },
        .{ "area a\n", "cue end-area var in a" },
        .{ "area a\ncue c ", "again once side in a" },
        .{ "area a\ncue c side ", "again in a" },
        .{ "area a\ncue c\nend cue\n", "cue end-area in a" },
        .{ "area a\ncue c\nend ", "cue in a" },
        .{ "character c\n| C\n", "actor cue end-character on var in c" },
        .{ "character c\n| C\non talk: a\n", "cue end-character on var in c" },
        .{ cue, "row ask do end-cue finish go if needs say with @routine @variation in a" },
        .{ cue ++ "| A\n", "row ask do end-cue finish go if say with @routine @variation in a" },
        .{ cue ++ "with b\n", "do end-cue say with in a" },
        .{ cue ++ "with ", "side_cue in a" },
        .{ cue ++ "with b, ", "side_cue in a" },
        .{ cue ++ "needs ", value ++ " in a" },
        .{ cue ++ "needs\n    ", value ++ " in a" },
        .{ cue ++ "go ", "area in a" },
        .{ cue ++ "go b.c(", "setting of b.c in a" },
        .{ cue ++ "go b(d = 1, ", "setting of b in a" },
        .{ cue ++ "go b(d = ", value ++ " in a" },
        .{ cue ++ "x + ", value ++ " in a" },
        .{ cue ++ "x + 1 ", "in a" },
        .{ cue ++ "@reset(", "folder in a" },
        .{ cue ++ "b.mara: (", "tone of b.mara in a" },
        .{ cue ++ "if x: ", "row finish go @routine in a" },
        .{ cue ++ "if x ", operators ++ " in a" },
        .{ cue ++ "if x: | A\nelse ", "if in a" },
        .{ cue ++ "do ", "again once in a" },
        .{ cue ++ "do b ", "again once in a" },
        .{ cue ++ "ask\n", "do end-ask say in a" },
        // What broke before the cursor on its line says nothing of what comes there.
        .{ cue ++ "x = ) ", "any . in a" },
        // A line that isn't whole yet leaves the next one alone.
        .{ "area a\nvar x\n", "cue end-area var in a" },
    };
    for (cases) |case| {
        errdefer std.debug.print("at the end of\n{s}\n", .{case[0]});
        var parser = try parser_testing.parser_for(case[0]);
        const expected = try expected_module.at_end(&parser);
        try expect_written(case[1], &parser, &expected);
    }
}

fn expect_written(text: []const u8, parser: *const Parser, expected: *const Expected) !void {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try write(&writer, parser, expected);
    try testing.expectEqualStrings(text, std.mem.trimEnd(u8, writer.buffered(), " "));
}

test "an option may be followed by what follows it in its cue" {
    const cases = [_][2][]const u8{
        .{ "do ? D\n", "also-less" },
        .{ "do ? D\nwants x\nelse: | No.\n", "refusal" },
        .{ "do ? D\nif x: | A\n", "group" },
        .{ "do ? D\nif x: | A\nelse: | B\n", "last" },
    };
    const wanted = [_][]const u8{
        "row ask do else end-cue finish go if needs say wants with",
        "row also ask do end-cue finish go if say with",
        "row also ask do else end-cue finish go if say with",
        "row also ask do end-cue finish go if say with",
    };
    for (cases, wanted) |case, words| {
        errdefer std.debug.print("{s}\n", .{case[1]});
        var buffer: [256]u8 = undefined;
        const source = try std.fmt.bufPrint(&buffer, "{s}{s}", .{ cue, case[0] });
        var parser = try parser_testing.parser_for(source);
        const expected = try expected_module.at_end(&parser);
        var text: [256]u8 = undefined;
        const all = try std.fmt.bufPrint(&text, "{s} @routine @variation in a", .{words});
        try expect_written(all, &parser, &expected);
    }
}

test "what may stand in an inline form's code" {
    const first = "value . if not @value @text_form @variation @marker in a";
    const cases = [_][2][]const u8{
        .{ "| A {", first },                   .{ "do ? A {", first },
        .{ "| A {x ", operators ++ " in a" },  .{ "| {if ", value ++ " in a" },
        .{ "| {if x ", operators ++ " in a" }, .{ "| {@plural(", value ++ " in a" },
        .{ "| {@times(", "history in a" },     .{ "| {if x: a / {", first },
        .{ "| {) ", "any . in a" },
    };
    for (cases) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        var buffer: [256]u8 = undefined;
        const source = try std.fmt.bufPrint(&buffer, "{s}{s}", .{ cue, case[0] });
        var parser = try parser_testing.parser_for(source);
        const outer = try expected_module.at_end(&parser);
        const start: u32 = @intCast(std.mem.findScalarLast(u8, source, '{').? + 1);
        const expected = try expected_module.in_head(&parser, start, &outer);
        try expect_written(case[1], &parser, &expected);
    }
}

/// Whether the token at `token` of `tree` is a name that the script declares there, or goes on
/// the path before it: nothing is expected of either.
fn is_passed_over(tree: *const ast.Ast, token: u32) bool {
    if (token == 0) return false;
    const before = tree.token_tags[token - 1];
    if (before == .end_of_file) return false;
    const is_joined = tree.token_starts[token - 1] + tree.token_text(token - 1).len ==
        tree.token_starts[token];
    if (tree.token_tags[token] == .dot_name) {
        if (is_joined and (before == .identifier or before == .dot_name)) return true;
        // An enum's own items.
        const line = tree.source[0..tree.token_starts[token]];
        const start = if (std.mem.findScalarLast(u8, line, '\n')) |at| at + 1 else 0;
        return std.mem.startsWith(u8, line[start..], "enum ");
    }
    if (tree.token_tags[token] != .identifier) return false;
    // A parameter: a comma, or its function's or routine's name, stands before it.
    const line = tree.source[0..tree.token_starts[token]];
    const line_start = if (std.mem.findScalarLast(u8, line, '\n')) |at| at + 1 else 0;
    const is_header = for ([_][]const u8{ "function ", "routine ", "extern " }) |word| {
        if (std.mem.startsWith(u8, line[line_start..], word)) break true;
    } else false;
    if (is_header and std.mem.findScalar(u8, line[line_start..], ')') == null and
        before != .colon) return true;
    return switch (before) {
        .keyword_var, .keyword_enum, .keyword_function, .keyword_routine => true,
        .keyword_area, .keyword_character, .keyword_actor, .keyword_cue => true,
        .keyword_do, .keyword_say => true,
        else => false,
    };
}

fn has_token(tree: *const ast.Ast, token: u32, expected: *const Expected) bool {
    const text = tree.token_text(token);
    switch (tree.token_tags[token]) {
        .identifier => return expected.names != .none,
        .dot_name => return expected.items,
        .builtin => return expected.builtins.isSet(core.builtins.ids.get(text).?),
        else => |tag| {
            if (tag.keyword() == null) return true;
            if (tag != .keyword_end) return expected.words.contains(tag);
            const word = expected.end_word orelse return false;
            return expected.words.contains(tag) and word == tree.token_tags[token + 1];
        },
    }
}

test "what stands in the samples may stand there" {
    var storage: parser_testing.Storage = undefined;
    for (try sample_testing.load_samples()) |sample| {
        var parser: Parser = try .init(sample.text, storage.buffers(sample.text.len));
        _ = try parser.parse_file();
        const tree = parser.tree();
        // Where the inline form's code starts that a token is in, after the file's own tokens.
        var head: ?u32 = null;
        for (0..parser.token_count) |position| {
            const token: u32 = @intCast(position);
            const start = tree.token_starts[token];
            if (tree.token_tags[token] == .end_of_file) {
                head = null;
                continue;
            }
            const is_inline = token >= parser.file_token_count;
            if (is_inline) head = head orelse start;
            if (is_passed_over(&tree, token)) continue;
            var beginning = try parser_testing.parser_for(sample.text[0..start]);
            var expected = try expected_module.at_end(&beginning);
            if (head) |at| expected = try expected_module.in_head(&beginning, at, &expected);
            if (has_token(&tree, token, &expected)) continue;
            std.debug.print("{s}: '{s}' after\n{s}\n", .{
                sample.path, tree.token_text(token), sample.text[start -| 200..start],
            });
            return error.TestUnexpectedResult;
        }
    }
}
