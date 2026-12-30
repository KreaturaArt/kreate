//! The parser's block stack (spec §14.4, §15): the file's main loop, the lines of cues,
//! options and asks, the closing of blocks at `end` (or, for an option, at a separator), and
//! recovery after a syntax error. parser_declarations.zig reads the file's level and the
//! lines of areas, characters, routines and table functions.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer = @import("tokenizer.zig");
const line_text = @import("line_text.zig");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const parser_rows = @import("parser_rows.zig");
const parser_declarations = @import("parser_declarations.zig");
const Parser = parser_module.Parser;
const ParseError = parser_module.ParseError;
const Block = parser_module.Block;
const BlockKind = parser_module.BlockKind;
const Phase = parser_module.Phase;
const nesting_max = parser_module.nesting_max;
const Node = ast.Node;
const TokenIndex = ast.TokenIndex;
const none = ast.none;

/// Reads the file: its story tags and notes, then declarations until the end of the file,
/// and makes them the root's list. A syntax error is recorded, the line it stopped stays as
/// a `broken` node, and the parser recovers (`recover`); only a full buffer stops it.
pub fn parse_file(parser: *Parser) ParseError!ast.ExtraIndex {
    assert(parser.token_index == 0 and parser.blocks.is_empty());
    assert(parser.scratch_count == 0);
    // `story = {TAG | NOTE} {top}`: a text error in a tag is recorded and stops nothing.
    while (parser.peek() == .tag or parser.peek() == .note) {
        const node = if (parser.peek() == .tag)
            try parser_rows.add_line(parser, .tag, .tag)
        else
            try parser.add_leaf(.note);
        parser.push_operand(node);
    }
    // Each step reads a token or closes a block that a token opened.
    const steps_max = 2 * parser.file_token_count;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        const start = parser.token_index;
        const base = parser.scratch_count;
        const first_node = parser.node_count;
        const done = step_block(parser) catch |failure| {
            if (failure != error.SyntaxError) return failure;
            // The line stays as a `broken` node where it stood, with what it read.
            parser.scratch_count = base;
            parser.push_operand(try parser.add_broken(first_node, start));
            recover(parser, start);
            continue;
        };
        if (done) break;
    }
    assert(parser.blocks.is_empty() and parser.asks_open == 0);
    const list = try parser.add_list(parser.buffers.scratch[0..parser.scratch_count]);
    parser.scratch_count = 0;
    // The root is added first, so its list is the one word written after its node.
    assert(parser.buffers.node_tags[0] == .root);
    assert(ast.word_fits(ast.Node.Tag.root.shape().lhs, list, .{
        .node = parser.node_count,
        .tokens = parser.token_count,
        .extra = parser.extra_count,
        .errors = parser.error_count,
    }));
    parser.buffers.node_data[0].lhs = list;
    return list;
}

/// One line of the block on top, or of the file. True at the end of the file.
pub fn step_block(parser: *Parser) ParseError!bool {
    const block = parser.blocks.top() orelse return parser_declarations.step_file(parser);
    switch (block.kind) {
        .area => try parser_declarations.step_area(parser, block),
        .character => try parser_declarations.step_character(parser, block),
        .routine => try parser_declarations.step_routine(parser, block),
        .function_table => try parser_declarations.step_table(parser, block),
        .cue => try step_cue(parser, block),
        .option => try step_option(parser, block),
        .ask => try step_ask(parser, block),
    }
    return false;
}

