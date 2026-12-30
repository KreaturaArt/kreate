//! The parser's expressions (spec §6.1, §14.6) and inline heads (§14.2), read without
//! recursion: a shunting-yard loop over an operator stack and an operand stack (the
//! scratch), with each open `( )`, argument list or set a frame on a bounded stack.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const tokenizer = @import("tokenizer.zig");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const Parser = parser_module.Parser;
const ParseError = parser_module.ParseError;
const InlineHeadKind = parser_module.InlineHeadKind;
const FrameKind = parser_module.FrameKind;
const nesting_max = parser_module.nesting_max;
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const TokenIndex = ast.TokenIndex;
const none = ast.none;

/// How tightly an operator binds, from loosest to tightest (spec §6.1). Comparisons don't
/// chain.
const Binding = enum(u8) { @"or" = 1, @"and", not, comparison, sum, product, negate };

/// Every binary operator, the one place that says which token writes it, its node and how
/// tightly it binds, as fino's `binOp`. The prefix operators are `not` and `-` before an
/// operand (`negate`).
const binary_operators = [_]struct { tokenizer.Tag, Node.Tag, Binding }{
    .{ .keyword_or, .@"or", .@"or" },
    .{ .keyword_and, .@"and", .@"and" },
    .{ .equal_equal, .equal, .comparison },
    .{ .bang_equal, .not_equal, .comparison },
    .{ .less, .less, .comparison },
    .{ .less_equal, .less_equal, .comparison },
    .{ .greater, .greater, .comparison },
    .{ .greater_equal, .greater_equal, .comparison },
    .{ .keyword_has, .has, .comparison },
    .{ .keyword_lacks, .lacks, .comparison },
    .{ .plus, .add, .sum },
    .{ .minus, .subtract, .sum },
    .{ .star, .multiply, .product },
    .{ .slash, .divide, .product },
};

/// The binary operator each token writes, from the table, by token tag.
const binary_by_token: [token_tag_count]?Node.Tag = by_token: {
    var table: [token_tag_count]?Node.Tag = @splat(null);
    for (binary_operators) |operator| {
        if (table[@backingInt(operator[0])] != null) @compileError("a token twice");
        table[@backingInt(operator[0])] = operator[1];
    }
    break :by_token table;
};

/// The tokens that write a binary operator. None starts a line, so an expression ends at the
/// line after it (token_sets.zig checks it).
pub const binary_tokens: tokenizer.TagSet = tokens: {
    var tokens: tokenizer.TagSet = .empty;
    for (binary_operators) |operator| tokens.insert(operator[0]);
    break :tokens tokens;
};

/// How tightly each operator node binds, from the table and the two prefix operators.
const binding_by_node: [node_tag_count]?Binding = by_node: {
    var table: [node_tag_count]?Binding = @splat(null);
    for (binary_operators) |operator| {
        if (table[@backingInt(operator[1])] != null) @compileError("a node twice");
        table[@backingInt(operator[1])] = operator[2];
    }
    table[@backingInt(Node.Tag.not)] = .not;
    table[@backingInt(Node.Tag.negate)] = .negate;
    break :by_node table;
};

const token_tag_count = @typeInfo(tokenizer.Tag).@"enum".field_names.len;
const node_tag_count = @typeInfo(Node.Tag).@"enum".field_names.len;

// The table holds every binary node and nothing else.
comptime {
    for (@typeInfo(Node.Tag).@"enum".field_names) |name| {
        const tag = @field(Node.Tag, name);
        const operator = tag.is_binary() or tag.is_prefix();
        if (operator != (binding_by_node[@backingInt(tag)] != null)) {
            @compileError("not in the operator table: " ++ name);
        }
    }
}

fn precedence(tag: Node.Tag) u8 {
    const binding = binding_by_node[@backingInt(tag)].?;
    return @backingInt(binding);
}

const comparison: u8 = @backingInt(Binding.comparison);

fn binary_tag(tag: tokenizer.Tag) ?Node.Tag {
    const node = binary_by_token[@backingInt(tag)] orelse return null;
    assert(node.is_binary() and binary_tokens.contains(tag));
    return node;
}

const State = enum { operand, operator };

/// Reads one expression from `token_index` on and leaves `token_index` at the first token
/// that can't continue it. After a syntax error it stands at the error's token.
pub fn parse_expression(parser: *Parser) ParseError!NodeIndex {
    const node = try parse_binding(parser, precedence(.@"or"));
    parser.operator_token = parser.token_index;
    return node;
}

