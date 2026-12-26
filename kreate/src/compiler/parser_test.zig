//! parser.zig's tests: the shape of expressions as s-expressions (precedence, paths, items,
//! sets, calls, built-ins), inline heads, every syntax error once at its token, the nesting
//! limit, full buffers, and a fuzz target.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const Parser = parser_module.Parser;
const line_text = @import("line_text.zig");
const tokenizer = @import("tokenizer.zig");
const limits = core.limits;
const none = ast.none;

const tokens_max = 8192;

const Storage = struct {
    token_tags: [tokens_max]tokenizer.Tag = undefined,
    token_starts: [tokens_max]u32 = undefined,
    node_tags: [tokens_max]ast.Node.Tag = undefined,
    node_main_tokens: [tokens_max]u32 = undefined,
    node_data: [tokens_max]ast.Node.Data = undefined,
    extra_data: [2 * tokens_max]u32 = undefined,
    errors: [tokens_max]ast.Error = undefined,
    scratch: [tokens_max]u32 = undefined,

    fn buffers(storage: *Storage) parser_module.Buffers {
        return .{
            .token_tags = &storage.token_tags,
            .token_starts = &storage.token_starts,
            .node_tags = &storage.node_tags,
            .node_main_tokens = &storage.node_main_tokens,
            .node_data = &storage.node_data,
            .extra_data = &storage.extra_data,
            .errors = &storage.errors,
            .scratch = &storage.scratch,
        };
    }
};

var static_storage: Storage = .{};
var pieces_buffer: [limits.line_token_bytes_max]line_text.Piece = undefined;
var children_buffer: [tokens_max]u32 = undefined;

/// A node's child nodes, in order.
fn children(tree: *const ast.Ast, index: ast.NodeIndex) []const u32 {
    const node = tree.node(index);
    const data = node.data;
    var count: u32 = 0;
    if (node.tag.is_binary()) {
        children_buffer[0] = data.lhs;
        children_buffer[1] = data.rhs;
        count = 2;
    }
    switch (node.tag) {
        .negate, .not, .grouped, .form_if, .call => {
            children_buffer[0] = data.lhs;
            count = 1;
        },
        else => {},
    }
    const list: u32 = switch (node.tag) {
        .call => data.rhs,
        .builtin_call, .set, .form_builtin => data.lhs,
        else => none,
    };
    if (list != none) {
        for (tree.list(list)) |item| {
            children_buffer[count] = item;
            count += 1;
        }
    }
    return children_buffer[0..count];
}

const Entry = union(enum) { node: ast.NodeIndex, close };

/// The subtree at `root` as an s-expression: `(+ a (* b c))`. Leaves are their text; paths
/// and items join their tokens.
fn render(tree: *const ast.Ast, root: ast.NodeIndex, buffer: []u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    var stack: core.BoundedStack(Entry, 1024) = .{};
    try stack.push(.{ .node = root });
    var first = true;
    while (stack.pop()) |entry| {
        const index = switch (entry) {
            .close => {
                try writer.writeByte(')');
                continue;
            },
            .node => |index| index,
        };
        if (!first) try writer.writeByte(' ');
        first = false;
        const node = tree.node(index);
        switch (node.tag) {
            .path, .item => {
                for (node.main_token..node.data.lhs + 1) |token| {
                    try writer.writeAll(tree.token_text(@intCast(token)));
                }
                continue;
            },
            .integer, .float, .string => {
                try writer.writeAll(tree.token_text(node.main_token));
                continue;
            },
            .form_builtin => if (node.data.lhs == none) {
                try writer.writeAll(tree.token_text(node.main_token));
                continue;
            },
            else => {},
        }
        const label = switch (node.tag) {
            .grouped => "paren",
            .call => "call",
            .set => "set",
            .form_if => "if",
            .root => "root",
            else => tree.token_text(node.main_token),
        };
        try writer.print("({s}", .{label});
        try stack.push(.close);
        const items = children(tree, index);
        var position = items.len;
        while (position > 0) {
            position -= 1;
            try stack.push(.{ .node = items[position] });
        }
    }
    return writer.buffered();
}

/// The tag of the token the parser stands at.
fn next_tag(parser: *const Parser) tokenizer.Tag {
    return static_storage.token_tags[parser.token_index];
}

fn print_errors(tree: *const ast.Ast) void {
    for (tree.errors) |failure| {
        const start = tree.token_starts[failure.token];
        std.debug.print("{s}: {t} at {d}\n", .{ tree.source, failure.tag, start });
    }
}