/// `cue NAME [once | again | side [again]]`.
pub fn open_cue(parser: *Parser) ParseError!void {
    try push_block(parser, .cue, .header);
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
pub fn push_block(parser: *Parser, kind: BlockKind, phase: Phase) ParseError!void {
    const token = parser.token_index;
    try open_block(parser, kind, phase, token);
    _ = parser.consume();
    if (kind == .ask) {
        // Reported, not stopped: the ask's lines still read as its own.
        const too_deep = parser.asks_open == limits.waiting_asks_max;
        if (too_deep) parser.report(.ask_too_deep, token);
        parser.asks_open += 1;
    }
}

/// Opens a block whose opening token, already read, is `token`.
pub fn open_block(
    parser: *Parser,
    kind: BlockKind,
    phase: Phase,
    token: TokenIndex,
) ParseError!void {
    assert(token <= parser.token_index);
    try parser.check_depth();
    parser.blocks.push(.{
        .kind = kind,
        .token = token,
        .scratch_base = parser.scratch_count,
        .phase = phase,
    }) catch unreachable; // `depth` is below `nesting_max`.
}

/// Whether `tag` can't stand in a block of this kind but opens what follows it, so the
/// block lacks its `end` (or, for a routine still in its header, has no body).
pub fn closes_unended(kind: BlockKind, tag: tokenizer.Tag) bool {
    assert(kind != .option);
    const declaration = switch (tag) {
        .keyword_area, .keyword_character, .keyword_routine, .keyword_function => true,
        .keyword_extern, .keyword_enum, .end_of_file => true,
        else => false,
    };
    const actor_or_answer = tag == .keyword_actor or tag == .keyword_on;
    return switch (kind) {
        .character => declaration,
        .area => declaration or actor_or_answer,
        .cue, .ask => declaration or actor_or_answer or tag == .keyword_cue,
        .routine, .function_table => declaration or actor_or_answer or tag == .keyword_var,
        .option => unreachable,
    };
}

/// The error for a block of this kind that no `end` closes.
pub fn missing_end(kind: BlockKind) ast.Error.Tag {
    return switch (kind) {
        .area => .missing_end_area,
        .character => .missing_end_character,
        .routine => .missing_end_routine,
        .function_table => .missing_end_function,
        .cue => .missing_end_cue,
        .ask => .missing_end_ask,
        .option => unreachable,
    };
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
        // A line out of order is reported and still read, so the lines after it are too.
        .keyword_needs => {
            if (cue.phase == .rows or cue.phase == .options) {
                parser.report(.misplaced_needs, token);
            } else cue.phase = .conditions;
            return push_condition(parser, .needs);
        },
        .keyword_wants => {
            parser.report(.misplaced_wants, token);
            return push_condition(parser, .wants);
        },
        .keyword_do, .keyword_say => {
            cue.phase = .options;
            return open_option(parser);
        },
        .keyword_with => {
            cue.phase = .options;
            return push_join(parser);
        },
        .keyword_end => return close_at_end(parser),
        else => if (closes_unended(.cue, tag)) {
            parser.report_missing_end(.missing_end_cue, cue.token);
            return close_block(parser);
        },
    }
    const row = tag == .keyword_ask or parser_rows.is_row_start(tag);
    if (row and cue.phase == .options) {
        // A row is reported and still read; an `ask` would bring its own lines with it.
        if (tag == .keyword_ask) return parser.fail(.row_after_options, token);
        parser.report(.row_after_options, token);
    }
    return step_body_row(parser, cue);
}

/// A line of an option: `needs`, `wants`, its refusal or a row. Anything else closes it
/// (a separator such as `do`, `say` or `with`, or `end`) for the block below to read.
fn step_option(parser: *Parser, option: *Block) ParseError!void {
    assert(option.kind == .option);
    const token = parser.token_index;
    const tag = parser.peek();
    switch (tag) {
        // A line out of order is reported and still read, so the lines after it are too.
        .keyword_needs => {
            if (option.phase != .conditions) parser.report(.misplaced_needs, token);
            return push_condition(parser, .needs);
        },
        .keyword_wants => {
            if (option.phase != .conditions) parser.report(.misplaced_wants, token);
            return push_condition(parser, .wants);
        },
        .keyword_else => if (option.phase == .conditions) {
            option.phase = .rows;
            return push_refusal(parser);
        } else if (parser.peek_next() == .colon) {
            // `else:` among the rows continues no group; it reads as a late refusal.
            parser.report(.continuation_without_group, token);
            return push_refusal(parser);
        },
        else => {},
    }
    const row = tag == .keyword_ask or parser_rows.is_row_start(tag);
    if (row or tag == .keyword_else or tag == .keyword_also) return step_body_row(parser, option);
    return close_block(parser);
}

/// A line of an ask: an option or `end`.
fn step_ask(parser: *Parser, ask: *Block) ParseError!void {
    assert(ask.kind == .ask);
    const token = parser.token_index;
    const tag = parser.peek();
    switch (tag) {
        .keyword_do, .keyword_say => return open_option(parser),
        .keyword_end => return close_at_end(parser),
        .keyword_with => return parser.fail(.join_in_ask, token),
        else => if (closes_unended(.ask, tag)) {
            parser.report_missing_end(.missing_end_ask, ask.token);
            return close_block(parser);
        },
    }
    return parser.fail(.expected_option, token);
}

/// A row of a cue or an option, or an `ask`, which opens a block.
fn step_body_row(parser: *Parser, block: *Block) ParseError!void {
    assert(block.kind == .cue or block.kind == .option);
    const tag = parser.peek();
    if (tag == .keyword_ask) {
        block.phase = .rows;
        return push_block(parser, .ask, .rows);
    }
    if (parser_rows.is_row_start(tag)) {
        block.phase = .rows;
        return parser.push_operand(try parser_rows.parse_row(parser));
    }
    if (tag == .keyword_else or tag == .keyword_also) {
        return parser.fail(.continuation_without_group, parser.token_index);
    }
    return parser.fail(.expected_body_line, parser.token_index);
}

/// At `end`: closes the block on top when the word names it. When the word names a block
/// further down, the one on top lacks its `end`: it is reported at its opener and closed,
/// and the `end` is read again by the block below.
pub fn close_at_end(parser: *Parser) ParseError!void {
    const block = parser.blocks.top().?;
    assert(block.kind != .option);
    assert(parser.peek() == .keyword_end);
    const word = parser.token_index + 1;
    const target = kind_of_word(parser.buffers.token_tags[word]);
    if (target == block.kind) {
        _ = parser.consume();
        _ = parser.consume();
        return close_block(parser);
    }
    if (target != null and parser.block_open(target.?)) {
        parser.report_missing_end(missing_end(block.kind), block.token);
        return close_block(parser);
    }
    return parser.fail(.unmatched_end, word);
}

