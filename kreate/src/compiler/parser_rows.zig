//! The parser's rows (spec §5, §14.5): text runs, tags, notes, path rows (effects, uses and
//! spoken lines), built-in uses, moves, and the row groups `if` and variations. A row group
//! is no block: each branch holds one-line rows, so a loop reads it. Line tokens are scanned
//! with line_text.scan here, and their inline heads parsed.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer = @import("tokenizer.zig");
const line_text = @import("line_text.zig");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const parser_expressions = @import("parser_expressions.zig");
const Parser = parser_module.Parser;
const ParseError = parser_module.ParseError;
const InlineHeadKind = parser_module.InlineHeadKind;
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const none = ast.none;

/// A row of a body, at a token for which `is_row_start` holds.
pub fn parse_row(parser: *Parser) ParseError!NodeIndex {
    const token = parser.token_index;
    switch (parser.peek()) {
        .prose => return parse_text_run(parser, .lines),
        .tag => return add_line(parser, .tag, .tag),
        .note => return parser.add_leaf(.note),
        .identifier => return parse_path_row(parser),
        .builtin => switch (parser.peek_next()) {
            .paren_left => return parse_builtin_use(parser),
            .colon => return parse_variation(parser),
            else => return parser.fail(.expected_builtin_row, token + 1),
        },
        .keyword_go => return parse_go(parser),
        .keyword_finish => return parser.add_leaf(.finish),
        .keyword_if => return parse_if_group(parser),
        else => unreachable,
    }
}

/// A branch's one-line row: a PROSE with its TAG and NOTE lines, a TAG, a path row, a
/// use or a move.
fn parse_branch_row(parser: *Parser) ParseError!NodeIndex {
    const token = parser.token_index;
    switch (parser.peek()) {
        .prose => return parse_text_run(parser, .one_line),
        .tag => return add_line(parser, .tag, .tag),
        .identifier => return parse_path_row(parser),
        .builtin => if (parser.peek_next() == .paren_left) return parse_builtin_use(parser),
        .keyword_go => return parse_go(parser),
        .keyword_finish => return parser.add_leaf(.finish),
        else => {},
    }
    return parser.fail(.expected_branch_row, token);
}

const TextExtent = enum { one_line, lines };

/// PROSE lines, each with the TAG and NOTE lines after it: adjacent ones form one run
/// (goals §2.2), but a branch holds one.
pub fn parse_text_run(parser: *Parser, extent: TextExtent) ParseError!NodeIndex {
    const first = parser.token_index;
    assert(parser.peek() == .prose);
    const base = parser.scratch_count;
    const steps_max = parser.file_token_count - first;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        parser.push_operand(try add_line(parser, .prose, .prose));
        try push_attachments(parser);
        if (extent == .one_line or parser.peek() != .prose) break;
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(.text_run, first, .{ .lhs = list, .rhs = none });
}

/// The TAG and NOTE lines after a text line or a title, which belong to it.
pub fn push_attachments(parser: *Parser) ParseError!void {
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        switch (parser.peek()) {
            .tag => parser.push_operand(try add_line(parser, .tag, .tag)),
            .note => parser.push_operand(try parser.add_leaf(.note)),
            else => return,
        }
    }
}

