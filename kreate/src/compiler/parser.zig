//! The parser (spec §14, §15): it reads a file's tokens into an `ast.Ast`, predictively,
//! with LL(k) lookahead (k <= 2), and never backtracks (goals §4). This file holds the
//! parser's state, its buffers and the helpers every part shares; the parts are
//! parser_expressions.zig (expressions and inline heads, §14.2, §14.6), parser_rows.zig
//! (rows, §14.5), parser_blocks.zig (the block stack: cues, options, asks, recovery, §14.4)
//! and parser_declarations.zig (the file's level, areas, characters, routines and functions,
//! §14.3).
//!
//! No function calls itself (goals §4.6). Expressions are read with explicit operator and
//! operand stacks (shunting-yard), and each open `( )`, argument list or set is a frame on a
//! bounded stack. Areas, characters, routines, table functions, cues, options and asks are
//! blocks on a second bounded stack. A row group is no block: its branches hold one-line rows
//! only, so a loop reads it. Blocks, frames, an open argument list and pending prefix
//! operators nest at most `nesting_max` deep together.
//!
//! The parser reads each token once. A syntax error is recorded once, at its token, and stops
//! what was being read with `error.SyntaxError`. The parser then recovers at the next line
//! that starts a line of the block on top, or a declaration (`recover`), so each bad line is
//! one error. The bad line stays in the tree as a `broken` node that holds the complete
//! subtrees it read (`add_broken`), so later passes skip it and an editor still sees them.
//! Errors in a line token's text don't stop anything: the token is recorded with the heads
//! read before the error, and a head that a syntax error stopped is a `broken` node too.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer = @import("tokenizer.zig");
const memory_carver = @import("memory_carver.zig");
const line_text = @import("line_text.zig");
const ast = @import("ast.zig");
const parser_expressions = @import("parser_expressions.zig");
const parser_blocks = @import("parser_blocks.zig");
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const TokenIndex = ast.TokenIndex;
const none = ast.none;

pub const nesting_max = limits.parser_nesting_max;

/// The caller's storage for one file's tree; nothing is allocated after it is given.
/// `BufferLengths.of` gives each buffer's length for a source length.
pub const Buffers = struct {
    /// The file's tokens, then those of the inline heads the parser reads.
    token_tags: []tokenizer.Tag,
    token_starts: []u32,
    /// The nodes, as struct-of-arrays: each at least 1 long, for the root.
    node_tags: []Node.Tag,
    node_main_tokens: []TokenIndex,
    node_data: []Node.Data,
    extra_data: []u32,
    /// Those past its end are only counted.
    errors: []ast.Error,
    /// The operands of the expression being read and the finished children of the open
    /// blocks. At least as long as the token arrays, so it can't fill: each node on it holds
    /// tokens no other node on it holds.
    scratch: []NodeIndex,
    /// The pieces of one line token: at least `limits.line_token_bytes_max` long.
    pieces: []line_text.Piece,

    /// Buffers of exactly `lengths`, cut from `carver`.
    pub fn carve(carver: *memory_carver.Carver, lengths: BufferLengths) Buffers {
        assert(lengths.tokens > 0 and lengths.nodes > 0);
        const buffers: Buffers = .{
            .token_tags = carver.take(tokenizer.Tag, lengths.tokens),
            .token_starts = carver.take(u32, lengths.tokens),
            .node_tags = carver.take(Node.Tag, lengths.nodes),
            .node_main_tokens = carver.take(TokenIndex, lengths.nodes),
            .node_data = carver.take(Node.Data, lengths.nodes),
            .extra_data = carver.take(u32, lengths.extra),
            .errors = carver.take(ast.Error, lengths.errors),
            .scratch = carver.take(NodeIndex, lengths.tokens),
            .pieces = carver.take(line_text.Piece, limits.line_token_bytes_max),
        };
        assert(carver.counting or buffers.node_tags.len == lengths.nodes);
        return buffers;
    }
};

