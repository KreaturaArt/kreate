//! The parser (spec §14, §15): it reads tokens into an `ast.Ast`, predictively, with LL(k)
//! lookahead, and never backtracks (goals §4). So far it reads expressions (§14.6) and the
//! heads of inline forms (§14.2); rows, cues, options, `ask` and declarations follow in
//! M1.4.2 and M1.4.3.
//!
//! No function calls itself (goals §4.6): expressions are read with explicit operator and
//! operand stacks (shunting-yard), and each open `( )`, argument list or set is a frame on a
//! bounded stack. Frames and pending prefix operators nest at most `nesting_max` deep.
//!
//! The parser reads each token once. A syntax error is recorded once, at its token, and stops
//! the expression with `error.SyntaxError`; the parser then stands at that token, where the
//! row parser of M1.4.2 recovers (at the next line's first token, as Zig recovers at the next
//! statement).

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer = @import("tokenizer.zig");
const ast = @import("ast.zig");
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const TokenIndex = ast.TokenIndex;
const none = ast.none;

pub const nesting_max = limits.parser_nesting_max;

/// The caller's storage for one file's tree; nothing is allocated after it is given.
pub const Buffers = struct {
    /// The file's tokens, then those of the inline heads the parser reads.
    token_tags: []tokenizer.Tag,
    token_starts: []u32,
    /// The nodes, as struct-of-arrays: each at least 1 long, for the root.
    node_tags: []Node.Tag,
    node_main_tokens: []TokenIndex,
    node_data: []Node.Data,
    extra_data: []u32,
    errors: []ast.Error,
    /// The operands of the expression being read. At least as long as the token arrays, so
    /// it can't fill: each operand on it holds tokens no other operand holds.
    scratch: []NodeIndex,
};

pub const ParseError = error{
    /// A syntax error, recorded in the tree's errors.
    SyntaxError,
    TokenBufferFull,
    NodeBufferFull,
    ExtraBufferFull,
    ErrorBufferFull,
};

/// What an inline head is (line_text.zig's pieces): `expression_head` is code closed by `}`,
/// `form_head` the code before a text form's `:`.
pub const InlineHeadKind = enum { expression, form };

/// From loosest to tightest (spec §6.1).
fn precedence(tag: Node.Tag) u8 {
    return switch (tag) {
        .@"or" => 1,
        .@"and" => 2,
        .not => 3,
        .equal, .not_equal, .less, .less_equal, .greater, .greater_equal => comparison,
        .has, .lacks => comparison,
        .add, .subtract => 5,
        .multiply, .divide => 6,
        .negate => 7,
        else => unreachable,
    };
}

const comparison: u8 = 4;
/// The binary levels: `or`, `and`, comparison, sum and product.
const binary_levels: u32 = 5;

fn binary_tag(tag: tokenizer.Tag) ?Node.Tag {
    return switch (tag) {
        .keyword_or => .@"or",
        .keyword_and => .@"and",
        .equal_equal => .equal,
        .bang_equal => .not_equal,
        .less => .less,
        .less_equal => .less_equal,
        .greater => .greater,
        .greater_equal => .greater_equal,
        .keyword_has => .has,
        .keyword_lacks => .lacks,
        .plus => .add,
        .minus => .subtract,
        .star => .multiply,
        .slash => .divide,
        else => null,
    };
}

const Operator = struct {
    tag: Node.Tag,
    token: TokenIndex,
};

/// A frame's binary operators bind strictly tighter from bottom to top (a new one first
/// reduces those that bind as tight or tighter), so each frame holds at most one per level;
/// prefix operators count towards the nesting.
const operators_max: u32 = binary_levels * (nesting_max + 1) + nesting_max;

const FrameKind = enum { grouped, call, builtin_call, set };

const Frame = struct {
    kind: FrameKind,
    /// The node's main token: `(`, `[` or the BUILTIN.
    main_token: TokenIndex,
    /// A call's path node, else `none`.
    callee: NodeIndex,
    /// The operators and operands below the frame, which belong to the frames under it.
    operator_base: u32,
    operand_base: u32,
};

const State = enum { operand, operator };