/// Reads one `product` (`unary {(* | /) unary}`), as the value of an effect `x + v`.
pub fn parse_product(parser: *Parser) ParseError!NodeIndex {
    return parse_binding(parser, precedence(.multiply));
}

/// Reads an inline head's bytes, `source[start..end]`: an expression (`coins + 1`), or a
/// text form's head (`if c`, `@plural(n)`, `@em`). Its tokens join the tree's.
pub fn parse_inline_head(
    parser: *Parser,
    kind: InlineHeadKind,
    start: u32,
    end: u32,
) ParseError!NodeIndex {
    assert(start <= end and end <= parser.source.len);
    const first = try append_head_tokens(parser, start, end);
    const file_token_index = parser.token_index;
    defer parser.token_index = file_token_index;
    parser.token_index = first;
    const node = switch (kind) {
        .expression => try parser.parse_expression(),
        .form => try parse_form_head(parser),
    };
    if (parser.peek() != .end_of_file) {
        const tag: ast.Error.Tag = switch (kind) {
            .expression => .expected_brace_right,
            .form => .expected_colon,
        };
        return parser.fail(tag, parser.token_index);
    }
    return node;
}

/// An expression whose binary operators outside parentheses bind at least as tightly as
/// `binding_min`, as Zig's `parseExprPrecedence`.
fn parse_binding(parser: *Parser, binding_min: u8) ParseError!NodeIndex {
    assert(parser.frames.is_empty() and parser.operators.is_empty());
    assert(parser.prefix_pending == 0);
    const operand_base = parser.scratch_count;
    const node = run_expression(parser, operand_base, binding_min) catch |failure| {
        parser.frames.count = 0;
        parser.operators.count = 0;
        parser.prefix_pending = 0;
        parser.scratch_count = operand_base;
        return failure;
    };
    assert(parser.scratch_count == operand_base);
    assert(node < parser.node_count);
    return node;
}

/// Lexes the head into the token arrays, ending its run with an `end_of_file` at `end`.
fn append_head_tokens(parser: *Parser, start: u32, end: u32) ParseError!TokenIndex {
    var head_tokenizer: tokenizer.Tokenizer = .init_at(parser.source[0..end], start);
    const first = parser.token_count;
    // Every token but the last holds at least one byte.
    const tokens_max = end - start + 1;
    var appended: u32 = 0;
    while (true) : (appended += 1) {
        assert(appended < tokens_max);
        if (parser.token_count == parser.buffers.token_tags.len) {
            parser.token_count = first;
            return error.TokenBufferFull;
        }
        const token = head_tokenizer.next();
        parser.buffers.token_tags[parser.token_count] = token.tag;
        parser.buffers.token_starts[parser.token_count] = token.start;
        parser.token_count += 1;
        if (token.tag == .end_of_file) return first;
    }
}

/// `if expr`, or `BUILTIN [args]` (§14.2).
fn parse_form_head(parser: *Parser) ParseError!NodeIndex {
    const token = parser.token_index;
    switch (parser.peek()) {
        .keyword_if => {
            _ = parser.consume();
            const condition = try parser.parse_expression();
            return parser.add_node(.form_if, token, .{ .lhs = condition, .rhs = none });
        },
        .builtin => {
            _ = parser.consume();
            var arguments: u32 = none;
            if (parser.peek() == .paren_left) arguments = try parse_arguments(parser);
            return parser.add_node(.form_builtin, token, .{ .lhs = arguments, .rhs = none });
        },
        else => return parser.fail(.expected_form_head, token),
    }
}

/// `( [expr {, expr}] )` outside an expression (a use, a text form's built-in), as a
/// list. The arguments wait on the scratch below each one's own expression.
pub fn parse_arguments(parser: *Parser) ParseError!ast.ExtraIndex {
    assert(parser.peek() == .paren_left);
    assert(parser.arguments_open == 0);
    try parser.check_depth();
    const base = parser.scratch_count;
    parser.arguments_open = 1;
    defer parser.arguments_open = 0;
    errdefer parser.scratch_count = base;
    _ = parser.consume();
    if (parser.peek() == .paren_right) {
        _ = parser.consume();
        return parser.add_list(&.{});
    }
    const steps_max = parser.token_count - parser.token_index;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        parser.push_operand(try parser.parse_expression());
        switch (parser.peek()) {
            .comma => _ = parser.consume(),
            .paren_right => break,
            else => return parser.fail(.expected_comma_or_paren_right, parser.token_index),
        }
    }
    _ = parser.consume();
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return list;
}