fn expect_expression(source: []const u8, expected: []const u8) !void {
    var parser = try Parser.init(source, static_storage.buffers());
    const node = parser.parse_expression() catch |failure| {
        print_errors(&parser.tree());
        return failure;
    };
    try testing.expectEqual(tokenizer.Tag.end_of_file, next_tag(&parser));
    var buffer: [1024]u8 = undefined;
    try testing.expectEqualStrings(expected, try render(&parser.tree(), node, &buffer));
}

test "precedence and associativity" {
    try expect_expression(
        "a or b and not c == d + e * -f",
        "(or a (and b (not (== c (+ d (* e (- f)))))))",
    );
    try expect_expression("a - b - c", "(- (- a b) c)");
    try expect_expression("a / b * c", "(* (/ a b) c)");
    try expect_expression("a or b or c", "(or (or a b) c)");
    try expect_expression("not a and b", "(and (not a) b)");
    try expect_expression("not not a == b", "(not (not (== a b)))");
    try expect_expression("- - a * b", "(* (- (- a)) b)");
    try expect_expression("-a + b", "(+ (- a) b)");
    try expect_expression("a has .x or a lacks .y", "(or (has a .x) (lacks a .y))");
    try expect_expression("(a or b) and c", "(and (paren (or a b)) c)");
    try expect_expression("(a < b) == c", "(== (paren (< a b)) c)");
    try expect_expression("a == b and c != d", "(and (== a b) (!= c d))");
    try expect_expression("a <= b or a >= c", "(or (<= a b) (>= a c))");
    try expect_expression("1 + 2.5 * \"x\"", "(+ 1 (* 2.5 \"x\"))");
    try expect_expression("a and not b or c", "(or (and a (not b)) c)");
}

test "paths, items, sets, calls and built-ins" {
    try expect_expression("market.wren", "market.wren");
    try expect_expression("market .wren", "market.wren");
    try expect_expression("true", "true");
    try expect_expression(".Clue.moth.power", ".Clue.moth.power");
    try expect_expression("[]", "(set)");
    try expect_expression("[.a, b + 1, [c]]", "(set .a (+ b 1) (set c))");
    try expect_expression("f()", "(call f)");
    try expect_expression("market.talk(x, y.z)", "(call market.talk x y.z)");
    try expect_expression("f(g(h(1)))", "(call f (call g (call h 1)))");
    try expect_expression("f(a or b, not c)", "(call f (or a b) (not c))");
    try expect_expression("@times(booth) + 1", "(+ (@times booth) 1)");
    try expect_expression("@turns()", "(@turns)");
    try expect_expression("@mod(a, -b)", "(@mod a (- b))");
    try expect_expression("known != []", "(!= known (set))");
    try expect_expression(".Clue - known", "(- .Clue known)");
}

test "an expression ends at the first token that can't continue it" {
    var parser = try Parser.init("a + b c, d\n| text", static_storage.buffers());
    var buffer: [64]u8 = undefined;
    const first = try parser.parse_expression();
    try testing.expectEqualStrings("(+ a b)", try render(&parser.tree(), first, &buffer));
    const second = try parser.parse_expression();
    try testing.expectEqualStrings("c", try render(&parser.tree(), second, &buffer));
    try testing.expectEqual(tokenizer.Tag.comma, next_tag(&parser));
    parser.token_index += 1;
    _ = try parser.parse_expression();
    try testing.expectEqual(tokenizer.Tag.prose, next_tag(&parser));
    try testing.expectEqual(@as(usize, 0), parser.tree().errors.len);
}

/// The inline heads of the line token that `source` is, parsed in order.
fn parse_heads(parser: *Parser, nodes: []ast.NodeIndex) ![]const ast.NodeIndex {
    const source = parser.source;
    const result = line_text.scan(source, 0, @intCast(source.len), .prose, &pieces_buffer);
    assert(result.@"error" == null);
    var count: u32 = 0;
    for (result.pieces) |piece| {
        const kind: parser_module.InlineHeadKind = switch (piece.tag) {
            .expression_head => .expression,
            .form_head => .form,
            else => continue,
        };
        nodes[count] = try parser.parse_inline_head(kind, piece.start, piece.end);
        count += 1;
    }
    return nodes[0..count];
}