/// The parser of one file. The tokens come first: `init` lexes the file into the buffers.
///
/// The block stack (M1.4.2): a `blocks: core.BoundedStack(Block, nesting_max)` joins the
/// expression stacks. A `Block` is an open area, character, cue, option, `ask`, function table
/// or row group (`if c: row` and its `else`, a variation), with its kind, its opening token and
/// the scratch base where its finished children wait. The main loop looks at the next line's
/// first one or two tokens (§15, k <= 2) and either opens a block, adds a row or a separator
/// (`else`, `do`, `say`, `with`) to the one on top, or closes it at `end` and its word, writing
/// its children to `extra_data` as a list. An expression is read with `parse_expression` where
/// a construct needs one, and a text line's inline heads with `parse_inline_head`. Blocks,
/// expression frames and pending prefix operators share one limit: `depth` adds the blocks.
pub const Parser = struct {
    source: []const u8,
    buffers: Buffers,
    token_count: u32,
    /// The file's tokens, the last its `end_of_file`; inline heads' tokens follow.
    file_token_count: u32,
    /// The next token to read.
    token_index: TokenIndex = 0,
    node_count: u32 = 0,
    extra_count: u32 = 0,
    error_count: u32 = 0,
    scratch_count: u32 = 0,
    operators: core.BoundedStack(Operator, operators_max) = .{},
    frames: core.BoundedStack(Frame, nesting_max) = .{},
    /// The prefix operators on `operators`.
    prefix_pending: u32 = 0,

    pub fn init(source: []const u8, buffers: Buffers) ParseError!Parser {
        assert(buffers.token_tags.len == buffers.token_starts.len);
        assert(buffers.node_tags.len == buffers.node_main_tokens.len);
        assert(buffers.node_tags.len == buffers.node_data.len);
        assert(buffers.node_tags.len >= 1);
        assert(buffers.scratch.len >= buffers.token_tags.len);
        const tokens = try tokenizer.tokenize(source, buffers.token_tags, buffers.token_starts);
        var parser: Parser = .{
            .source = source,
            .buffers = buffers,
            .token_count = tokens.count(),
            .file_token_count = tokens.count(),
        };
        const root = try parser.add_node(.root, 0, .{ .lhs = none, .rhs = none });
        assert(root == 0);
        return parser;
    }

    /// The tree so far.
    pub fn tree(parser: *const Parser) ast.Ast {
        assert(parser.token_count >= parser.file_token_count);
        const buffers = parser.buffers;
        return .{
            .source = parser.source,
            .token_tags = buffers.token_tags[0..parser.token_count],
            .token_starts = buffers.token_starts[0..parser.token_count],
            .node_tags = buffers.node_tags[0..parser.node_count],
            .node_main_tokens = buffers.node_main_tokens[0..parser.node_count],
            .node_data = buffers.node_data[0..parser.node_count],
            .extra_data = buffers.extra_data[0..parser.extra_count],
            .errors = buffers.errors[0..parser.error_count],
        };
    }

    /// Reads one expression from `token_index` on and leaves `token_index` at the first token
    /// that can't continue it. After a syntax error it stands at the error's token.
    pub fn parse_expression(parser: *Parser) ParseError!NodeIndex {
        assert(parser.frames.is_empty() and parser.operators.is_empty());
        assert(parser.prefix_pending == 0);
        const operand_base = parser.scratch_count;
        const node = parser.run_expression(operand_base) catch |failure| {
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

    /// Reads an inline head's bytes, `source[start..end]`: an expression (`coins + 1`), or a
    /// text form's head (`if c`, `@plural(n)`, `@em`). Its tokens join the tree's.
    pub fn parse_inline_head(
        parser: *Parser,
        kind: InlineHeadKind,
        start: u32,
        end: u32,
    ) ParseError!NodeIndex {
        assert(start <= end and end <= parser.source.len);
        const first = try parser.append_head_tokens(start, end);
        const file_token_index = parser.token_index;
        defer parser.token_index = file_token_index;
        parser.token_index = first;
        const node = switch (kind) {
            .expression => try parser.parse_expression(),
            .form => try parser.parse_form_head(),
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
                if (parser.peek() == .paren_left) arguments = try parser.parse_form_arguments();
                return parser.add_node(.form_builtin, token, .{ .lhs = arguments, .rhs = none });
            },
            else => return parser.fail(.expected_form_head, token),
        }
    }

    /// `( [expr {, expr}] )` after a text form's built-in, as a list. The arguments wait on
    /// the scratch below each one's own expression.
    fn parse_form_arguments(parser: *Parser) ParseError!ast.ExtraIndex {
        assert(parser.peek() == .paren_left);
        const base = parser.scratch_count;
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
    fn run_expression(parser: *Parser, operand_base: u32) ParseError!NodeIndex {
        const steps_max = parser.token_count - parser.token_index;
        var state: State = .operand;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            state = switch (state) {
                .operand => try parser.step_operand(),
                .operator => try parser.step_operator() orelse break,
            };
        }
        assert(parser.frames.is_empty());
        try parser.reduce_to(0);
        assert(parser.prefix_pending == 0);
        assert(parser.scratch_count == operand_base + 1);
        return parser.pop_operand();
    }

    /// `unary = {"-"} primary`, with the `not`s of `not_expr` before it.
    fn step_operand(parser: *Parser) ParseError!State {
        const token = parser.token_index;
        switch (parser.peek()) {
            .keyword_not => {
                // `not_expr` starts an operand of `or` or `and`, or a whole expression.
                if (!parser.not_allowed()) return parser.fail(.expected_expression, token);
                try parser.push_prefix(.not);
                return .operand;
            },
            .minus => {
                try parser.push_prefix(.negate);
                return .operand;
            },
            .integer => return parser.push_leaf(.integer),
            .float => return parser.push_leaf(.float),
            .string => return parser.push_leaf(.string),
            .dot_name => {
                parser.push_operand(try parser.read_dotted(.item));
                return .operator;
            },
            .identifier => {
                const path = try parser.read_dotted(.path);
                if (parser.peek() == .paren_left) return parser.open_frame(.call, path);
                parser.push_operand(path);
                return .operator;
            },
            .builtin => {
                _ = parser.consume();
                if (parser.peek() != .paren_left) {
                    return parser.fail(.expected_arguments, parser.token_index);
                }
                return parser.open_frame(.builtin_call, none);
            },
            .paren_left => return parser.open_frame(.grouped, none),
            .bracket_left => return parser.open_frame(.set, none),
            else => return parser.fail(.expected_expression, token),
        }
    }

    /// After an operand: a binary operator, or what ends the frame's operand (`,` `)` `]`).
    /// Anything else ends the expression, when no frame is open. Null when it has ended.
    fn step_operator(parser: *Parser) ParseError!?State {
        const token = parser.token_index;
        const tag = parser.peek();
        if (binary_tag(tag)) |operator| {
            try parser.push_binary(operator);
            return .operand;
        }
        const frame = parser.frames.top() orelse return null;
        const kind = frame.kind;
        switch (tag) {
            .comma => if (kind != .grouped) {
                try parser.reduce_to(frame.operator_base);
                _ = parser.consume();
                return .operand;
            },
            .paren_right => if (kind != .set) {
                try parser.close_frame(parser.consume());
                return .operator;
            },
            .bracket_right => if (kind == .set) {
                try parser.close_frame(parser.consume());
                return .operator;
            },
            else => {},
        }
        const expected: ast.Error.Tag = switch (kind) {
            .grouped => .expected_paren_right,
            .call, .builtin_call => .expected_comma_or_paren_right,
            .set => .expected_comma_or_bracket_right,
        };
        return parser.fail(expected, token);
    }

    fn push_leaf(parser: *Parser, tag: Node.Tag) ParseError!State {
        const token = parser.consume();
        parser.push_operand(try parser.add_node(tag, token, .{ .lhs = none, .rhs = none }));
        return .operator;
    }

    /// `path = IDENT {DOT_NAME}` or `item = DOT_NAME {DOT_NAME}`.
    fn read_dotted(parser: *Parser, tag: Node.Tag) ParseError!NodeIndex {
        assert(tag == .path or tag == .item);
        const first = parser.consume();
        var last = first;
        // The token run ends in `end_of_file`, so this ends.
        while (parser.peek() == .dot_name) last = parser.consume();
        return parser.add_node(tag, first, .{ .lhs = last, .rhs = none });
    }

    /// Whether `not` may stand here: first in the frame, or after `or`, `and` or `not`.
    fn not_allowed(parser: *Parser) bool {
        if (parser.operators.count == parser.operator_base()) return true;
        const top = parser.operators.top().?.tag;
        return top == .@"or" or top == .@"and" or top == .not;
    }

    /// The nesting so far: open frames and pending prefix operators.
    fn depth(parser: *const Parser) u32 {
        const result = parser.frames.count + parser.prefix_pending;
        assert(result <= nesting_max);
        return result;
    }

    fn operator_base(parser: *Parser) u32 {
        const frame = parser.frames.top() orelse return 0;
        return frame.operator_base;
    }

    fn push_prefix(parser: *Parser, tag: Node.Tag) ParseError!void {
        assert(tag.is_prefix());
        const token = parser.token_index;
        if (parser.depth() == nesting_max) return parser.fail(.nesting_too_deep, token);
        _ = parser.consume();
        parser.push_operator(tag, token);
        parser.prefix_pending += 1;
    }

    /// Reduces the operators that bind as tight or tighter, then pushes this one. Comparisons
    /// don't associate, so one meeting another is an error.
    fn push_binary(parser: *Parser, tag: Node.Tag) ParseError!void {
        assert(tag.is_binary());
        const token = parser.token_index;
        const binding = precedence(tag);
        const base = parser.operator_base();
        while (parser.operators.count > base) {
            const top_binding = precedence(parser.operators.top().?.tag);
            if (top_binding < binding) break;
            if (binding == comparison and top_binding == comparison) {
                return parser.fail(.chained_comparison, token);
            }
            try parser.reduce_one();
        }
        _ = parser.consume();
        parser.push_operator(tag, token);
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
        if (parser.depth() == nesting_max) return parser.fail(.nesting_too_deep, open);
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
            try parser.close_frame(parser.consume());
            return .operator;
        }
        return .operand;
    }

    /// After the frame's closer: its node, from the operands it holds.
    fn close_frame(parser: *Parser, close: TokenIndex) ParseError!void {
        const frame = parser.frames.pop().?;
        try parser.reduce_to(frame.operator_base);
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
        while (parser.operators.count > base) try parser.reduce_one();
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

    fn push_operand(parser: *Parser, node: NodeIndex) void {
        assert(node < parser.node_count);
        assert(parser.scratch_count < parser.buffers.scratch.len);
        parser.buffers.scratch[parser.scratch_count] = node;
        parser.scratch_count += 1;
    }

    fn pop_operand(parser: *Parser) NodeIndex {
        assert(parser.scratch_count > 0);
        parser.scratch_count -= 1;
        return parser.buffers.scratch[parser.scratch_count];
    }

    fn peek(parser: *const Parser) tokenizer.Tag {
        assert(parser.token_index < parser.token_count);
        return parser.buffers.token_tags[parser.token_index];
    }

    /// Reads the next token, never a run's `end_of_file`.
    fn consume(parser: *Parser) TokenIndex {
        assert(parser.peek() != .end_of_file);
        const token = parser.token_index;
        parser.token_index += 1;
        return token;
    }

    fn add_node(
        parser: *Parser,
        tag: Node.Tag,
        main: TokenIndex,
        data: Node.Data,
    ) ParseError!NodeIndex {
        assert(main < parser.token_count);
        if (parser.node_count == parser.buffers.node_tags.len) return error.NodeBufferFull;
        const index = parser.node_count;
        parser.buffers.node_tags[index] = tag;
        parser.buffers.node_main_tokens[index] = main;
        parser.buffers.node_data[index] = data;
        parser.node_count += 1;
        return index;
    }

    /// Writes a list to `extra_data`: its length, then its items.
    fn add_list(parser: *Parser, items: []const NodeIndex) ParseError!ast.ExtraIndex {
        const free = parser.buffers.extra_data.len - parser.extra_count;
        if (free < 1 + items.len) return error.ExtraBufferFull;
        const index = parser.extra_count;
        parser.buffers.extra_data[index] = @intCast(items.len);
        @memcpy(parser.buffers.extra_data[index + 1 ..][0..items.len], items);
        parser.extra_count += @intCast(1 + items.len);
        assert(parser.extra_count <= parser.buffers.extra_data.len);
        return index;
    }

    /// Records a syntax error at `token`. At an invalid token, the token is the error.
    fn fail(parser: *Parser, tag: ast.Error.Tag, token: TokenIndex) ParseError {
        assert(token < parser.token_count);
        if (parser.error_count == parser.buffers.errors.len) return error.ErrorBufferFull;
        const invalid = parser.buffers.token_tags[token] == .invalid;
        parser.buffers.errors[parser.error_count] = .{
            .tag = if (invalid) .invalid_token else tag,
            .token = token,
        };
        parser.error_count += 1;
        return error.SyntaxError;
    }
};
