//! The parser's declarations (spec §4, §14.3): a file's `var`, `enum`, `function`, `routine`,
//! `area`, `character`, prop and answer lines, and the lines of the area, character, routine
//! and table-function blocks. The file's level has no block: `step_file` reads one
//! declaration, and a declaration with a body opens a block on the stack
//! (parser_blocks.zig) that its `end` closes. One token decides each step (§15), two for
//! `extern` and for an extern routine's `@wait`.

const std = @import("std");
const assert = std.debug.assert;
const tokenizer = @import("tokenizer.zig");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const parser_rows = @import("parser_rows.zig");
const parser_blocks = @import("parser_blocks.zig");
const token_sets = @import("token_sets.zig");
const Parser = parser_module.Parser;
const ParseError = parser_module.ParseError;
const Block = parser_module.Block;
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const ParameterWord = @import("unit.zig").ParameterWord;
const none = ast.none;

/// One declaration at the file's level, outside every block. True at the end of the file.
pub fn step_file(parser: *Parser) ParseError!bool {
    assert(parser.blocks.is_empty());
    switch (parser.peek()) {
        .end_of_file => return true,
        .keyword_var => parser.push_operand(try parse_var(parser)),
        .keyword_enum => parser.push_operand(try parse_enum(parser)),
        .keyword_function => try open_function(parser),
        .keyword_routine => try open_routine(parser, .rows),
        .keyword_extern => switch (parser.peek_next()) {
            .keyword_function => {
                _ = parser.consume();
                try open_function(parser);
            },
            .keyword_routine => {
                _ = parser.consume();
                try open_routine(parser, .header);
            },
            else => return parser.fail(.expected_function_or_routine, parser.token_index + 1),
        },
        .keyword_area => try open_area(parser),
        .keyword_character => try open_character(parser),
        .keyword_actor => parser.push_operand(try parse_prop(parser)),
        .keyword_on => parser.push_operand(try parse_answer(parser)),
        else => return parser.fail(.expected_declaration, parser.token_index),
    }
    return false;
}

/// Reads a name token, or fails at what stands there.
fn expect_name(parser: *Parser) ParseError!void {
    if (parser.peek() != .identifier) return parser.fail(.expected_name, parser.token_index);
    _ = parser.consume();
}

/// Reads a token of `tag`, or fails with `failure` at what stands there.
fn expect(parser: *Parser, tag: tokenizer.Tag, failure: ast.Error.Tag) ParseError!void {
    if (parser.peek() != tag) return parser.fail(failure, parser.token_index);
    _ = parser.consume();
}

/// `var NAME = expr`.
fn parse_var(parser: *Parser) ParseError!NodeIndex {
    const keyword = parser.consume();
    try expect_name(parser);
    try expect(parser, .equal, .expected_equal);
    const value = try parser.parse_expression();
    return parser.add_node(.@"var", keyword, .{ .lhs = value, .rhs = none });
}

/// `enum NAME: .item [= [-] INT] {, .item [= [-] INT]}`.
fn parse_enum(parser: *Parser) ParseError!NodeIndex {
    const keyword = parser.consume();
    try expect_name(parser);
    try expect(parser, .colon, .expected_colon);
    const base = parser.scratch_count;
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        if (parser.peek() != .dot_name) return parser.fail(.expected_dot_name, parser.token_index);
        const item = parser.consume();
        var data: Node.Data = .{ .lhs = none, .rhs = none };
        if (parser.peek() == .equal) {
            _ = parser.consume();
            if (parser.peek() == .minus) data.rhs = parser.consume();
            if (parser.peek() != .integer) {
                return parser.fail(.expected_integer, parser.token_index);
            }
            data.lhs = parser.consume();
        }
        parser.push_operand(try parser.add_node(.enum_item, item, data));
        if (parser.peek() != .comma) break;
        _ = parser.consume();
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(.@"enum", keyword, .{ .lhs = list, .rhs = none });
}

/// `function NAME [params]`, then `= value`, or a table (a block until `end function`).
fn open_function(parser: *Parser) ParseError!void {
    assert(parser.peek() == .keyword_function);
    const keyword = parser.consume();
    try expect_name(parser);
    var parameters: u32 = none;
    if (parser.peek() == .paren_left) parameters = try parse_parameters(parser);
    switch (parser.peek()) {
        .equal => {
            _ = parser.consume();
            const value = try parse_value(parser);
            const data: Node.Data = .{ .lhs = parameters, .rhs = value };
            parser.push_operand(try parser.add_node(.function, keyword, data));
        },
        .keyword_if => {
            try parser_blocks.open_block(parser, .function_table, .header, keyword);
            parser.blocks.top().?.parameters = parameters;
        },
        else => return parser.fail(.expected_function_value, parser.token_index),
    }
}

