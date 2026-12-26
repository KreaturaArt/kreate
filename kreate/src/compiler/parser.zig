//! The parser (spec §14, §15): it reads tokens into an `ast.Ast`, predictively, with LL(k)
//! lookahead (k <= 2), and never backtracks (goals §4). It reads expressions (§14.6), the
//! heads of inline forms (§14.2), and cues with their options, `ask` blocks and rows (§14.4,
//! §14.5); declarations follow in M1.4.3.
//!
//! No function calls itself (goals §4.6). Expressions are read with explicit operator and
//! operand stacks (shunting-yard), and each open `( )`, argument list or set is a frame on a
//! bounded stack. Cues, options and asks are blocks on a second bounded stack. A row group is
//! no block: its branches hold one-line rows only, so a loop reads it. Blocks, frames, an open
//! argument list and pending prefix operators nest at most `nesting_max` deep together.
//!
//! The parser reads each token once. A syntax error is recorded once, at its token, and stops
//! what was being read with `error.SyntaxError`. Inside a block the parser then recovers at
//! the next line that starts a row, an option, a `with` line or `end` (`recover`), so each bad
//! row is one error. Errors in a line token's text don't stop anything: the token is recorded
//! with the heads read before the error.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer = @import("tokenizer.zig");
const line_text = @import("line_text.zig");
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
    /// The operands of the expression being read and the finished children of the open
    /// blocks. At least as long as the token arrays, so it can't fill: each node on it holds
    /// tokens no other node on it holds.
    scratch: []NodeIndex,
    /// The pieces of one line token: at least `limits.line_token_bytes_max` long.
    pieces: []line_text.Piece,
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

const BlockKind = enum { cue, option, ask };

/// Where a block's body is: each part may only follow the parts before it.
const Phase = enum(u8) {
    /// A cue's NOTE lines after its header.
    header,
    /// `needs` lines; in an option also `wants` and then its refusal.
    conditions,
    rows,
    /// A cue's options and `with` lines.
    options,
};

const Block = struct {
    kind: BlockKind,
    /// `cue`, `do`, `say` or `ask`.
    token: TokenIndex,
    /// The block's finished children wait on the scratch from here.
    scratch_base: u32,
    phase: Phase,
    /// A cue's word, or an option's.
    word: TokenIndex = none,
    /// An option's name and title list (`ast.OptionHeader`).
    name: TokenIndex = none,
    title: ast.ExtraIndex = none,
};