/// How long the buffers of a file of `source_bytes` bytes are: each at about twice the most
/// any input needed per source byte, plus a base for the smallest files. The parser checks
/// none of this, so a buffer that fills is still an error (`ParseError`), never a crash.
///
/// Measured over 40,000 random files of kreate fragments, from 0 to 16 KiB: kreate's lines,
/// dense pieces (`a+a+a`, `[[[[a]]]]`, `|{a}{a}{a}`, `{}`) and bad lines. At most 0.93
/// tokens, 1.0 nodes and 1.6 `extra_data` words per byte, and a file under 256 bytes at most one
/// more than 1, 1 and 2 per byte. That is about 28 bytes of tree per
/// source byte; these lengths give about 72, or 72 MiB at `file_bytes_max`. Every parser test
/// uses exactly these lengths, and parser_buffers_test.zig holds the densest inputs to half.
pub const BufferLengths = struct {
    /// The token arrays, and scratch, which must be as long (`Buffers.scratch`).
    tokens: u32,
    nodes: u32,
    extra: u32,
    errors: u32,

    pub const tokens_per_source_byte = 2;
    pub const nodes_per_source_byte = 2;
    pub const extra_per_source_byte = 4;
    /// What even an empty file needs: its `end_of_file`, the root and the root's list.
    pub const base = 64;

    pub fn of(source_bytes: u32) BufferLengths {
        assert(source_bytes <= limits.file_bytes_max);
        const lengths: BufferLengths = .{
            .tokens = tokens_per_source_byte * source_bytes + base,
            .nodes = nodes_per_source_byte * source_bytes + base,
            .extra = extra_per_source_byte * source_bytes + base,
            .errors = limits.errors_per_file_max,
        };
        assert(lengths.tokens > source_bytes and lengths.nodes > source_bytes);
        assert(lengths.extra > source_bytes and lengths.errors > 0);
        return lengths;
    }
};

comptime {
    // A file at the limit still has u32 lengths, and an empty one room for its root.
    const largest = BufferLengths.of(limits.file_bytes_max);
    assert(largest.extra < none);
    assert(BufferLengths.of(0).nodes >= 1 and BufferLengths.of(0).extra >= 1);
}

pub const ParseError = error{
    /// A syntax error, recorded in the tree's errors.
    SyntaxError,
    TokenBufferFull,
    NodeBufferFull,
    ExtraBufferFull,
};

/// What an inline head is (line_text.zig's pieces): `expression_head` is code closed by `}`,
/// `form_head` the code before a text form's `:`.
pub const InlineHeadKind = enum { expression, form };

/// The binary levels: `or`, `and`, comparison, sum and product.
pub const binary_levels: u32 = 5;

pub const Operator = struct {
    tag: Node.Tag,
    token: TokenIndex,
};

/// A frame's binary operators bind strictly tighter from bottom to top (a new one first
/// reduces those that bind as tight or tighter), so each frame holds at most one per level;
/// prefix operators count towards the nesting.
pub const operators_max: u32 = binary_levels * (nesting_max + 1) + nesting_max;

pub const FrameKind = enum { grouped, call, builtin_call, set };

pub const Frame = struct {
    kind: FrameKind,
    /// The node's main token: `(`, `[` or the BUILTIN.
    main_token: TokenIndex,
    /// A call's path node, else `none`.
    callee: NodeIndex,
    /// The operators and operands below the frame, which belong to the frames under it.
    operator_base: u32,
    operand_base: u32,
};

pub const BlockKind = enum { area, character, routine, function_table, cue, option, ask };

/// Where a block's body is: each part may only follow the parts before it.
pub const Phase = enum(u8) {
    /// A cue's NOTE lines after its header.
    header,
    /// `needs` lines; in an option also `wants` and then its refusal.
    conditions,
    rows,
    /// A cue's options and `with` lines.
    options,
};

pub const Block = struct {
    kind: BlockKind,
    /// Its opening keyword: `area`, `character`, `routine`, `function`, `cue`, `do`, `say`
    /// or `ask`.
    token: TokenIndex,
    /// The block's finished children wait on the scratch from here.
    scratch_base: u32,
    phase: Phase,
    /// A cue's word, an option's, an area's play word or an extern routine's `@wait`.
    word: TokenIndex = none,
    /// An option's name and title list (`ast.OptionHeader`).
    name: TokenIndex = none,
    title: ast.ExtraIndex = none,
    /// A routine's or table function's parameter list.
    parameters: ast.ExtraIndex = none,
};

/// The lowest node index in the subtree at `root`: down the lowest child, then its lowest,
/// as each child's subtree lies below the subtrees of the children above it.
fn lowest_in_subtree(tree: *const ast.Ast, root: NodeIndex) NodeIndex {
    assert(root < tree.node_tags.len);
    var lowest = root;
    var depth: u32 = 0;
    while (true) : (depth += 1) {
        assert(depth < tree.node_tags.len);
        var children = tree.children(lowest);
        var least: NodeIndex = none;
        while (children.next()) |child| least = @min(least, child);
        if (least == none) return lowest;
        assert(least < lowest);
        lowest = least;
    }
}