/// The shunting-yard loop: an operand is expected, or an operator, a separator or a
/// closer. Each step but the last reads at least one token.
fn run_expression(parser: *Parser, operand_base: u32, binding_min: u8) ParseError!NodeIndex {
    const steps_max = parser.token_count - parser.token_index;
    var state: State = .operand;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        state = switch (state) {
            .operand => try step_operand(parser, binding_min),
            .operator => try step_operator(parser, binding_min) orelse break,
        };
    }
    assert(parser.frames.is_empty());
    try reduce_to(parser, 0);
    assert(parser.prefix_pending == 0);
    assert(parser.scratch_count == operand_base + 1);
    return parser.pop_operand();
}

/// `unary = {"-"} primary`, with the `not`s of `not_expr` before it.
fn step_operand(parser: *Parser, binding_min: u8) ParseError!State {
    const token = parser.token_index;
    switch (parser.peek()) {
        .keyword_not => {
            // `not_expr` starts an operand of `or` or `and`, or a whole expression.
            const allowed = not_allowed(parser, binding_min);
            if (!allowed) return parser.fail(.expected_expression, token);
            try push_prefix(parser, .not);
            return .operand;
        },
        .minus => {
            try push_prefix(parser, .negate);
            return .operand;
        },
        .integer => return push_leaf(parser, .integer),
        .float => return push_leaf(parser, .float),
        .string => return push_leaf(parser, .string),
        .dot_name => {
            parser.push_operand(try parser.read_dotted(.item));
            return .operator;
        },
        .identifier => {
            const path = try parser.read_dotted(.path);
            if (parser.peek() == .paren_left) return open_frame(parser, .call, path);
            parser.push_operand(path);
            return .operator;
        },
        .builtin => {
            _ = parser.consume();
            if (parser.peek() != .paren_left) {
                return parser.fail(.expected_arguments, parser.token_index);
            }
            return open_frame(parser, .builtin_call, none);
        },
        .paren_left => return open_frame(parser, .grouped, none),
        .bracket_left => return open_frame(parser, .set, none),
        else => return parser.fail(.expected_expression, token),
    }
}

/// After an operand: a binary operator, or what ends the frame's operand (`,` `)` `]`).
/// Anything else ends the expression, when no frame is open. Null when it has ended.
fn step_operator(parser: *Parser, binding_min: u8) ParseError!?State {
    const token = parser.token_index;
    const tag = parser.peek();
    if (binary_tag(tag)) |operator| {
        const loose = precedence(operator) < binding_min;
        if (loose and parser.frames.is_empty()) return null;
        try push_binary(parser, operator);
        return .operand;
    }
    const frame = parser.frames.top() orelse return null;
    const kind = frame.kind;
    switch (tag) {
        .comma => if (kind != .grouped) {
            try reduce_to(parser, frame.operator_base);
            _ = parser.consume();
            return .operand;
        },
        .paren_right => if (kind != .set) {
            try close_frame(parser, parser.consume());
            return .operator;
        },
        .bracket_right => if (kind == .set) {
            try close_frame(parser, parser.consume());
            return .operator;
        },
        else => {},
    }
    parser.operator_token = token;
    const expected: ast.Error.Tag = switch (kind) {
        .grouped => .expected_paren_right,
        .call, .builtin_call => .expected_comma_or_paren_right,
        .set => .expected_comma_or_bracket_right,
    };
    return parser.fail(expected, token);
}

fn push_leaf(parser: *Parser, tag: Node.Tag) ParseError!State {
    parser.push_operand(try parser.add_leaf(tag));
    return .operator;
}

/// Whether `not` may stand here: first in the frame, or after `or`, `and` or `not`, and
/// not where only tighter operators stand.
fn not_allowed(parser: *Parser, binding_min: u8) bool {
    if (parser.frames.is_empty() and binding_min > precedence(.not)) return false;
    if (parser.operators.count == operator_base(parser)) return true;
    const top = parser.operators.top().?.tag;
    return top == .@"or" or top == .@"and" or top == .not;
}

fn operator_base(parser: *Parser) u32 {
    const frame = parser.frames.top() orelse return 0;
    return frame.operator_base;
}