/// A PROSE, PROMPT or TAG token and its inline heads. An error in its text is recorded
/// once, at the token, and ends its heads; the token still stands.
pub fn add_line(parser: *Parser, tag: Node.Tag, kind: line_text.Kind) ParseError!NodeIndex {
    assert(tag == .prose or tag == .prompt or tag == .tag);
    const token = parser.consume();
    const start = parser.buffers.token_starts[token];
    const end = tokenizer.token_end(parser.source, start, parser.buffers.token_tags[token]);
    const result = line_text.scan(parser.source, start, end, kind, parser.buffers.pieces);
    const base = parser.scratch_count;
    if (result.@"error") |failure| {
        try parser.report(.from_line_text(failure.kind), token);
    } else {
        try push_heads(parser, result.pieces);
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(tag, token, .{ .lhs = list, .rhs = none });
}

/// The nodes of a line token's inline heads, up to the first that has an error, which
/// stays as a `broken` node.
fn push_heads(parser: *Parser, pieces: []const line_text.Piece) ParseError!void {
    for (pieces) |piece| {
        const kind: InlineHeadKind = switch (piece.tag) {
            .expression_head => .expression,
            .form_head => .form,
            else => continue,
        };
        const first_node = parser.node_count;
        const first_token = parser.token_count;
        const head = parser.parse_inline_head(kind, piece.start, piece.end) catch |failure| {
            if (failure != error.SyntaxError) return failure;
            // The head's tokens were appended before its error.
            assert(first_token < parser.token_count);
            parser.push_operand(try parser.add_broken(first_node, first_token));
            return;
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
            const arguments = try parser_expressions.parse_arguments(parser);
            return parser.add_node(.call, token, .{ .lhs = path, .rhs = arguments });
        },
        .colon => return parse_spoken(parser, path),
        else => return parser.fail(.expected_path_row, token),
    };
    _ = parser.consume();
    // In `x + v` and `x - v`, `v` is one term (§5.3.2).
    const value = if (tag == .effect_set)
        try parser.parse_expression()
    else
        try parser.parse_product();
    const next = parser.peek();
    if (tag != .effect_set and (next == .plus or next == .minus)) {
        return parser.fail(.effect_one_term, parser.token_index);
    }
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
    parser.push_operand(try add_line(parser, .prose, .prose));
    try push_attachments(parser);
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(.spoken, colon, .{ .lhs = speaker, .rhs = list });
}

/// `BUILTIN ( args )` as a row.
fn parse_builtin_use(parser: *Parser) ParseError!NodeIndex {
    const builtin = parser.consume();
    assert(parser.buffers.token_tags[builtin] == .builtin);
    const arguments = try parser_expressions.parse_arguments(parser);
    return parser.add_node(.builtin_call, builtin, .{ .lhs = arguments, .rhs = none });
}

/// `go path [( name = expr {, name = expr} )]`.
fn parse_go(parser: *Parser) ParseError!NodeIndex {
    const keyword = parser.consume();
    if (parser.peek() != .identifier) return parser.fail(.expected_name, parser.token_index);
    const path = try parser.read_dotted(.path);
    var settings: u32 = none;
    if (parser.peek() == .paren_left) settings = try parse_settings(parser);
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
        try push_branch(parser, try parser.parse_expression());
        if (parser.peek() != .keyword_else) break;
        _ = parser.consume();
        switch (parser.peek()) {
            .keyword_if => _ = parser.consume(),
            .colon => {
                try push_branch(parser, none);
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
    try push_branch(parser, none);
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (parser.peek() == .keyword_else) : (steps += 1) {
        assert(steps < steps_max);
        _ = parser.consume();
        try push_branch(parser, none);
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(.variation, builtin, .{ .lhs = list, .rhs = none });
}

/// `: branch` as a `branch` node with its condition, or `none`.
fn push_branch(parser: *Parser, condition: NodeIndex) ParseError!void {
    if (parser.peek() != .colon) return parser.fail(.expected_colon, parser.token_index);
    const colon = parser.consume();
    const rows = try parse_branch_rows(parser);
    const data: Node.Data = .{ .lhs = condition, .rhs = rows };
    parser.push_operand(try parser.add_node(.branch, colon, data));
}

/// `branch_row {also : branch_row}`: the list of the rows; a fourth `also` is reported.
pub fn parse_branch_rows(parser: *Parser) ParseError!ast.ExtraIndex {
    const base = parser.scratch_count;
    parser.push_operand(try parse_branch_row(parser));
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
        parser.push_operand(try parse_branch_row(parser));
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return list;
}

/// The first tokens of a row (§5.9); `ask` opens a block instead.
pub fn is_row_start(tag: tokenizer.Tag) bool {
    return switch (tag) {
        .prose, .tag, .note, .identifier, .builtin => true,
        .keyword_go, .keyword_finish, .keyword_if => true,
        else => false,
    };
}

/// After an IDENT, the tokens that continue a path row, so the IDENT isn't an option's name.
pub fn continues_path_row(tag: tokenizer.Tag) bool {
    return switch (tag) {
        .equal, .plus, .minus, .paren_left, .colon, .dot_name => true,
        else => false,
    };
}