/// The parser of one file. The tokens come first: `init` lexes the file into the buffers.
///
/// The block stack holds the open blocks, each with its kind, its opening token, its phase
/// and the scratch base where its finished children wait. Each step of `parse_file` looks at
/// the next line's first one or two tokens (§15) and either reads a declaration at the file's
/// level, opens a block, adds a line to the one on top, or closes it: at `end` and its word,
/// at a line that only an outer block or the file's level can hold (reported as a missing
/// `end`), or, for an option, at whatever isn't its own line (a separator, goals §3.6).
/// Closing writes its children to `extra_data` as a list and makes its node a child of the
/// block below, or of the root.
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
    /// The errors kept, in `buffers.errors`, and those past its end.
    error_count: u32 = 0,
    errors_dropped: u32 = 0,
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
            .errors_dropped = parser.errors_dropped,
        };
    }

    /// Reads one expression from `token_index` on and leaves `token_index` at the first token
    /// that can't continue it. After a syntax error it stands at the error's token.
    pub fn parse_expression(parser: *Parser) ParseError!NodeIndex {
        return parser_expressions.parse_expression(parser);
    }

    /// Reads one `product` (`unary {(* | /) unary}`), as the value of an effect `x + v`.
    pub fn parse_product(parser: *Parser) ParseError!NodeIndex {
        return parser_expressions.parse_product(parser);
    }

    /// Reads an inline head's bytes, `source[start..end]`: an expression (`coins + 1`), or a
    /// text form's head (`if c`, `@plural(n)`, `@em`). Its tokens join the tree's.
    pub fn parse_inline_head(
        parser: *Parser,
        kind: InlineHeadKind,
        start: u32,
        end: u32,
    ) ParseError!NodeIndex {
        return parser_expressions.parse_inline_head(parser, kind, start, end);
    }

    /// Reads the whole file and makes its story tags and notes and its declarations the
    /// root's list. Syntax errors are recorded; only a full buffer stops it.
    pub fn parse_file(parser: *Parser) ParseError!ast.ExtraIndex {
        return parser_blocks.parse_file(parser);
    }

    /// The next token as a node with no children.
    pub fn add_leaf(parser: *Parser, tag: Node.Tag) ParseError!NodeIndex {
        const token = parser.consume();
        return parser.add_node(tag, token, .{ .lhs = none, .rhs = none });
    }

    /// `path = IDENT {DOT_NAME}` or `item = DOT_NAME {DOT_NAME}`.
    pub fn read_dotted(parser: *Parser, tag: Node.Tag) ParseError!NodeIndex {
        assert(tag == .path or tag == .item);
        const first = parser.consume();
        var last = first;
        // The token run ends in `end_of_file`, so this ends.
        while (parser.peek() == .dot_name) last = parser.consume();
        return parser.add_node(tag, first, .{ .lhs = last, .rhs = none });
    }

    /// The nesting so far: open blocks, frames, argument lists and pending prefix operators.
    pub fn depth(parser: *const Parser) u32 {
        const result = parser.blocks.count + parser.frames.count + parser.arguments_open +
            parser.prefix_pending;
        assert(result <= nesting_max);
        return result;
    }

    /// Before a token opens one more level: an error at it when the nesting is full.
    pub fn check_depth(parser: *Parser) ParseError!void {
        if (parser.depth() < nesting_max) return;
        return parser.fail(.nesting_too_deep, parser.token_index);
    }

    pub fn push_operand(parser: *Parser, node: NodeIndex) void {
        assert(node < parser.node_count);
        assert(parser.scratch_count < parser.buffers.scratch.len);
        parser.buffers.scratch[parser.scratch_count] = node;
        parser.scratch_count += 1;
    }

    pub fn pop_operand(parser: *Parser) NodeIndex {
        assert(parser.scratch_count > 0);
        parser.scratch_count -= 1;
        return parser.buffers.scratch[parser.scratch_count];
    }

    pub fn peek(parser: *const Parser) tokenizer.Tag {
        assert(parser.token_index < parser.token_count);
        return parser.buffers.token_tags[parser.token_index];
    }

    /// Reads the next token, never a run's `end_of_file`.
    pub fn consume(parser: *Parser) TokenIndex {
        assert(parser.peek() != .end_of_file);
        const token = parser.token_index;
        parser.token_index += 1;
        return token;
    }

    pub fn add_node(
        parser: *Parser,
        tag: Node.Tag,
        main: TokenIndex,
        data: Node.Data,
    ) ParseError!NodeIndex {
        assert(main < parser.token_count);
        if (parser.node_count == parser.buffers.node_tags.len) return error.NodeBufferFull;
        const index = parser.node_count;
        const bounds: ast.Bounds = .{
            .node = index,
            .tokens = parser.token_count,
            .extra = parser.extra_count,
            .errors = parser.error_count,
        };
        assert(ast.word_fits(tag.shape().lhs, data.lhs, bounds));
        assert(ast.word_fits(tag.shape().rhs, data.rhs, bounds));
        parser.buffers.node_tags[index] = tag;
        parser.buffers.node_main_tokens[index] = main;
        parser.buffers.node_data[index] = data;
        parser.node_count += 1;
        return index;
    }

    /// After a syntax error stopped a line (or an inline head) that started at `main`: a
    /// `broken` node for the error just recorded, holding the complete subtrees the line
    /// added from node `first_node` on. A subtree spans a run of indices ending at its root
    /// (children come before their parent, and a node's subtree is read in one go), so the
    /// roots are found from the newest node down, each one below the lowest node of the
    /// subtree above it. Nodes inside a subtree that it doesn't hold (a failed inline head's)
    /// are skipped with it.
    pub fn add_broken(
        parser: *Parser,
        first_node: NodeIndex,
        main: TokenIndex,
    ) ParseError!NodeIndex {
        assert(first_node >= 1 and first_node <= parser.node_count);
        assert(parser.error_count + parser.errors_dropped > 0 and main < parser.token_count);
        const base = parser.scratch_count;
        const tree_so_far = parser.tree();
        var below = parser.node_count;
        var steps: u32 = 0;
        while (below > first_node) : (steps += 1) {
            assert(steps < parser.node_count - first_node);
            const root = below - 1;
            parser.push_operand(root);
            below = lowest_in_subtree(&tree_so_far, root);
        }
        const roots = parser.buffers.scratch[base..parser.scratch_count];
        // A line may have read nothing whole before its error (`go (`).
        core.maybe(roots.len == 0);
        std.mem.reverse(NodeIndex, roots);
        const list = try parser.add_list(roots);
        parser.scratch_count = base;
        const is_counted_only = parser.errors_dropped > 0;
        const failure = if (is_counted_only) none else parser.error_count - 1;
        const data: Node.Data = .{ .lhs = list, .rhs = failure };
        return parser.add_node(.broken, main, data);
    }

    /// Writes a list to `extra_data`: its length, then its items.
    pub fn add_list(parser: *Parser, items: []const NodeIndex) ParseError!ast.ExtraIndex {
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
    pub fn fail(parser: *Parser, tag: ast.Error.Tag, token: TokenIndex) ParseError {
        parser.report(tag, token);
        return error.SyntaxError;
    }

    /// Records a syntax error at `token`. At an invalid token, the token is the error. One
    /// too many is only counted, so that however broken a file is, all of it is read.
    pub fn report(parser: *Parser, tag: ast.Error.Tag, token: TokenIndex) void {
        assert(token < parser.token_count);
        if (parser.error_count == parser.buffers.errors.len) {
            parser.errors_dropped += 1;
            return;
        }
        assert(parser.errors_dropped == 0);
        const invalid = parser.buffers.token_tags[token] == .invalid;
        parser.buffers.errors[parser.error_count] = .{
            .tag = if (invalid) .invalid_token else tag,
            .token = token,
        };
        parser.error_count += 1;
    }

    /// Records a block that no `end` closes: at its opener, ending before the next token.
    pub fn report_missing_end(
        parser: *Parser,
        tag: ast.Error.Tag,
        opener: TokenIndex,
    ) void {
        assert(opener < parser.token_index);
        parser.report(tag, opener);
        if (parser.errors_dropped > 0) return;
        parser.buffers.errors[parser.error_count - 1].closer = parser.token_index;
    }

    pub fn block_open(parser: *const Parser, kind: BlockKind) bool {
        for (parser.blocks.items[0..parser.blocks.count]) |block| {
            if (block.kind == kind) return true;
        }
        return false;
    }

    /// Whether only spaces stand between the token and the start of its line (on line 1, the
    /// end of a byte order mark).
    pub fn is_line_start(parser: *const Parser, token: TokenIndex) bool {
        assert(token < parser.file_token_count);
        var index = parser.buffers.token_starts[token];
        const first = tokenizer.byte_order_mark_length(parser.source);
        assert(index >= first);
        while (index > first) : (index -= 1) {
            const byte = parser.source[index - 1];
            if (byte == '\n') return true;
            if (byte != ' ' and byte != '\t') return false;
        }
        return true;
    }

    /// The token after the next one (k = 2).
    pub fn peek_next(parser: *const Parser) tokenizer.Tag {
        assert(parser.peek() != .end_of_file);
        return parser.buffers.token_tags[parser.token_index + 1];
    }

    /// Writes words to `extra_data`.
    pub fn add_extra(parser: *Parser, words: []const u32) ParseError!ast.ExtraIndex {
        const free = parser.buffers.extra_data.len - parser.extra_count;
        if (free < words.len) return error.ExtraBufferFull;
        const index = parser.extra_count;
        @memcpy(parser.buffers.extra_data[index..][0..words.len], words);
        parser.extra_count += @intCast(words.len);
        assert(parser.extra_count <= parser.buffers.extra_data.len);
        return index;
    }
};