fn push_prefix(parser: *Parser, tag: Node.Tag) ParseError!void {
    assert(tag.is_prefix());
    const token = parser.token_index;
    try parser.check_depth();
    _ = parser.consume();
    push_operator(parser, tag, token);
    parser.prefix_pending += 1;
}

/// Reduces the operators that bind as tight or tighter, then pushes this one. Comparisons
/// don't associate, so one meeting another is an error.
fn push_binary(parser: *Parser, tag: Node.Tag) ParseError!void {
    assert(tag.is_binary());
    const token = parser.token_index;
    const binding = precedence(tag);
    const base = operator_base(parser);
    while (parser.operators.count > base) {
        const top_binding = precedence(parser.operators.top().?.tag);
        if (top_binding < binding) break;
        if (binding == comparison and top_binding == comparison) {
            return parser.fail(.chained_comparison, token);
        }
        try reduce_one(parser);
    }
    _ = parser.consume();
    push_operator(parser, tag, token);
}

fn push_operator(parser: *Parser, tag: Node.Tag, token: TokenIndex) void {
    // `operators_max` holds every frame's binary levels and every pending prefix.
    parser.operators.push(.{ .tag = tag, .token = token }) catch unreachable;
}

/// At `(` or `[`: opens a frame, and closes it at once when it is an empty list.
fn open_frame(parser: *Parser, kind: FrameKind, callee: NodeIndex) ParseError!State {
    const open = parser.token_index;
    const open_tag: tokenizer.Tag = if (kind == .set) .bracket_left else .paren_left;
    assert(parser.peek() == open_tag);
    assert((kind == .call) == (callee != none));
    // A built-in call's BUILTIN is the token right before its `(`.
    assert(kind != .builtin_call or parser.buffers.token_tags[open - 1] == .builtin);
    try parser.check_depth();
    _ = parser.consume();
    parser.frames.push(.{
        .kind = kind,
        .main_token = if (kind == .builtin_call) open - 1 else open,
        .callee = callee,
        .operator_base = parser.operators.count,
        .operand_base = parser.scratch_count,
    }) catch unreachable; // `depth` is below `nesting_max`.
    const close_tag: tokenizer.Tag = if (kind == .set) .bracket_right else .paren_right;
    if (kind != .grouped and parser.peek() == close_tag) {
        try close_frame(parser, parser.consume());
        return .operator;
    }
    return .operand;
}

/// After the frame's closer: its node, from the operands it holds.
fn close_frame(parser: *Parser, close: TokenIndex) ParseError!void {
    const frame = parser.frames.pop().?;
    try reduce_to(parser, frame.operator_base);
    assert(parser.scratch_count >= frame.operand_base);
    const items = parser.buffers.scratch[frame.operand_base..parser.scratch_count];
    const main = frame.main_token;
    const node = switch (frame.kind) {
        .grouped => grouped: {
            assert(items.len == 1);
            const data: Node.Data = .{ .lhs = items[0], .rhs = close };
            break :grouped try parser.add_node(.grouped, main, data);
        },
        .call => call: {
            const data: Node.Data = .{ .lhs = frame.callee, .rhs = try parser.add_list(items) };
            break :call try parser.add_node(.call, main, data);
        },
        .builtin_call => builtin: {
            const data: Node.Data = .{ .lhs = try parser.add_list(items), .rhs = none };
            break :builtin try parser.add_node(.builtin_call, main, data);
        },
        .set => set: {
            const data: Node.Data = .{ .lhs = try parser.add_list(items), .rhs = none };
            break :set try parser.add_node(.set, main, data);
        },
    };
    parser.scratch_count = frame.operand_base;
    parser.push_operand(node);
}

fn reduce_to(parser: *Parser, base: u32) ParseError!void {
    assert(base <= parser.operators.count);
    while (parser.operators.count > base) try reduce_one(parser);
}

/// The top operator and its operands become a node, which is an operand.
fn reduce_one(parser: *Parser) ParseError!void {
    const operator = parser.operators.pop().?;
    var data: Node.Data = .{ .lhs = none, .rhs = none };
    if (operator.tag.is_prefix()) {
        assert(parser.prefix_pending > 0);
        parser.prefix_pending -= 1;
        data.lhs = parser.pop_operand();
    } else {
        data.rhs = parser.pop_operand();
        data.lhs = parser.pop_operand();
    }
    parser.push_operand(try parser.add_node(operator.tag, operator.token, data));
}