/// The kind of block that `end` and a token of this tag close.
fn kind_of_word(tag: tokenizer.Tag) ?BlockKind {
    return switch (tag) {
        .keyword_area => .area,
        .keyword_character => .character,
        .keyword_routine => .routine,
        .keyword_function => .function_table,
        .keyword_cue => .cue,
        .keyword_ask => .ask,
        else => null,
    };
}

/// Whether a block of this kind ends at `token`, with `end` and its word.
pub fn is_end_of(tree: *const ast.Ast, token: TokenIndex, kind: BlockKind) bool {
    assert(token < tree.token_tags.len and kind != .option);
    // The file's tokens end in an `end_of_file`, so a word follows.
    if (tree.token_tags[token] != .keyword_end) return false;
    return kind_of_word(tree.token_tags[token + 1]) == kind;
}

/// Pops the block on top and makes its node a child of the block below, or of the file.
pub fn close_block(parser: *Parser) ParseError!void {
    const block = parser.blocks.pop().?;
    assert(parser.scratch_count >= block.scratch_base);
    const children = parser.buffers.scratch[block.scratch_base..parser.scratch_count];
    if (block.kind == .ask) {
        assert(parser.asks_open > 0);
        parser.asks_open -= 1;
        if (children.len == 0) parser.report(.expected_option, block.token);
    }
    const list = try parser.add_list(children);
    const token = block.token;
    const node = switch (block.kind) {
        .area => try parser.add_node(.area, token, .{ .lhs = list, .rhs = block.word }),
        .character => try parser.add_node(.character, token, .{ .lhs = list, .rhs = none }),
        .routine => routine: {
            const header = try parser.add_extra(&.{ block.parameters, block.word });
            const data: Node.Data = .{ .lhs = header, .rhs = list };
            break :routine try parser.add_node(.routine, token, data);
        },
        .function_table => table: {
            const data: Node.Data = .{ .lhs = block.parameters, .rhs = list };
            break :table try parser.add_node(.function_table, token, data);
        },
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
    try push_block(parser, .option, .conditions);
    const option = parser.blocks.top().?;
    if (parser.peek() == .identifier and !parser_rows.continues_path_row(parser.peek_next())) {
        option.name = parser.consume();
    }
    if (parser.peek() == .keyword_once or parser.peek() == .keyword_again) {
        option.word = parser.consume();
    }
    if (parser.peek() != .prompt) return;
    const kind: line_text.Kind = if (keyword == .keyword_do) .do_prompt else .say_prompt;
    const base = parser.scratch_count;
    parser.push_operand(try parser_rows.add_line(parser, .prompt, kind));
    try parser_rows.push_attachments(parser);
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
    const rows = try parser_rows.parse_branch_rows(parser);
    parser.push_operand(try parser.add_node(.refusal, keyword, .{ .lhs = rows, .rhs = none }));
}

/// After a syntax error: skips to the next line whose first token starts a line of the
/// block on top (`resumes`), or, outside every block, a declaration. It reads at least one
/// token when the failed step read none, so the parse goes on.
pub fn recover(parser: *Parser, start: TokenIndex) void {
    assert(parser.frames.is_empty() and parser.arguments_open == 0);
    if (parser.token_index == start and parser.peek() != .end_of_file) {
        parser.token_index += 1;
    }
    const kind: ?BlockKind = if (parser.blocks.top()) |block| block.kind else null;
    const tree = parser.tree();
    while (parser.peek() != .end_of_file) : (parser.token_index += 1) {
        const tag = parser.peek();
        if (resumes(kind, tag) and tree.starts_line(parser.token_index)) return;
    }
}

/// The first tokens of a line of a block of this kind, or of the file, where `recover`
/// resumes: a declaration always starts one, since it ends an unclosed block (§15), and
/// `end` one in a block.
pub fn resumes(kind: ?BlockKind, tag: tokenizer.Tag) bool {
    if (starts_declaration(tag)) return true;
    const block = kind orelse return false;
    if (tag == .keyword_end) return true;
    return switch (block) {
        .area => tag == .keyword_cue,
        .character => tag == .keyword_cue,
        .function_table => tag == .keyword_if or tag == .keyword_else,
        .cue, .option, .ask, .routine => parser_rows.is_row_start(tag) or switch (tag) {
            .keyword_ask, .keyword_needs, .keyword_wants, .keyword_do, .keyword_say => true,
            .keyword_with, .keyword_cue => true,
            else => false,
        },
    };
}

/// The keywords that start a declaration at the file's level (§15).
pub fn starts_declaration(tag: tokenizer.Tag) bool {
    return switch (tag) {
        .keyword_var, .keyword_enum, .keyword_function, .keyword_extern => true,
        .keyword_routine, .keyword_area, .keyword_character, .keyword_actor => true,
        .keyword_on => true,
        else => false,
    };
}