test "inline heads" {
    const source = "| A {coins + 1} {@times(booth) + 1}{if day == 1: x}{@em: y}" ++
        "{@plural(n): a / b}{@pause(0.5)}{@em(): z}{ \"}\" }";
    const expected = [_][]const u8{
        "(+ coins 1)", "(+ (@times booth) 1)", "(if (== day 1))", "@em",
        "(@plural n)", "(@pause 0.5)",         "(@em)",           "\"}\"",
    };
    var parser = try Parser.init(source, static_storage.buffers());
    var nodes: [16]ast.NodeIndex = undefined;
    const heads = try parse_heads(&parser, &nodes);
    try testing.expectEqual(expected.len, heads.len);
    const tree = parser.tree();
    var buffer: [128]u8 = undefined;
    for (heads, expected) |node, text| {
        try testing.expectEqualStrings(text, try render(&tree, node, &buffer));
        // Head tokens follow the file's, in the same arrays.
        try testing.expect(tree.node(node).main_token >= parser.file_token_count);
    }
    // The file's token stream is where it was: its one PROSE token.
    try testing.expectEqual(@as(u32, 0), parser.token_index);
    try testing.expectEqual(@as(u32, 2), parser.file_token_count);
    try testing.expectEqual(@as(usize, 0), tree.errors.len);
}

fn nested(comptime open: u8, comptime depth: u32, comptime close: ?u8) []const u8 {
    comptime {
        const closers = if (close == null) 0 else depth;
        var text: [depth + 1 + closers]u8 = undefined;
        @memset(text[0..depth], open);
        text[depth] = 'a';
        if (close) |byte| @memset(text[depth + 1 ..], byte);
        const final = text;
        return &final;
    }
}

test "nesting: 32 deep reads" {
    const sources = [_][]const u8{
        comptime nested('(', 32, ')'),
        comptime nested('[', 32, ']'),
        comptime nested('-', 32, null),
        comptime nested('(', 16, null) ++ nested('-', 16, null) ++ "))))))))))))))))",
        "not " ++ comptime nested('(', 31, ')'),
    };
    for (sources) |source| {
        var parser = try Parser.init(source, static_storage.buffers());
        _ = parser.parse_expression() catch |failure| {
            print_errors(&parser.tree());
            return failure;
        };
        try testing.expectEqual(tokenizer.Tag.end_of_file, next_tag(&parser));
    }
}

const Where = enum { file, expression_head, form_head };

const ErrorCase = struct {
    source: []const u8,
    where: Where,
    tag: ast.Error.Tag,
    /// The byte offset of the error's token.
    offset: u32,
};

const error_cases = [_]ErrorCase{
    .{ .source = "a +", .where = .file, .tag = .expected_expression, .offset = 3 },
    .{ .source = "end", .where = .file, .tag = .expected_expression, .offset = 0 },
    .{ .source = "()", .where = .file, .tag = .expected_expression, .offset = 1 },
    .{ .source = "f(a,)", .where = .file, .tag = .expected_expression, .offset = 4 },
    .{ .source = "[a,]", .where = .file, .tag = .expected_expression, .offset = 3 },
    .{ .source = "a == not b", .where = .file, .tag = .expected_expression, .offset = 5 },
    .{ .source = "- not a", .where = .file, .tag = .expected_expression, .offset = 2 },
    .{ .source = "a < b < c", .where = .file, .tag = .chained_comparison, .offset = 6 },
    .{ .source = "a == b + 1 != c", .where = .file, .tag = .chained_comparison, .offset = 11 },
    .{ .source = "not a has b lacks c", .where = .file, .tag = .chained_comparison, .offset = 12 },
    .{ .source = "(a b)", .where = .file, .tag = .expected_paren_right, .offset = 3 },
    .{ .source = "(a, b)", .where = .file, .tag = .expected_paren_right, .offset = 2 },
    .{ .source = "(a]", .where = .file, .tag = .expected_paren_right, .offset = 2 },
    .{ .source = "f(a b)", .where = .file, .tag = .expected_comma_or_paren_right, .offset = 4 },
    .{ .source = "@f(a]", .where = .file, .tag = .expected_comma_or_paren_right, .offset = 4 },
    .{ .source = "[a b]", .where = .file, .tag = .expected_comma_or_bracket_right, .offset = 3 },
    .{ .source = "[a)", .where = .file, .tag = .expected_comma_or_bracket_right, .offset = 2 },
    .{ .source = "@em + 1", .where = .file, .tag = .expected_arguments, .offset = 4 },
    .{ .source = "(a $", .where = .file, .tag = .invalid_token, .offset = 3 },
    .{ .source = "a + 1e3", .where = .file, .tag = .invalid_token, .offset = 4 },
    .{
        .source = nested('(', 33, ')'),
        .where = .file,
        .tag = .nesting_too_deep,
        .offset = 32,
    },
    .{
        .source = nested('-', 33, null),
        .where = .file,
        .tag = .nesting_too_deep,
        .offset = 32,
    },
    .{
        .source = "f" ++ nested('(', 33, ')'),
        .where = .file,
        .tag = .nesting_too_deep,
        .offset = 33,
    },
    .{ .source = "| {a b}", .where = .expression_head, .tag = .expected_brace_right, .offset = 5 },
    .{ .source = "| {a, b}", .where = .expression_head, .tag = .expected_brace_right, .offset = 4 },
    .{ .source = "| {if c}", .where = .expression_head, .tag = .expected_expression, .offset = 3 },
    .{ .source = "| {coins: x}", .where = .form_head, .tag = .expected_form_head, .offset = 3 },
    .{
        .source = "| {@plural(n) + 1: x}",
        .where = .form_head,
        .tag = .expected_colon,
        .offset = 14,
    },
    .{ .source = "| {if a b: x}", .where = .form_head, .tag = .expected_colon, .offset = 8 },
    .{ .source = "| {if: x}", .where = .form_head, .tag = .expected_expression, .offset = 5 },
    .{
        .source = "| {@em(a b): x}",
        .where = .form_head,
        .tag = .expected_comma_or_paren_right,
        .offset = 9,
    },
};