/// The parser of one file. The tokens come first: `init` lexes the file into the buffers.
///
/// The block stack holds the open cues, options and asks, each with its kind, its opening
/// token, its phase and the scratch base where its finished children wait. Each step of
/// `parse_cues` looks at the next line's first one or two tokens (§15) and either opens a
/// block, adds a line to the one on top, or closes it: at `end` and its word, or, for an
/// option, at the next `do`, `say`, `with` or `end` (a separator, goals §3.6). Closing writes
/// its children to `extra_data` as a list and makes its node a child of the block below.
/// M1.4.3 adds areas, characters, routines and function tables as block kinds.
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
    blocks: core.BoundedStack(Block, nesting_max) = .{},
    /// The asks on `blocks`.
    asks_open: u32 = 0,
    /// An argument list read outside an expression (a use, a text form): 0 or 1.
    arguments_open: u32 = 0,

    pub fn init(source: []const u8, buffers: Buffers) ParseError!Parser {
        assert(buffers.token_tags.len == buffers.token_starts.len);
        assert(buffers.node_tags.len == buffers.node_main_tokens.len);
        assert(buffers.node_tags.len == buffers.node_data.len);
        assert(buffers.node_tags.len >= 1);
        assert(buffers.scratch.len >= buffers.token_tags.len);
        assert(buffers.pieces.len >= limits.line_token_bytes_max);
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
        return parser.parse_binding(precedence(.@"or"));
    }

    /// Reads one `product` (`unary {(* | /) unary}`), as the value of an effect `x + v`.
    pub fn parse_product(parser: *Parser) ParseError!NodeIndex {
        return parser.parse_binding(precedence(.multiply));
    }

    /// An expression whose binary operators outside parentheses bind at least as tightly as
    /// `binding_min`, as Zig's `parseExprPrecedence`.
    fn parse_binding(parser: *Parser, binding_min: u8) ParseError!NodeIndex {
        assert(parser.frames.is_empty() and parser.operators.is_empty());
        assert(parser.prefix_pending == 0);
        const operand_base = parser.scratch_count;
        const node = parser.run_expression(operand_base, binding_min) catch |failure| {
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
                if (parser.peek() == .paren_left) arguments = try parser.parse_arguments();
                return parser.add_node(.form_builtin, token, .{ .lhs = arguments, .rhs = none });
            },
            else => return parser.fail(.expected_form_head, token),
        }
    }

    /// `( [expr {, expr}] )` outside an expression (a use, a text form's built-in), as a
    /// list. The arguments wait on the scratch below each one's own expression.
    fn parse_arguments(parser: *Parser) ParseError!ast.ExtraIndex {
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
                .operand => try parser.step_operand(binding_min),
                .operator => try parser.step_operator(binding_min) orelse break,
            };
        }
        assert(parser.frames.is_empty());
        try parser.reduce_to(0);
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
                const allowed = parser.not_allowed(binding_min);
                if (!allowed) return parser.fail(.expected_expression, token);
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
    fn step_operator(parser: *Parser, binding_min: u8) ParseError!?State {
        const token = parser.token_index;
        const tag = parser.peek();
        if (binary_tag(tag)) |operator| {
            const loose = precedence(operator) < binding_min;
            if (loose and parser.frames.is_empty()) return null;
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
        parser.push_operand(try parser.add_leaf(tag));
        return .operator;
    }

    /// The next token as a node with no children.
    fn add_leaf(parser: *Parser, tag: Node.Tag) ParseError!NodeIndex {
        const token = parser.consume();
        return parser.add_node(tag, token, .{ .lhs = none, .rhs = none });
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

    /// Whether `not` may stand here: first in the frame, or after `or`, `and` or `not`, and
    /// not where only tighter operators stand.
    fn not_allowed(parser: *Parser, binding_min: u8) bool {
        if (parser.frames.is_empty() and binding_min > precedence(.not)) return false;
        if (parser.operators.count == parser.operator_base()) return true;
        const top = parser.operators.top().?.tag;
        return top == .@"or" or top == .@"and" or top == .not;
    }

    /// The nesting so far: open blocks, frames, argument lists and pending prefix operators.
    fn depth(parser: *const Parser) u32 {
        const result = parser.blocks.count + parser.frames.count + parser.arguments_open +
            parser.prefix_pending;
        assert(result <= nesting_max);
        return result;
    }

    /// Before a token opens one more level: an error at it when the nesting is full.
    fn check_depth(parser: *Parser) ParseError!void {
        if (parser.depth() < nesting_max) return;
        return parser.fail(.nesting_too_deep, parser.token_index);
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

    /// Records a syntax error at `token` and stops what is being read.
    fn fail(parser: *Parser, tag: ast.Error.Tag, token: TokenIndex) ParseError {
        try parser.report(tag, token);
        return error.SyntaxError;
    }

    /// Records a syntax error at `token`. At an invalid token, the token is the error.
    fn report(parser: *Parser, tag: ast.Error.Tag, token: TokenIndex) ParseError!void {
        assert(token < parser.token_count);
        if (parser.error_count == parser.buffers.errors.len) return error.ErrorBufferFull;
        const invalid = parser.buffers.token_tags[token] == .invalid;
        parser.buffers.errors[parser.error_count] = .{
            .tag = if (invalid) .invalid_token else tag,
            .token = token,
        };
        parser.error_count += 1;
    }

    // Cues, options, asks and rows (§14.4, §14.5).

    /// Reads cues until the end of the file and makes them the root's list. A syntax error
    /// is recorded and the parser recovers (`recover`); only a full buffer stops it.
    pub fn parse_cues(parser: *Parser) ParseError!ast.ExtraIndex {
        assert(parser.token_index == 0 and parser.blocks.is_empty());
        assert(parser.scratch_count == 0);
        // Each step reads a token or closes a block that a token opened.
        const steps_max = 2 * parser.file_token_count;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            const start = parser.token_index;
            const base = parser.scratch_count;
            const done = parser.step_block() catch |failure| {
                if (failure != error.SyntaxError) return failure;
                parser.scratch_count = base;
                parser.recover(start);
                continue;
            };
            if (done) break;
        }
        assert(parser.blocks.is_empty() and parser.asks_open == 0);
        const list = try parser.add_list(parser.buffers.scratch[0..parser.scratch_count]);
        parser.scratch_count = 0;
        parser.buffers.node_data[0].lhs = list;
        return list;
    }

    /// One line of the block on top, or of the file. True at the end of the file.
    fn step_block(parser: *Parser) ParseError!bool {
        const block = parser.blocks.top() orelse return parser.step_file();
        switch (block.kind) {
            .cue => try parser.step_cue(block),
            .option => try parser.step_option(block),
            .ask => try parser.step_ask(block),
        }
        return false;
    }

    fn step_file(parser: *Parser) ParseError!bool {
        assert(parser.blocks.is_empty());
        switch (parser.peek()) {
            .end_of_file => return true,
            .keyword_cue => {
                try parser.open_cue();
                return false;
            },
            else => return parser.fail(.expected_cue, parser.token_index),
        }
    }

    /// `cue NAME [once | again | side [again]]`.
    fn open_cue(parser: *Parser) ParseError!void {
        try parser.push_block(.cue, .header);
        if (parser.peek() != .identifier) return parser.fail(.expected_name, parser.token_index);
        _ = parser.consume();
        const cue = parser.blocks.top().?;
        assert(cue.kind == .cue);
        switch (parser.peek()) {
            .keyword_once, .keyword_again => cue.word = parser.consume(),
            .keyword_side => {
                cue.word = parser.consume();
                if (parser.peek() == .keyword_again) _ = parser.consume();
            },
            else => {},
        }
    }

    /// Opens a block at its keyword, which it reads.
    fn push_block(parser: *Parser, kind: BlockKind, phase: Phase) ParseError!void {
        const token = parser.token_index;
        try parser.check_depth();
        parser.blocks.push(.{
            .kind = kind,
            .token = token,
            .scratch_base = parser.scratch_count,
            .phase = phase,
        }) catch unreachable; // `depth` is below `nesting_max`.
        _ = parser.consume();
        if (kind == .ask) {
            // Reported, not stopped: the ask's lines still read as its own.
            const too_deep = parser.asks_open == limits.waiting_asks_max;
            if (too_deep) try parser.report(.ask_too_deep, token);
            parser.asks_open += 1;
        }
    }

    /// A line of a cue: a note after the header, `needs`, a row, an option, a join or `end`.
    fn step_cue(parser: *Parser, cue: *Block) ParseError!void {
        assert(cue.kind == .cue);
        const token = parser.token_index;
        const tag = parser.peek();
        switch (tag) {
            .note => if (cue.phase == .header) {
                return parser.push_operand(try parser.add_leaf(.note));
            },
            .keyword_needs => {
                if (cue.phase == .rows or cue.phase == .options) {
                    return parser.fail(.misplaced_needs, token);
                }
                cue.phase = .conditions;
                return parser.push_condition(.needs);
            },
            .keyword_wants => return parser.fail(.misplaced_wants, token),
            .keyword_do, .keyword_say => {
                cue.phase = .options;
                return parser.open_option();
            },
            .keyword_with => {
                cue.phase = .options;
                return parser.push_join();
            },
            .keyword_end => return parser.close_at_end(),
            .keyword_cue, .end_of_file => {
                try parser.report(.missing_end_cue, cue.token);
                return parser.close_block();
            },
            else => {},
        }
        const row = tag == .keyword_ask or is_row_start(tag);
        if (row and cue.phase == .options) return parser.fail(.row_after_options, token);
        return parser.step_body_row(cue);
    }

    /// A line of an option: `needs`, `wants`, its refusal, a row, or the separator or `end`
    /// that closes it.
    fn step_option(parser: *Parser, option: *Block) ParseError!void {
        assert(option.kind == .option);
        const token = parser.token_index;
        switch (parser.peek()) {
            .keyword_needs => {
                if (option.phase != .conditions) return parser.fail(.misplaced_needs, token);
                return parser.push_condition(.needs);
            },
            .keyword_wants => {
                if (option.phase != .conditions) return parser.fail(.misplaced_wants, token);
                return parser.push_condition(.wants);
            },
            .keyword_else => if (option.phase == .conditions) {
                option.phase = .rows;
                return parser.push_refusal();
            },
            .keyword_do, .keyword_say, .keyword_with, .keyword_end => return parser.close_block(),
            .keyword_cue, .end_of_file => return parser.close_block(),
            else => {},
        }
        return parser.step_body_row(option);
    }

    /// A line of an ask: an option or `end`.
    fn step_ask(parser: *Parser, ask: *Block) ParseError!void {
        assert(ask.kind == .ask);
        const token = parser.token_index;
        switch (parser.peek()) {
            .keyword_do, .keyword_say => return parser.open_option(),
            .keyword_end => return parser.close_at_end(),
            .keyword_cue, .end_of_file => {
                try parser.report(.missing_end_ask, ask.token);
                return parser.close_block();
            },
            .keyword_with => return parser.fail(.join_in_ask, token),
            else => return parser.fail(.expected_option, token),
        }
    }

    /// A row of a cue or an option, or an `ask`, which opens a block.
    fn step_body_row(parser: *Parser, block: *Block) ParseError!void {
        assert(block.kind == .cue or block.kind == .option);
        const tag = parser.peek();
        if (tag == .keyword_ask) {
            block.phase = .rows;
            return parser.push_block(.ask, .rows);
        }
        if (is_row_start(tag)) {
            block.phase = .rows;
            return parser.push_operand(try parser.parse_row());
        }
        if (tag == .keyword_else or tag == .keyword_also) {
            return parser.fail(.continuation_without_group, parser.token_index);
        }
        return parser.fail(.expected_body_line, parser.token_index);
    }

    /// At `end`: closes the block on top when the word names it. A cue's `end cue` also
    /// closes an ask left open in it, reported at the ask.
    fn close_at_end(parser: *Parser) ParseError!void {
        const block = parser.blocks.top().?;
        assert(block.kind != .option);
        assert(parser.peek() == .keyword_end);
        const word = parser.token_index + 1;
        const target: ?BlockKind = switch (parser.buffers.token_tags[word]) {
            .keyword_cue => .cue,
            .keyword_ask => .ask,
            else => null,
        };
        if (target == block.kind) {
            _ = parser.consume();
            _ = parser.consume();
            return parser.close_block();
        }
        if (target != null and parser.block_open(target.?)) {
            assert(block.kind == .ask);
            try parser.report(.missing_end_ask, block.token);
            return parser.close_block();
        }
        return parser.fail(.unmatched_end, word);
    }

    fn block_open(parser: *const Parser, kind: BlockKind) bool {
        for (parser.blocks.items[0..parser.blocks.count]) |block| {
            if (block.kind == kind) return true;
        }
        return false;
    }

    /// Pops the block on top and makes its node a child of the block below, or of the file.
    fn close_block(parser: *Parser) ParseError!void {
        const block = parser.blocks.pop().?;
        assert(parser.scratch_count >= block.scratch_base);
        const children = parser.buffers.scratch[block.scratch_base..parser.scratch_count];
        if (block.kind == .ask) {
            assert(parser.asks_open > 0);
            parser.asks_open -= 1;
            if (children.len == 0) try parser.report(.expected_option, block.token);
        }
        const list = try parser.add_list(children);
        const node = switch (block.kind) {
            .cue => try parser.add_node(.cue, block.token, .{ .lhs = list, .rhs = block.word }),
            .ask => try parser.add_node(.ask, block.token, .{ .lhs = list, .rhs = none }),
            .option => option: {
                const header = try parser.add_extra(&.{ block.name, block.word, block.title });
                const data: Node.Data = .{ .lhs = header, .rhs = list };
                break :option try parser.add_node(.option, block.token, data);
            },
        };
        parser.scratch_count = block.scratch_base;
        parser.push_operand(node);
    }

    /// `(do | say) [NAME] [once | again] [PROMPT {TAG | NOTE}]`. An IDENT is the name unless
    /// the token after it continues a row (`= + - ( :` or a DOT_NAME): then the option is a
    /// fallback whose first row starts there (k = 2).
    fn open_option(parser: *Parser) ParseError!void {
        const keyword = parser.peek();
        assert(keyword == .keyword_do or keyword == .keyword_say);
        try parser.push_block(.option, .conditions);
        const option = parser.blocks.top().?;
        if (parser.peek() == .identifier and !continues_path_row(parser.peek_next())) {
            option.name = parser.consume();
        }
        if (parser.peek() == .keyword_once or parser.peek() == .keyword_again) {
            option.word = parser.consume();
        }
        if (parser.peek() != .prompt) return;
        const kind: line_text.Kind = if (keyword == .keyword_do) .do_prompt else .say_prompt;
        const base = parser.scratch_count;
        parser.push_operand(try parser.add_line(.prompt, kind));
        try parser.push_attachments();
        option.title = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
    }

    /// `needs C` or `wants C`.
    fn push_condition(parser: *Parser, tag: Node.Tag) ParseError!void {
        assert(tag == .needs or tag == .wants);
        const keyword = parser.consume();
        const condition = try parser.parse_expression();
        parser.push_operand(try parser.add_node(tag, keyword, .{ .lhs = condition, .rhs = none }));
    }

    /// `with path {, path}`.
    fn push_join(parser: *Parser) ParseError!void {
        const keyword = parser.consume();
        const base = parser.scratch_count;
        const steps_max = parser.file_token_count - parser.token_index;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            if (parser.peek() != .identifier) {
                return parser.fail(.expected_name, parser.token_index);
            }
            parser.push_operand(try parser.read_dotted(.path));
            if (parser.peek() != .comma) break;
            _ = parser.consume();
        }
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        parser.push_operand(try parser.add_node(.join, keyword, .{ .lhs = list, .rhs = none }));
    }

    /// `else: branch` right after an option's conditions.
    fn push_refusal(parser: *Parser) ParseError!void {
        const keyword = parser.consume();
        if (parser.peek() != .colon) return parser.fail(.expected_colon, parser.token_index);
        _ = parser.consume();
        const rows = try parser.parse_branch_rows();
        parser.push_operand(try parser.add_node(.refusal, keyword, .{ .lhs = rows, .rhs = none }));
    }

    /// A row of a body, at a token for which `is_row_start` holds.
    fn parse_row(parser: *Parser) ParseError!NodeIndex {
        const token = parser.token_index;
        switch (parser.peek()) {
            .prose => return parser.parse_text_run(.lines),
            .tag => return parser.add_line(.tag, .tag),
            .note => return parser.add_leaf(.note),
            .identifier => return parser.parse_path_row(),
            .builtin => switch (parser.peek_next()) {
                .paren_left => return parser.parse_builtin_use(),
                .colon => return parser.parse_variation(),
                else => return parser.fail(.expected_builtin_row, token + 1),
            },
            .keyword_go => return parser.parse_go(),
            .keyword_finish => return parser.add_leaf(.finish),
            .keyword_if => return parser.parse_if_group(),
            else => unreachable,
        }
    }

    /// A branch's one-line row: a PROSE with its TAG and NOTE lines, a TAG, a path row, a
    /// use or a move.
    fn parse_branch_row(parser: *Parser) ParseError!NodeIndex {
        const token = parser.token_index;
        switch (parser.peek()) {
            .prose => return parser.parse_text_run(.one_line),
            .tag => return parser.add_line(.tag, .tag),
            .identifier => return parser.parse_path_row(),
            .builtin => if (parser.peek_next() == .paren_left) return parser.parse_builtin_use(),
            .keyword_go => return parser.parse_go(),
            .keyword_finish => return parser.add_leaf(.finish),
            else => {},
        }
        return parser.fail(.expected_branch_row, token);
    }

    const TextExtent = enum { one_line, lines };

    /// PROSE lines, each with the TAG and NOTE lines after it: adjacent ones form one run
    /// (goals §2.2), but a branch holds one.
    fn parse_text_run(parser: *Parser, extent: TextExtent) ParseError!NodeIndex {
        const first = parser.token_index;
        assert(parser.peek() == .prose);
        const base = parser.scratch_count;
        const steps_max = parser.file_token_count - first;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            parser.push_operand(try parser.add_line(.prose, .prose));
            try parser.push_attachments();
            if (extent == .one_line or parser.peek() != .prose) break;
        }
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        return parser.add_node(.text_run, first, .{ .lhs = list, .rhs = none });
    }

    /// The TAG and NOTE lines after a text line or a title, which belong to it.
    fn push_attachments(parser: *Parser) ParseError!void {
        const steps_max = parser.file_token_count - parser.token_index;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            switch (parser.peek()) {
                .tag => parser.push_operand(try parser.add_line(.tag, .tag)),
                .note => parser.push_operand(try parser.add_leaf(.note)),
                else => return,
            }
        }
    }

    /// A PROSE, PROMPT or TAG token and its inline heads. An error in its text is recorded
    /// once, at the token, and ends its heads; the token still stands.
    fn add_line(parser: *Parser, tag: Node.Tag, kind: line_text.Kind) ParseError!NodeIndex {
        assert(tag == .prose or tag == .prompt or tag == .tag);
        const token = parser.consume();
        const start = parser.buffers.token_starts[token];
        const end = tokenizer.token_end(parser.source, start);
        const result = line_text.scan(parser.source, start, end, kind, parser.buffers.pieces);
        const base = parser.scratch_count;
        if (result.@"error") |failure| {
            try parser.report(.from_line_text(failure.kind), token);
        } else {
            try parser.push_heads(result.pieces);
        }
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        return parser.add_node(tag, token, .{ .lhs = list, .rhs = none });
    }

    /// The nodes of a line token's inline heads, up to the first that has an error.
    fn push_heads(parser: *Parser, pieces: []const line_text.Piece) ParseError!void {
        for (pieces) |piece| {
            const kind: InlineHeadKind = switch (piece.tag) {
                .expression_head => .expression,
                .form_head => .form,
                else => continue,
            };
            const head = parser.parse_inline_head(kind, piece.start, piece.end) catch |failure| {
                if (failure == error.SyntaxError) return;
                return failure;
            };
            parser.push_operand(head);
        }
    }

    /// `path` and then `= expr`, `+ product`, `- product`, `( args )` (a use) or a spoken
    /// line: the token after the path decides (§15).
    fn parse_path_row(parser: *Parser) ParseError!NodeIndex {
        const path = try parser.read_dotted(.path);
        const token = parser.token_index;
        const tag: Node.Tag = switch (parser.peek()) {
            .equal => .effect_set,
            .plus => .effect_add,
            .minus => .effect_subtract,
            .paren_left => {
                const arguments = try parser.parse_arguments();
                return parser.add_node(.call, token, .{ .lhs = path, .rhs = arguments });
            },
            .colon => return parser.parse_spoken(path),
            else => return parser.fail(.expected_path_row, token),
        };
        _ = parser.consume();
        // In `x + v` and `x - v`, `v` is one term (§5.3.2).
        const value = if (tag == .effect_set)
            try parser.parse_expression()
        else
            try parser.parse_product();
        return parser.add_node(tag, token, .{ .lhs = path, .rhs = value });
    }

    /// `: [( TONE )] PROSE {TAG | NOTE}` after the speaker's path.
    fn parse_spoken(parser: *Parser, speaker: NodeIndex) ParseError!NodeIndex {
        const colon = parser.consume();
        if (parser.peek() == .paren_left) {
            _ = parser.consume();
            const tone = parser.peek();
            if (tone != .identifier) {
                const tag: ast.Error.Tag = if (tone.keyword() != null)
                    .tone_is_keyword
                else
                    .expected_name;
                return parser.fail(tag, parser.token_index);
            }
            _ = parser.consume();
            if (parser.peek() != .paren_right) {
                return parser.fail(.expected_paren_right, parser.token_index);
            }
            _ = parser.consume();
        }
        if (parser.peek() != .prose) return parser.fail(.expected_prose, parser.token_index);
        const base = parser.scratch_count;
        parser.push_operand(try parser.add_line(.prose, .prose));
        try parser.push_attachments();
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        return parser.add_node(.spoken, colon, .{ .lhs = speaker, .rhs = list });
    }

    /// `BUILTIN ( args )` as a row.
    fn parse_builtin_use(parser: *Parser) ParseError!NodeIndex {
        const builtin = parser.consume();
        assert(parser.buffers.token_tags[builtin] == .builtin);
        const arguments = try parser.parse_arguments();
        return parser.add_node(.builtin_call, builtin, .{ .lhs = arguments, .rhs = none });
    }

    /// `go path [( name = expr {, name = expr} )]`.
    fn parse_go(parser: *Parser) ParseError!NodeIndex {
        const keyword = parser.consume();
        if (parser.peek() != .identifier) return parser.fail(.expected_name, parser.token_index);
        const path = try parser.read_dotted(.path);
        var settings: u32 = none;
        if (parser.peek() == .paren_left) settings = try parser.parse_settings();
        return parser.add_node(.go, keyword, .{ .lhs = path, .rhs = settings });
    }

    /// `( name = expr {, name = expr} )`, as a list of `setting` nodes.
    fn parse_settings(parser: *Parser) ParseError!ast.ExtraIndex {
        assert(parser.peek() == .paren_left);
        try parser.check_depth();
        parser.arguments_open = 1;
        defer parser.arguments_open = 0;
        _ = parser.consume();
        const base = parser.scratch_count;
        const steps_max = parser.file_token_count - parser.token_index;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            if (parser.peek() != .identifier) {
                return parser.fail(.expected_name, parser.token_index);
            }
            const name = parser.consume();
            if (parser.peek() != .equal) return parser.fail(.expected_equal, parser.token_index);
            _ = parser.consume();
            const value = try parser.parse_expression();
            const data: Node.Data = .{ .lhs = value, .rhs = none };
            parser.push_operand(try parser.add_node(.setting, name, data));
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

    /// `if C: branch {else if C: branch} [else: branch]`. After a branch, `else` and the
    /// token after it decide (k = 2): `if` goes on, `:` is the last branch.
    fn parse_if_group(parser: *Parser) ParseError!NodeIndex {
        const first = parser.consume();
        const base = parser.scratch_count;
        const steps_max = parser.file_token_count - parser.token_index;
        var steps: u32 = 0;
        while (true) : (steps += 1) {
            assert(steps < steps_max);
            try parser.push_branch(try parser.parse_expression());
            if (parser.peek() != .keyword_else) break;
            _ = parser.consume();
            switch (parser.peek()) {
                .keyword_if => _ = parser.consume(),
                .colon => {
                    try parser.push_branch(none);
                    break;
                },
                else => return parser.fail(.expected_if_or_colon, parser.token_index),
            }
        }
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        return parser.add_node(.if_group, first, .{ .lhs = list, .rhs = none });
    }

    /// `BUILTIN: branch {else: branch}`.
    fn parse_variation(parser: *Parser) ParseError!NodeIndex {
        const builtin = parser.consume();
        const base = parser.scratch_count;
        try parser.push_branch(none);
        const steps_max = parser.file_token_count - parser.token_index;
        var steps: u32 = 0;
        while (parser.peek() == .keyword_else) : (steps += 1) {
            assert(steps < steps_max);
            _ = parser.consume();
            try parser.push_branch(none);
        }
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        return parser.add_node(.variation, builtin, .{ .lhs = list, .rhs = none });
    }

    /// `: branch` as a `branch` node with its condition, or `none`.
    fn push_branch(parser: *Parser, condition: NodeIndex) ParseError!void {
        if (parser.peek() != .colon) return parser.fail(.expected_colon, parser.token_index);
        const colon = parser.consume();
        const rows = try parser.parse_branch_rows();
        const data: Node.Data = .{ .lhs = condition, .rhs = rows };
        parser.push_operand(try parser.add_node(.branch, colon, data));
    }

    /// `branch_row {also : branch_row}`: the list of the rows; a fourth `also` is reported.
    fn parse_branch_rows(parser: *Parser) ParseError!ast.ExtraIndex {
        const base = parser.scratch_count;
        parser.push_operand(try parser.parse_branch_row());
        const steps_max = parser.file_token_count - parser.token_index;
        var also_rows: u32 = 0;
        while (parser.peek() == .keyword_also) : (also_rows += 1) {
            assert(also_rows < steps_max);
            const also = parser.consume();
            if (also_rows == limits.also_rows_per_branch_max) {
                try parser.report(.too_many_also_rows, also);
            }
            if (parser.peek() != .colon) return parser.fail(.expected_colon, parser.token_index);
            _ = parser.consume();
            parser.push_operand(try parser.parse_branch_row());
        }
        const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
        parser.scratch_count = base;
        return list;
    }

    /// After a syntax error: skips to the next line whose first token starts a line of a
    /// block (`resumes_block`), or, outside every block, to the next `cue`. It reads at
    /// least one token when the failed step read none, so the parse goes on.
    fn recover(parser: *Parser, start: TokenIndex) void {
        assert(parser.frames.is_empty() and parser.arguments_open == 0);
        if (parser.token_index == start and parser.peek() != .end_of_file) {
            parser.token_index += 1;
        }
        const in_block = !parser.blocks.is_empty();
        while (parser.peek() != .end_of_file) : (parser.token_index += 1) {
            const tag = parser.peek();
            const resumes = if (in_block) resumes_block(tag) else tag == .keyword_cue;
            if (resumes and parser.is_line_start(parser.token_index)) return;
        }
    }

    /// Whether only spaces stand between the token and the start of its line.
    fn is_line_start(parser: *const Parser, token: TokenIndex) bool {
        assert(token < parser.file_token_count);
        var index = parser.buffers.token_starts[token];
        while (index > 0) : (index -= 1) {
            const byte = parser.source[index - 1];
            if (byte == '\n') return true;
            if (byte != ' ' and byte != '\t') return false;
        }
        return true;
    }

    /// The token after the next one (k = 2).
    fn peek_next(parser: *const Parser) tokenizer.Tag {
        assert(parser.peek() != .end_of_file);
        return parser.buffers.token_tags[parser.token_index + 1];
    }

    /// Writes words to `extra_data`.
    fn add_extra(parser: *Parser, words: []const u32) ParseError!ast.ExtraIndex {
        const free = parser.buffers.extra_data.len - parser.extra_count;
        if (free < words.len) return error.ExtraBufferFull;
        const index = parser.extra_count;
        @memcpy(parser.buffers.extra_data[index..][0..words.len], words);
        parser.extra_count += @intCast(words.len);
        assert(parser.extra_count <= parser.buffers.extra_data.len);
        return index;
    }
};

/// The first tokens of a row (§5.9); `ask` opens a block instead.
fn is_row_start(tag: tokenizer.Tag) bool {
    return switch (tag) {
        .prose, .tag, .note, .identifier, .builtin => true,
        .keyword_go, .keyword_finish, .keyword_if => true,
        else => false,
    };
}

/// The first tokens of a line of a block, where `recover` resumes.
fn resumes_block(tag: tokenizer.Tag) bool {
    return is_row_start(tag) or switch (tag) {
        .keyword_ask, .keyword_needs, .keyword_wants, .keyword_do, .keyword_say => true,
        .keyword_with, .keyword_end, .keyword_cue => true,
        else => false,
    };
}

/// After an IDENT, the tokens that continue a path row, so the IDENT isn't an option's name.
fn continues_path_row(tag: tokenizer.Tag) bool {
    return switch (tag) {
        .equal, .plus, .minus, .paren_left, .colon, .dot_name => true,
        else => false,
    };
}