/// A function's value: an expression, or a text line and its notes as a `text_run`.
fn parse_value(parser: *Parser) ParseError!NodeIndex {
    if (parser.peek() != .prose) return parser.parse_expression();
    const first = parser.token_index;
    const base = parser.scratch_count;
    parser.push_operand(try parser_rows.add_line(parser, .prose, .prose));
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (parser.peek() == .note) : (steps += 1) {
        assert(steps < steps_max);
        parser.push_operand(try parser.add_leaf(.note));
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(.text_run, first, .{ .lhs = list, .rhs = none });
}

/// A line of a table function: its first `if C: value`, then `else if C: value` lines, its
/// `else: value` and `end function`. `else` and the token after it decide (k = 2).
pub fn step_table(parser: *Parser, table: *Block) ParseError!void {
    assert(table.kind == .function_table);
    const token = parser.token_index;
    const tag = parser.peek();
    // The phase counts arms begun, broken ones too, so one bad arm is one error: `header`
    // before the first, `conditions` after an `if` arm, `rows` after the `else:` arm.
    switch (tag) {
        .keyword_if => if (table.phase == .header) {
            table.phase = .conditions;
            _ = parser.consume();
            return push_arm(parser, try parser.parse_expression());
        },
        .keyword_else => if (table.phase == .conditions) {
            _ = parser.consume();
            switch (parser.peek()) {
                .keyword_if => {
                    _ = parser.consume();
                    return push_arm(parser, try parser.parse_expression());
                },
                .colon => {
                    table.phase = .rows;
                    return push_arm(parser, none);
                },
                else => {
                    // The table's last arm, though broken: `end` needs no other.
                    table.phase = .rows;
                    return parser.fail(.expected_if_or_colon, parser.token_index);
                },
            }
        },
        .keyword_end => {
            if (table.phase != .rows) parser.report(.expected_else_arm, token);
            return parser_blocks.close_at_end(parser);
        },
        else => if (token_sets.unended_closers_of(.function_table).contains(tag)) {
            parser.report_missing_end(.missing_end_function, table.token);
            return parser_blocks.close_block(parser);
        },
    }
    return parser.fail(.expected_table_line, token);
}

/// `: value` as a `table_arm` with its condition, or `none`.
fn push_arm(parser: *Parser, condition: NodeIndex) ParseError!void {
    if (parser.peek() != .colon) return parser.fail(.expected_colon, parser.token_index);
    const colon = parser.consume();
    const value = try parse_value(parser);
    const data: Node.Data = .{ .lhs = condition, .rhs = value };
    parser.push_operand(try parser.add_node(.table_arm, colon, data));
}

/// `( [name [: type] {, name [: type]}] )`, as a list of `parameter` nodes. A type is `.Enum`,
/// `int`, `float`, `bool` or `text`, and an `int` may have a range (spec §4.5.8).
fn parse_parameters(parser: *Parser) ParseError!ast.ExtraIndex {
    assert(parser.peek() == .paren_left);
    _ = parser.consume();
    const base = parser.scratch_count;
    if (parser.peek() == .paren_right) {
        _ = parser.consume();
        return parser.add_list(&.{});
    }
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        if (parser.peek() != .identifier) return parser.fail(.expected_name, parser.token_index);
        const name = parser.consume();
        const data = try parse_parameter_type(parser);
        parser.push_operand(try parser.add_node(.parameter, name, data));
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

/// `[: type]`: the type's token, and the `)` of its range `( [-] INT , [-] INT )`, each if it
/// has one.
fn parse_parameter_type(parser: *Parser) ParseError!Node.Data {
    var data: Node.Data = .{ .lhs = none, .rhs = none };
    if (parser.peek() != .colon) return data;
    _ = parser.consume();
    if (!is_parameter_type(parser)) {
        return parser.fail(.expected_parameter_type, parser.token_index);
    }
    data.lhs = parser.consume();
    if (parser.peek() != .paren_left) return data;
    const tree = parser.tree();
    if (tree.token_tags[data.lhs] != .identifier) return data;
    // Only an `int` has a range: after another word, the `(` is the error.
    if (ParameterWord.of(tree.token_text(data.lhs)).? != .int) return data;
    _ = parser.consume();
    try expect_bound(parser);
    try expect(parser, .comma, .expected_comma);
    try expect_bound(parser);
    if (parser.peek() != .paren_right) {
        return parser.fail(.expected_paren_right, parser.token_index);
    }
    data.rhs = parser.consume();
    assert(data.rhs > data.lhs);
    return data;
}

/// An end of a range: `[-] INT`.
fn expect_bound(parser: *Parser) ParseError!void {
    if (parser.peek() == .minus) _ = parser.consume();
    try expect(parser, .integer, .expected_integer);
}

/// Whether the next token is a parameter's type: a dot name, or a word that is one.
fn is_parameter_type(parser: *const Parser) bool {
    assert(parser.token_index > 0);
    return switch (parser.peek()) {
        .dot_name => true,
        .identifier => type: {
            const tree = parser.tree();
            break :type ParameterWord.of(tree.token_text(parser.token_index)) != null;
        },
        else => false,
    };
}

/// `routine NAME [params]`, or after `extern`, `routine NAME [params] [@wait] {NOTE}`: an
/// extern routine stays in its header phase until a row starts its body.
fn open_routine(parser: *Parser, phase: parser_module.Phase) ParseError!void {
    assert(parser.peek() == .keyword_routine);
    assert(phase == .rows or phase == .header);
    try parser_blocks.push_block(parser, .routine, phase);
    const routine = parser.blocks.top().?;
    try expect_name(parser);
    if (parser.peek() == .paren_left) routine.parameters = try parse_parameters(parser);
    // A built-in not followed by `(` or `:` is the header word; else it starts the body.
    if (parser.peek() == .builtin) {
        const next = parser.peek_next();
        if (next != .paren_left and next != .colon) {
            // Only an extern routine has one: the word is read, and dropped, so the body
            // still reads as rows.
            if (phase == .rows) {
                parser.report(.header_word_not_extern, parser.token_index);
                _ = parser.consume();
                return;
            }
            routine.word = parser.consume();
        }
    }
    if (phase == .rows) return;
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (parser.peek() == .note) : (steps += 1) {
        assert(steps < steps_max);
        parser.push_operand(try parser.add_leaf(.note));
    }
}

/// A line of a routine: a row or `end routine`. An extern routine's header ends without a
/// body at anything but a row or `end`.
pub fn step_routine(parser: *Parser, routine: *Block) ParseError!void {
    assert(routine.kind == .routine);
    const token = parser.token_index;
    const tag = parser.peek();
    if (routine.phase == .header) {
        if (tag == .keyword_end) {
            parser.report(.empty_routine_body, token);
            return parser_blocks.close_at_end(parser);
        }
        if (!token_sets.row_start.contains(tag)) return parser_blocks.close_block(parser);
        routine.phase = .rows;
    }
    if (token_sets.row_start.contains(tag)) {
        return parser.push_operand(try parser_rows.parse_row(parser));
    }
    switch (tag) {
        .keyword_end => return parser_blocks.close_at_end(parser),
        .keyword_ask => {
            // Reported, not stopped: its options and `end ask` still read as an ask's.
            parser.report(.ask_in_routine, token);
            return parser_blocks.push_block(parser, .ask, .rows);
        },
        .keyword_else, .keyword_also => return parser.fail(.continuation_without_group, token),
        else => if (token_sets.unended_closers_of(.routine).contains(tag)) {
            parser.report_missing_end(.missing_end_routine, routine.token);
            return parser_blocks.close_block(parser);
        },
    }
    return parser.fail(.expected_body_line, token);
}

/// `area NAME [bark] [BUILTIN]`.
fn open_area(parser: *Parser) ParseError!void {
    try parser_blocks.push_block(parser, .area, .conditions);
    const area = parser.blocks.top().?;
    assert(area.kind == .area);
    try expect_name(parser);
    if (parser.peek() == .keyword_bark) _ = parser.consume();
    if (parser.peek() == .builtin) area.word = parser.consume();
}

/// A line of an area: a `var` before the first cue, a cue, or `end area`.
pub fn step_area(parser: *Parser, area: *Block) ParseError!void {
    assert(area.kind == .area);
    const token = parser.token_index;
    const tag = parser.peek();
    switch (tag) {
        .keyword_var => {
            // Reported and still read, so the lines after it are too.
            if (area.phase == .rows) parser.report(.misplaced_var, token);
            return parser.push_operand(try parse_var(parser));
        },
        .keyword_cue => {
            area.phase = .rows;
            return parser_blocks.open_cue(parser);
        },
        .keyword_end => return parser_blocks.close_at_end(parser),
        else => if (token_sets.unended_closers_of(.area).contains(tag)) {
            parser.report_missing_end(.missing_end_area, area.token);
            return parser_blocks.close_block(parser);
        },
    }
    return parser.fail(.expected_area_line, token);
}

/// `character NAME`, then its name line with its tags and notes.
fn open_character(parser: *Parser) ParseError!void {
    try parser_blocks.push_block(parser, .character, .header);
    assert(parser.blocks.top().?.kind == .character);
    try expect_name(parser);
    if (parser.peek() != .prose) return parser.fail(.expected_name_line, parser.token_index);
    parser.push_operand(try parser_rows.add_line(parser, .prose, .prose));
    try parser_rows.push_attachments(parser);
}

/// A line of a character: its `actor` line right after the name line, `var` and `on`
/// lines, then cues and `end character`.
pub fn step_character(parser: *Parser, character: *Block) ParseError!void {
    assert(character.kind == .character);
    const token = parser.token_index;
    const tag = parser.peek();
    switch (tag) {
        // A line out of order is reported and still read, so the lines after it are too.
        .keyword_actor => {
            if (character.phase != .header) parser.report(.misplaced_actor, token);
            if (character.phase == .header) character.phase = .conditions;
            const keyword = parser.consume();
            try expect(parser, .string, .expected_string);
            const node = try parser.add_node(.actor, keyword, .{ .lhs = none, .rhs = none });
            return parser.push_operand(node);
        },
        .keyword_var => {
            if (character.phase == .rows) parser.report(.misplaced_var, token);
            if (character.phase != .rows) character.phase = .conditions;
            return parser.push_operand(try parse_var(parser));
        },
        .keyword_on => {
            if (character.phase == .rows) parser.report(.misplaced_answer, token);
            if (character.phase != .rows) character.phase = .conditions;
            return parser.push_operand(try parse_answer(parser));
        },
        .keyword_cue => {
            character.phase = .rows;
            return parser_blocks.open_cue(parser);
        },
        .keyword_end => return parser_blocks.close_at_end(parser),
        else => if (token_sets.unended_closers_of(.character).contains(tag)) {
            parser.report_missing_end(.missing_end_character, character.token);
            return parser_blocks.close_block(parser);
        },
    }
    return parser.fail(.expected_character_line, token);
}

/// `actor NAME "handle"`.
fn parse_prop(parser: *Parser) ParseError!NodeIndex {
    const keyword = parser.consume();
    try expect_name(parser);
    try expect(parser, .string, .expected_string);
    return parser.add_node(.prop, keyword, .{ .lhs = none, .rhs = none });
}

/// `on EVENT [( key )] : path {or path}`.
fn parse_answer(parser: *Parser) ParseError!NodeIndex {
    const keyword = parser.consume();
    assert(parser.buffers.token_tags[keyword] == .keyword_on);
    try expect_name(parser);
    var key: u32 = none;
    if (parser.peek() == .paren_left) key = try parse_answer_key(parser);
    try expect(parser, .colon, .expected_colon);
    const base = parser.scratch_count;
    const steps_max = parser.file_token_count - parser.token_index;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps < steps_max);
        if (parser.peek() != .identifier) return parser.fail(.expected_name, parser.token_index);
        parser.push_operand(try parser.read_dotted(.path));
        if (parser.peek() != .keyword_or) break;
        _ = parser.consume();
    }
    const list = try parser.add_list(parser.buffers.scratch[base..parser.scratch_count]);
    parser.scratch_count = base;
    return parser.add_node(.answer, keyword, .{ .lhs = key, .rhs = list });
}

/// `( path [, .item] )` or `( .item )`: IDENT or DOT_NAME decides (§15).
fn parse_answer_key(parser: *Parser) ParseError!NodeIndex {
    const open = parser.consume();
    var data: Node.Data = .{ .lhs = none, .rhs = none };
    switch (parser.peek()) {
        .identifier => {
            data.lhs = try parser.read_dotted(.path);
            if (parser.peek() == .comma) {
                _ = parser.consume();
                if (parser.peek() != .dot_name) {
                    return parser.fail(.expected_dot_name, parser.token_index);
                }
                data.rhs = try parser.read_dotted(.item);
            }
        },
        .dot_name => data.lhs = try parser.read_dotted(.item),
        else => return parser.fail(.expected_answer_key, parser.token_index),
    }
    try expect(parser, .paren_right, .expected_paren_right);
    return parser.add_node(.answer_key, open, data);
}