/// Parses the case's expression, or its line's first inline head.
fn parse_case(parser: *Parser, case: ErrorCase) parser_module.ParseError!ast.NodeIndex {
    if (case.where == .file) return parser.parse_expression();
    const source = case.source;
    const result = line_text.scan(source, 0, @intCast(source.len), .prose, &pieces_buffer);
    assert(result.@"error" == null);
    for (result.pieces) |piece| {
        if (piece.tag == .expression_head or piece.tag == .form_head) {
            const kind: parser_module.InlineHeadKind =
                if (case.where == .form_head) .form else .expression;
            assert((piece.tag == .form_head) == (kind == .form));
            return parser.parse_inline_head(kind, piece.start, piece.end);
        }
    }
    unreachable;
}

test "every syntax error once, at its token" {
    var seen: [@typeInfo(ast.Error.Tag).@"enum".field_names.len]bool = @splat(false);
    for (error_cases) |case| {
        var parser = try Parser.init(case.source, static_storage.buffers());
        const result = parse_case(&parser, case);
        const tree = parser.tree();
        if (result != error.SyntaxError or tree.errors.len != 1 or
            tree.errors[0].tag != case.tag or
            tree.token_starts[tree.errors[0].token] != case.offset)
        {
            std.debug.print("{s}: expected {t} at {d}\n", .{ case.source, case.tag, case.offset });
            print_errors(&tree);
            return error.TestUnexpectedResult;
        }
        if (case.where == .file) {
            // The parser stands at the error's token.
            try testing.expectEqual(tree.errors[0].token, parser.token_index);
        }
        seen[@backingInt(case.tag)] = true;
    }
    for (seen, 0..) |found, index| {
        if (!found) {
            const tag: ast.Error.Tag = @fromBackingInt(@intCast(index));
            std.debug.print("no case for {t}\n", .{tag});
            return error.TestMissingCase;
        }
    }
}

test "a full buffer is an error" {
    var buffers = static_storage.buffers();
    buffers.token_tags = static_storage.token_tags[0..3];
    buffers.token_starts = static_storage.token_starts[0..3];
    try testing.expectError(error.TokenBufferFull, Parser.init("a + b", buffers));

    // The file's two tokens fit, the head's don't.
    buffers.token_tags = static_storage.token_tags[0..2];
    buffers.token_starts = static_storage.token_starts[0..2];
    var parser = try Parser.init("| {a}", buffers);
    try testing.expectError(error.TokenBufferFull, parser.parse_inline_head(.expression, 3, 4));
    try testing.expectEqual(@as(u32, 2), parser.token_count);

    buffers = static_storage.buffers();
    buffers.node_tags = static_storage.node_tags[0..3];
    buffers.node_main_tokens = static_storage.node_main_tokens[0..3];
    buffers.node_data = static_storage.node_data[0..3];
    parser = try Parser.init("a + b", buffers);
    try testing.expectError(error.NodeBufferFull, parser.parse_expression());

    buffers = static_storage.buffers();
    buffers.extra_data = static_storage.extra_data[0..1];
    parser = try Parser.init("f(a)", buffers);
    try testing.expectError(error.ExtraBufferFull, parser.parse_expression());

    buffers = static_storage.buffers();
    buffers.errors = static_storage.errors[0..0];
    parser = try Parser.init("a +", buffers);
    try testing.expectError(error.ErrorBufferFull, parser.parse_expression());
    // The stacks are empty again, so the parser reads on.
    parser.token_index = 0;
    buffers.errors = static_storage.errors[0..1];
    parser.buffers = buffers;
    try testing.expectError(error.SyntaxError, parser.parse_expression());
}

/// Each node's children come before it, each token index is in range, and each error is at
/// a token.
fn check_tree(tree: *const ast.Ast) void {
    assert(tree.node_tags.len >= 1 and tree.node_tags[0] == .root);
    for (1..tree.node_tags.len) |index| {
        const node = tree.node(@intCast(index));
        assert(node.main_token < tree.token_tags.len);
        if (node.tag == .path or node.tag == .item) {
            assert(node.data.lhs >= node.main_token and node.data.lhs < tree.token_tags.len);
        }
        for (children(tree, @intCast(index))) |child| assert(child < index);
    }
    for (tree.errors) |failure| assert(failure.token < tree.token_tags.len);
}

/// Reads expression after expression from the file's tokens; after an error, skips a token.
fn parse_file_expressions(parser: *Parser) parser_module.ParseError!u32 {
    var syntax_errors: u32 = 0;
    var steps: u32 = 0;
    while (next_tag(parser) != .end_of_file) : (steps += 1) {
        assert(steps < parser.file_token_count);
        const before = parser.token_index;
        if (parser.parse_expression()) |_| {
            assert(parser.token_index > before);
        } else |failure| {
            if (failure != error.SyntaxError) return failure;
            syntax_errors += 1;
            assert(parser.tree().errors[syntax_errors - 1].token == parser.token_index);
            if (next_tag(parser) != .end_of_file) parser.token_index += 1;
        }
    }
    return syntax_errors;
}

/// Reads every inline head of every PROSE, PROMPT and TAG token the scanner accepts.
fn parse_file_heads(parser: *Parser) parser_module.ParseError!u32 {
    var syntax_errors: u32 = 0;
    for (0..parser.file_token_count) |token| {
        const kind: line_text.Kind = switch (static_storage.token_tags[token]) {
            .prose => .prose,
            .prompt => .say_prompt,
            .tag => .tag,
            else => continue,
        };
        const start = static_storage.token_starts[token];
        const end = tokenizer.token_end(parser.source, start);
        const result = line_text.scan(parser.source, start, end, kind, &pieces_buffer);
        if (result.@"error" != null) continue;
        for (result.pieces) |piece| {
            const head: parser_module.InlineHeadKind = switch (piece.tag) {
                .expression_head => .expression,
                .form_head => .form,
                else => continue,
            };
            if (parser.parse_inline_head(head, piece.start, piece.end)) |_| {} else |failure| {
                if (failure != error.SyntaxError) return failure;
                syntax_errors += 1;
            }
        }
    }
    return syntax_errors;
}

/// Any bytes: no crash, one recorded error per syntax error, and a well-formed tree.
fn parse_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [4096]u8 = undefined;
    const source = input[0..smith.slice(&input)];
    var parser = Parser.init(source, static_storage.buffers()) catch |failure| {
        assert(failure == error.TokenBufferFull);
        return;
    };
    const expression_errors = parse_file_expressions(&parser) catch return;
    const head_errors = parse_file_heads(&parser) catch return;
    const tree = parser.tree();
    assert(tree.errors.len == expression_errors + head_errors);
    assert(parser.frames.is_empty() and parser.operators.is_empty());
    assert(parser.scratch_count == 0 and parser.prefix_pending == 0);
    check_tree(&tree);
}

test "fuzz: any bytes parse, or fail once per error, into a well-formed tree" {
    try testing.fuzz({}, parse_any, .{ .corpus = &.{
        "a or b and not c == d + e * -f\nmarket.talk(x, [.a, @times(booth)]) (a < b) == c",
        "| A {coins + 1} {if day == 1: x / {@em: y}} {@plural(n): a / b} {@pause(0.5)}",
        "f(a b) [a, ] a < b < c (((((((((((((((((((((((((((((((((a)))))))))))))))))))))))))))",
        "| {coins: x} {@plural(n) + 1: x} {if: x}\n? {a b}\n# {@em(a b): x}",
    } });
}
