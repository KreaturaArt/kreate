//! The syntax tree of a `.krt` file, in the style of Zig's `std.zig.Ast` (goals §5.2): the
//! source, its tokens, nodes and errors, all as struct-of-arrays in buffers the caller gives
//! (parser.zig's `Buffers`), with `u32` indices between them.
//!
//! A node is a tag, a main token and two `u32` words, `lhs` and `rhs`. What the words hold
//! depends on the tag (see `Node.Tag`). A list (call arguments, set items) lives in
//! `extra_data` as its length followed by its node indices; a node holds the list's index.
//! Children are always added before their parent, so a child's index is below its parent's.
//!
//! The tokens are the file's, ending in its `end_of_file`, followed by the tokens of every
//! inline head the parser read (line_text.zig's `expression_head` and `form_head` pieces),
//! each head's run ending in an `end_of_file` token at the head's end. Their starts are
//! offsets into the same source, so `main_token` and an error's token always index one
//! token array.

const std = @import("std");
const assert = std.debug.assert;
const tokenizer = @import("tokenizer.zig");
const line_text = @import("line_text.zig");

pub const TokenIndex = u32;
pub const NodeIndex = u32;
pub const ExtraIndex = u32;

/// An optional index that isn't there.
pub const none: u32 = std.math.maxInt(u32);

pub const Node = struct {
    tag: Tag,
    main_token: TokenIndex,
    data: Data,

    pub const Data = struct {
        lhs: u32,
        rhs: u32,
    };

    /// Each tag says what its main token is and what `lhs` and `rhs` hold; an unused word is
    /// `none`. `Tag.shape` says the same for code, and `Ast.children` walks it.
    pub const Tag = enum(u8) {
        /// Node 0, the file. `lhs` is the list of its top-level nodes (`Parser.parse_file`):
        /// the story's `tag` and `note` nodes at the top, then its declarations; `none`
        /// until the file is parsed.
        root,

        // Declarations (spec §4, §14.3). A declaration's name is the token after its main
        // token. A `function` or `routine` is extern when the token before its main token
        // is `extern`.
        /// `var NAME = expr`: main token `var`, `lhs` the starting value.
        @"var",
        /// `enum NAME: items`: main token `enum`, `lhs` the list of `enum_item` nodes.
        @"enum",
        /// `.item [= [-] INT]`: main token the DOT_NAME, `lhs` the INT token or `none`, `rhs`
        /// the `-` token or `none`.
        enum_item,
        /// `function NAME [params] = value`: main token `function`, `lhs` the list of
        /// `parameter` nodes or `none`, `rhs` the value: an expression, or a `text_run` of one
        /// `prose` and its `note` nodes.
        function,
        /// `function NAME [params]` with a table: as `function`, `rhs` the list of its
        /// `table_arm` nodes, the last one the `else:` arm.
        function_table,
        /// `if C: value`, `else if C: value`, `else: value`: main token its `:`, `lhs` the
        /// condition or `none`, `rhs` the value.
        table_arm,
        /// `name [: type]`: main token the name, `lhs` the type's token or `none`: a DOT_NAME,
        /// or an IDENT that is `int`, `float`, `bool` or `text`. After an `int` with a range,
        /// `int(1, 999)`, `rhs` is the range's `)`, else `none`.
        parameter,
        /// `[extern] routine NAME [params] [@wait]`: main token `routine`, `lhs` the index of
        /// its header in `extra_data` (`RoutineHeader`), `rhs` the list of its rows. An extern
        /// routine's list starts with the `note` nodes of its header; it has a body when
        /// anything else follows them.
        routine,
        /// `area NAME [bark] [BUILTIN]`: main token `area` (`bark` is the token after the
        /// name, when it is there), `lhs` the list of its `var` and `cue` nodes, `rhs` its
        /// play word (the BUILTIN) or `none`.
        area,
        /// `character NAME`: main token `character`, `lhs` the list of its name line's
        /// `prose`, that line's `tag` and `note` nodes, its `actor`, `var` and `answer` nodes
        /// and its cues.
        character,
        /// `actor "handle"` in a character: main token `actor`; the STRING is the next token.
        actor,
        /// `actor NAME "handle"`: main token `actor`; the STRING follows the name.
        prop,
        /// `on EVENT [(key)]: a or b`: main token `on` (the event is the next token), `lhs`
        /// the `answer_key` or `none`, `rhs` the list of the areas' paths.
        answer,
        /// `(path [, .item])` or `(.item)`: main token `(`, `lhs` the path or item, `rhs`
        /// the item after a path, or `none`.
        answer_key,

        // Cues, options and `ask` (spec §4.7, §4.8, §5.8, §14.4). Their lists keep the
        // source order, which the parser checked: a cue's notes, needs, rows, then its
        // options and joins; an option's needs and wants, its refusal, then its rows.
        /// `cue NAME [word]`: main token `cue` (its name is the next token), `lhs` the list of
        /// its notes, `needs`, rows, options and joins, `rhs` its word (`once`, `again` or
        /// `side`, which an `again` may follow) or `none`.
        cue,
        /// `do` or `say`: main token the keyword, `lhs` the index of its header in
        /// `extra_data` (`OptionHeader`), `rhs` the list of its `needs`, `wants`, refusal and
        /// rows.
        option,
        /// `ask … end ask`: main token `ask`, `lhs` the list of its options.
        ask,
        /// `with a, b`: main token `with`, `lhs` the list of path nodes.
        join,
        /// `needs C` and `wants C`: main token the keyword, `lhs` the condition.
        needs,
        wants,
        /// `else: ROW` after an option's `needs` and `wants`: main token `else`, `lhs` the
        /// list of its branch rows (the row, then its `also:` rows).
        refusal,

        // Rows (spec §5, §14.5).
        /// Adjacent text lines: main token the first PROSE, `lhs` the list of its `prose`,
        /// `tag` and `note` nodes, in order; a TAG or NOTE belongs to the PROSE before it.
        text_run,
        /// A PROSE, PROMPT or TAG token: main token the token, `lhs` the list of the nodes of
        /// its inline heads, in the order line_text.scan finds their pieces. As a row, a
        /// `tag` is a TAG not after text.
        prose,
        prompt,
        tag,
        /// A NOTE token; as a row, a note not after text.
        note,
        /// `path: [(tone)] | text`: main token the `:` (when the token after it is `(`, the
        /// tone is the one after that), `lhs` the speaker's path, `rhs` the list of its
        /// `prose` and the `tag` and `note` nodes after it.
        spoken,
        /// `path = expr`, `path + product`, `path - product`: main token the operator, `lhs`
        /// the path, `rhs` the value.
        effect_set,
        effect_add,
        effect_subtract,
        // A use is a `call` or `builtin_call` node standing as a row.
        /// `go path [(settings)]`: main token `go`, `lhs` the path, `rhs` the list of
        /// `setting` nodes, or `none` without `( )`.
        go,
        /// `name = expr` in a `go`: main token the name, `lhs` the value.
        setting,
        /// The `finish` token.
        finish,
        /// `if c: … {else if c: …} [else: …]`: main token the first `if`, `lhs` the list
        /// of its `branch` nodes.
        if_group,
        /// `@stopping: … {else: …}`: main token the BUILTIN, `lhs` the list of its `branch`
        /// nodes.
        variation,
        /// One branch of a row group: main token its `:`, `lhs` its condition or `none`
        /// (`else:`, a variation's choice), `rhs` the list of its row and its `also:` rows.
        branch,

        // Expressions (spec §6.1, §14.6).
        /// The INT token.
        integer,
        /// The FLOAT token.
        float,
        /// The STRING token.
        string,
        /// `market.wren`: main token the IDENT, `lhs` the path's last token (the IDENT itself
        /// or its last DOT_NAME). `true` and `false` are paths.
        path,
        /// `.Clue.moth`: main token the first DOT_NAME, `lhs` the last token.
        item,
        /// `[a, b]`: main token `[`, `lhs` the list of items.
        set,
        /// `(expr)`: main token `(`, `lhs` the expression, `rhs` the `)` token.
        grouped,
        /// `path(args)`: main token `(`, `lhs` the path node, `rhs` the list of arguments.
        call,
        /// `@name(args)`: main token the BUILTIN, `lhs` the list of arguments.
        builtin_call,
        /// Prefix operators: main token the operator, `lhs` the operand.
        negate,
        not,
        /// Binary operators: main token the operator, `lhs` and `rhs` the operands.
        multiply,
        divide,
        add,
        subtract,
        equal,
        not_equal,
        less,
        less_equal,
        greater,
        greater_equal,
        has,
        lacks,
        @"and",
        @"or",

        // Inline text-form heads (spec §6.2): the code up to the form's `:`. The text choices
        // after it are no nodes: line_text.scan finds them again from the line token.
        /// `if c`: main token `if`, `lhs` the condition.
        form_if,
        /// `@em` or `@plural(n)`: main token the BUILTIN, `lhs` the list of arguments, or
        /// `none` without `( )`.
        form_builtin,

        /// A line, or an inline head, that a syntax error stopped (`Parser.add_broken`): main
        /// token its first token, `lhs` the list of the complete subtrees it read before the
        /// error, in source order, `rhs` the index of its error in `errors`, or `none` when
        /// that was only counted. It stands where the line would have: in its block's list,
        /// the file's, or its line token's.
        broken,

        pub fn is_binary(tag: Tag) bool {
            const first = @backingInt(Tag.multiply);
            const last = @backingInt(Tag.@"or");
            return @backingInt(tag) >= first and @backingInt(tag) <= last;
        }

        pub fn is_prefix(tag: Tag) bool {
            return tag == .negate or tag == .not;
        }

        /// What `lhs` and `rhs` hold, as the comments above say. Everything that walks a
        /// node's data goes through this.
        pub fn shape(tag: Tag) Shape {
            if (tag.is_binary()) return .{ .lhs = .node, .rhs = .node };
            return switch (tag) {
                .root => .{ .lhs = .list_or_none, .rhs = .unused },
                .@"var", .needs, .wants, .setting, .negate, .not, .form_if => .{
                    .lhs = .node,
                    .rhs = .unused,
                },
                .@"enum", .ask, .join, .refusal, .text_run, .if_group, .variation => .{
                    .lhs = .list,
                    .rhs = .unused,
                },
                .character, .prose, .prompt, .tag, .set, .builtin_call => .{
                    .lhs = .list,
                    .rhs = .unused,
                },
                .enum_item => .{ .lhs = .token_or_none, .rhs = .token_or_none },
                .function => .{ .lhs = .list_or_none, .rhs = .node },
                .function_table => .{ .lhs = .list_or_none, .rhs = .list },
                .table_arm, .branch => .{
                    .lhs = .node_or_none,
                    .rhs = if (tag == .branch) .list else .node,
                },
                .parameter => .{ .lhs = .token_or_none, .rhs = .token_or_none },
                .routine => .{ .lhs = .routine_header, .rhs = .list },
                .area, .cue => .{ .lhs = .list, .rhs = .token_or_none },
                .answer => .{ .lhs = .node_or_none, .rhs = .list },
                .answer_key => .{ .lhs = .node, .rhs = .node_or_none },
                .option => .{ .lhs = .option_header, .rhs = .list },
                .spoken, .call => .{ .lhs = .node, .rhs = .list },
                .effect_set, .effect_add, .effect_subtract => .{ .lhs = .node, .rhs = .node },
                .go => .{ .lhs = .node, .rhs = .list_or_none },
                .path, .item => .{ .lhs = .token, .rhs = .unused },
                .grouped => .{ .lhs = .node, .rhs = .token },
                .form_builtin => .{ .lhs = .list_or_none, .rhs = .unused },
                .broken => .{ .lhs = .list, .rhs = .error_or_none },
                .actor, .prop, .note, .finish, .integer, .float, .string => .{
                    .lhs = .unused,
                    .rhs = .unused,
                },
                else => unreachable,
            };
        }
    };
};

/// What one of a node's two words holds.
pub const Word = enum {
    /// Always `none`.
    unused,
    /// A node, added before the node that holds it.
    node,
    node_or_none,
    token,
    token_or_none,
    /// A list of nodes in `extra_data`.
    list,
    list_or_none,
    /// An `OptionHeader` in `extra_data`; its title list holds the option's first children.
    option_header,
    /// A `RoutineHeader` in `extra_data`; its parameter list holds the routine's first
    /// children.
    routine_header,
    /// An index into the tree's `errors`, or `none`.
    error_or_none,
};

pub const Shape = struct { lhs: Word, rhs: Word };

/// What a node's words must stay below: the node's own index (its children come before it),
/// and the numbers of tokens, `extra_data` words and errors.
pub const Bounds = struct { node: NodeIndex, tokens: u32, extra: u32, errors: u32 };

/// Whether `value` is what `word` says it holds, within `bounds`.
pub fn word_fits(word: Word, value: u32, bounds: Bounds) bool {
    assert(bounds.node < none and bounds.tokens < none);
    if (value == none) {
        return switch (word) {
            .unused, .node_or_none, .token_or_none, .list_or_none, .error_or_none => true,
            .node, .token, .list, .option_header, .routine_header => false,
        };
    }
    return switch (word) {
        .unused => false,
        .node, .node_or_none => value < bounds.node,
        .token, .token_or_none => value < bounds.tokens,
        .list, .list_or_none => value < bounds.extra,
        .option_header => value + OptionHeader.words <= bounds.extra,
        .routine_header => value + RoutineHeader.words <= bounds.extra,
        .error_or_none => value < bounds.errors,
    };
}

comptime {
    for (@typeInfo(Node.Tag).@"enum".field_names) |name| {
        const shape = @field(Node.Tag, name).shape();
        // A header can only be the first word, so a node's children keep the source order.
        if (shape.rhs == .option_header or shape.rhs == .routine_header) {
            @compileError("a header in rhs: " ++ name);
        }
    }
}

// What a tree costs: a node is 13 bytes over its three arrays (tag, main token, data), a
// token 5 (tag, start), an error 12. Each word more in `Node.Data` is 4 bytes more per node,
// and the samples have up to one node per source byte. Change these only on purpose.
comptime {
    assert(@sizeOf(Node.Tag) == 1);
    assert(@sizeOf(Node.Data) == 8);
    assert(@sizeOf(TokenIndex) == 4);
    assert(@sizeOf(tokenizer.Tag) == 1);
    assert(@sizeOf(Error.Tag) == 1);
    assert(@sizeOf(Error) == 12);
}

/// A syntax error: what was wrong and the token where it was found, as Zig's `Ast.Error`.
pub const Error = struct {
    tag: Tag,
    token: TokenIndex,
    /// For a block that no `end` closes (`missing_end_*`, at its opener): the token before
    /// which the block ends, where the parser found it unclosed. Else `none`.
    closer: TokenIndex = none,

    pub const Tag = enum(u8) {
        /// The tokenizer's invalid token stands where the parser needed another token;
        /// `tokenizer.invalid_reason` says why it is invalid.
        invalid_token,
        expected_expression,
        expected_paren_right,
        expected_comma_or_paren_right,
        expected_comma_or_bracket_right,
        /// A built-in in an expression without `( )`.
        expected_arguments,
        /// `a < b < c`: the second comparison operator.
        chained_comparison,
        /// Parentheses, argument lists, sets and prefix operators nested deeper than
        /// `limits.parser_nesting_max`: the token that opens one too many.
        nesting_too_deep,
        /// An inline expression goes on after its expression: `{a b}`.
        expected_brace_right,
        /// A row group's `:`, or a text form's head that goes on after its condition or
        /// arguments: `{@plural(n) + 1: …}`.
        expected_colon,
        /// A text form's head is neither `if` nor a built-in: `{coins: …}`.
        expected_form_head,
        /// A token that starts no declaration at the file's level.
        expected_declaration,
        /// `extern` followed by neither `function` nor `routine`.
        expected_function_or_routine,
        /// A function's header followed by neither `=` nor a table's `if`.
        expected_function_value,
        /// A token that starts no line of an area: a `var`, a cue or `end area`.
        expected_area_line,
        /// A token that starts no line of a character.
        expected_character_line,
        /// A token that starts no line of a function table.
        expected_table_line,
        /// A `var` after an area's or character's first cue.
        misplaced_var,
        /// An `on` line after a character's first cue.
        misplaced_answer,
        /// An `actor` line not right after a character's name line, or a second one.
        misplaced_actor,
        /// An area, character, routine or table function that no `end` closes: its opener.
        missing_end_area,
        missing_end_character,
        missing_end_routine,
        missing_end_function,
        expected_string,
        expected_dot_name,
        expected_parameter_type,
        expected_integer,
        expected_comma,
        /// An `ask` in a routine (§5.8.1).
        ask_in_routine,
        /// `end routine` right after an extern routine's header (§4.5.5).
        empty_routine_body,
        /// A header word (`@wait`) after a routine that isn't extern (§4.5.7).
        header_word_not_extern,
        /// A table that ends without its `else:` arm: the `end`.
        expected_else_arm,
        /// A character without its name line.
        expected_name_line,
        /// An answer's key that is neither a path nor an item.
        expected_answer_key,
        expected_name,
        /// A token that starts nothing where a cue's, option's or ask's next line stands.
        expected_body_line,
        misplaced_needs,
        misplaced_wants,
        /// `else` or `also` that continues no row group or refusal.
        continuation_without_group,
        /// A row after a cue's `with` line, where only options, joins and `end cue` stand.
        row_after_options,
        /// Something other than an option inside an `ask`, or an `ask` with none.
        expected_option,
        join_in_ask,
        /// `end` and a word that closes no open block.
        unmatched_end,
        /// A cue or `ask` that no `end` closes: its opening token.
        missing_end_cue,
        missing_end_ask,
        /// A path at the start of a row followed by none of `= + - ( :`.
        expected_path_row,
        /// A path at the start of a row followed by another word: text without its `|`.
        expected_text_line,
        /// A built-in at the start of a row followed by neither `(` nor `:`.
        expected_builtin_row,
        /// What follows a branch's `:` isn't one text line, tag, effect, use or move.
        expected_branch_row,
        /// `else` in an `if` group followed by neither `if` nor `:`.
        expected_if_or_colon,
        /// A keyword where a spoken line's tone stands: `(bark)`.
        tone_is_keyword,
        /// A spoken line without its PROSE.
        expected_prose,
        expected_equal,
        /// A fourth `also:` row in one branch: the `also` token.
        too_many_also_rows,
        /// A ninth nested `ask`: its token.
        ask_too_deep,
        /// `x - a - b`: the second `+` or `-` of an effect, which takes one term (§5.3.2).
        effect_one_term,
        // A line token's text (line_text.zig's `ErrorKind`): the PROSE, PROMPT or TAG token,
        // whose bytes line_text.scan reads again for the offset.
        line_bad_escape,
        line_unclosed_inline,
        line_too_deep,
        line_glue_not_allowed,
        line_sigil_in_code,
        line_brace_in_code,
        line_stray_close,
        line_empty_inline,
        line_builtin_without_form,
        line_invalid_code,

        /// An error in a line token's text, found by line_text.scan.
        pub fn is_line_text(tag: Tag) bool {
            const first = @backingInt(Tag.line_bad_escape);
            const last = @backingInt(Tag.line_invalid_code);
            return @backingInt(tag) >= first and @backingInt(tag) <= last;
        }

        pub fn from_line_text(kind: line_text.ErrorKind) Tag {
            return switch (kind) {
                .bad_escape => .line_bad_escape,
                .unclosed_inline => .line_unclosed_inline,
                .too_deep => .line_too_deep,
                .glue_not_allowed => .line_glue_not_allowed,
                .sigil_in_code => .line_sigil_in_code,
                .brace_in_code => .line_brace_in_code,
                .stray_close => .line_stray_close,
                .empty_inline => .line_empty_inline,
                .builtin_without_form => .line_builtin_without_form,
                .invalid_code => .line_invalid_code,
            };
        }

        /// The line_text.zig error an `is_line_text` tag stands for.
        pub fn to_line_text(tag: Tag) line_text.ErrorKind {
            assert(tag.is_line_text());
            return switch (tag) {
                .line_bad_escape => .bad_escape,
                .line_unclosed_inline => .unclosed_inline,
                .line_too_deep => .too_deep,
                .line_glue_not_allowed => .glue_not_allowed,
                .line_sigil_in_code => .sigil_in_code,
                .line_brace_in_code => .brace_in_code,
                .line_stray_close => .stray_close,
                .line_empty_inline => .empty_inline,
                .line_builtin_without_form => .builtin_without_form,
                .line_invalid_code => .invalid_code,
                else => unreachable,
            };
        }

        pub fn message(tag: Tag) []const u8 {
            if (tag.is_line_text()) return tag.to_line_text().message();
            return switch (tag) {
                .invalid_token => "this doesn't read as a token",
                .expected_expression => "expected an expression",
                .expected_paren_right => "expected ')'",
                .expected_comma => "expected ','",
                .expected_comma_or_paren_right => "expected ',' or ')'",
                .expected_comma_or_bracket_right => "expected ',' or ']'",
                .expected_arguments => "a built-in in an expression takes '( )', even empty",
                .chained_comparison => "comparisons don't chain: write 'a < b and b < c'",
                .nesting_too_deep => "nested deeper than 32",
                .expected_brace_right => "expected '}' after the expression",
                .expected_colon => "expected ':'",
                .expected_form_head => "a text form starts with 'if' or a built-in",
                .expected_declaration => "expected a declaration: var, enum, function, " ++
                    "routine, area, character, actor or on",
                .expected_function_or_routine => "expected 'function' or 'routine'",
                .expected_function_value => "expected '=' and a value, or a table's 'if'",
                .expected_area_line => "an area holds 'var' lines, then cues, then 'end area'",
                .expected_character_line => "a character holds 'actor', 'var' and 'on' " ++
                    "lines, then cues, then 'end character'",
                .expected_table_line => "a table holds 'if C: value' lines, then " ++
                    "'else: value', then 'end function'",
                .misplaced_var => "'var' lines come before the first cue",
                .misplaced_answer => "'on' lines come before the first cue",
                .misplaced_actor => "the one 'actor' line comes right after the name line",
                .missing_end_area => "no 'end area' closes this area",
                .missing_end_character => "no 'end character' closes this character",
                .missing_end_routine => "no 'end routine' closes this routine",
                .missing_end_function => "no 'end function' closes this function",
                .expected_string => "expected a string",
                .expected_dot_name => "expected a dot name: '.name'",
                .expected_parameter_type => "expected a type: '.Enum', int, float, bool or text",
                .expected_integer => "expected a whole number",
                .ask_in_routine => "a routine holds no 'ask'",
                .empty_routine_body => "an extern routine without rows has no 'end routine'",
                .header_word_not_extern => "a header word stands after an extern routine only",
                .expected_else_arm => "a table ends with its 'else: value' line",
                .expected_name_line => "a character's name line, '| Name', follows its header",
                .expected_answer_key => "an answer's key is a path or an item",
                .expected_name => "expected a name",
                .expected_body_line => "expected a row, an option, a 'with' line or 'end'",
                .misplaced_needs => "'needs' lines come right after the header",
                .misplaced_wants => "'wants' lines come right after an option's title",
                .continuation_without_group => "'else' and 'also' continue a row group",
                .row_after_options => "a cue's rows come before its options and 'with' lines",
                .expected_option => "an 'ask' holds one or more options and nothing else",
                .join_in_ask => "an 'ask' holds no 'with' line",
                .unmatched_end => "this 'end' closes nothing that is open",
                .missing_end_cue => "no 'end cue' closes this cue",
                .missing_end_ask => "no 'end ask' closes this ask",
                .expected_path_row => "after a path, a row takes '=', '+', '-', '( )' or ':'",
                .expected_text_line => "a text line starts with '|', a spoken one with " ++
                    "a name and ':'",
                .expected_builtin_row => "a built-in row takes '( )' (a use) or ':' (a variation)",
                .expected_branch_row => "a branch holds one text line, tag, effect, use or move",
                .expected_if_or_colon => "expected 'if' or ':' after 'else'",
                .tone_is_keyword => "a tone can't be a keyword: write (@\"word\") or another word",
                .expected_prose => "a spoken line takes its '|' text line",
                .expected_equal => "expected '='",
                .too_many_also_rows => "a branch holds at most 3 'also:' rows",
                .ask_too_deep => "asks nest at most 8 deep",
                .effect_one_term => "an effect's '+' or '-' takes one term: write 'x = x - a - b'",
                // The line_text.zig errors returned their messages above.
                else => unreachable,
            };
        }
    };
};

/// An option's header in `extra_data`, at the option node's `lhs`.
pub const OptionHeader = struct {
    /// The option's name token, or `none`.
    name: TokenIndex,
    /// `once` or `again`, or `none`.
    word: TokenIndex,
    /// The list of its title's `prompt` and the `tag` and `note` nodes after it, or `none`
    /// for a fallback.
    title: ExtraIndex,

    pub const words: u32 = 3;
};

/// A routine's header in `extra_data`, at the routine node's `lhs`.
pub const RoutineHeader = struct {
    /// The list of its `parameter` nodes, or `none` without `( )`.
    parameters: ExtraIndex,
    /// An extern routine's `@wait`, or `none`.
    word: TokenIndex,

    pub const words: u32 = 2;
};

pub const Ast = struct {
    source: []const u8,
    token_tags: []const tokenizer.Tag,
    token_starts: []const u32,
    node_tags: []const Node.Tag,
    node_main_tokens: []const TokenIndex,
    node_data: []const Node.Data,
    extra_data: []const u32,
    /// The first `limits.errors_per_file_max`, in the order they were found.
    errors: []const Error,
    /// How many more there are.
    errors_dropped: u32,

    pub fn node(tree: *const Ast, index: NodeIndex) Node {
        assert(index < tree.node_tags.len);
        assert(tree.node_tags.len == tree.node_data.len);
        return .{
            .tag = tree.node_tags[index],
            .main_token = tree.node_main_tokens[index],
            .data = tree.node_data[index],
        };
    }

    /// A token's bytes. Not for an `end_of_file` token, whose bytes are empty or, at the end
    /// of an inline head, belong to the `}` or `:` after it.
    pub fn token_text(tree: *const Ast, token: TokenIndex) []const u8 {
        assert(token < tree.token_tags.len);
        assert(tree.token_tags[token] != .end_of_file);
        const start = tree.token_starts[token];
        return tree.source[start..tokenizer.token_end(tree.source, start, tree.token_tags[token])];
    }

    /// Whether only spaces stand between the token and the start of its line (on line 1, the
    /// end of a byte order mark).
    pub fn starts_line(tree: *const Ast, token: TokenIndex) bool {
        assert(token < tree.token_tags.len);
        var index = tree.token_starts[token];
        const first = tokenizer.byte_order_mark_length(tree.source);
        assert(index >= first);
        while (index > first) : (index -= 1) {
            const byte = tree.source[index - 1];
            if (byte == '\n') return true;
            if (byte != ' ' and byte != '\t') return false;
        }
        return true;
    }

    /// How line_text scans the title at token `prompt`, by its option's keyword: only a `say`
    /// title may end in glue. In `do [NAME] [once | again] ?` or `say …` the keyword stands at
    /// most three tokens before the PROMPT.
    pub fn title_kind(tree: *const Ast, prompt: TokenIndex) line_text.Kind {
        assert(tree.token_tags[prompt] == .prompt);
        var back: u32 = 1;
        while (back <= 3 and back <= prompt) : (back += 1) {
            switch (tree.token_tags[prompt - back]) {
                .keyword_do => return .do_prompt,
                .keyword_say => return .say_prompt,
                else => {},
            }
        }
        // A title the parser read stands after `do` or `say`.
        unreachable;
    }

    pub fn option_header(tree: *const Ast, option: NodeIndex) OptionHeader {
        const found = tree.node(option);
        assert(found.tag == .option);
        const index = found.data.lhs;
        assert(index + OptionHeader.words <= tree.extra_data.len);
        return .{
            .name = tree.extra_data[index],
            .word = tree.extra_data[index + 1],
            .title = tree.extra_data[index + 2],
        };
    }

    pub fn routine_header(tree: *const Ast, routine: NodeIndex) RoutineHeader {
        const found = tree.node(routine);
        assert(found.tag == .routine);
        const index = found.data.lhs;
        assert(index + RoutineHeader.words <= tree.extra_data.len);
        return .{ .parameters = tree.extra_data[index], .word = tree.extra_data[index + 1] };
    }

    /// The node indices of the list at `index` in `extra_data`.
    pub fn list(tree: *const Ast, index: ExtraIndex) []const NodeIndex {
        assert(index < tree.extra_data.len);
        const count = tree.extra_data[index];
        assert(index + 1 + count <= tree.extra_data.len);
        return tree.extra_data[index + 1 ..][0..count];
    }

    /// A node's child nodes in source order, as its tag's shape says: those its `lhs` holds,
    /// then those its `rhs` holds.
    pub fn children(tree: *const Ast, index: NodeIndex) Children {
        const found = tree.node(index);
        const shape = found.tag.shape();
        return .{ .parts = .{
            tree.part_of(index, shape.lhs, found.data.lhs),
            tree.part_of(index, shape.rhs, found.data.rhs),
        } };
    }

    /// The child nodes one word holds.
    fn part_of(tree: *const Ast, index: NodeIndex, word: Word, value: u32) Children.Part {
        assert(index < tree.node_tags.len);
        if (value == none) {
            assert(word == .unused or word == .node_or_none or word == .token_or_none or
                word == .list_or_none or word == .error_or_none);
            return .empty;
        }
        return switch (word) {
            .unused => unreachable,
            .token, .token_or_none, .error_or_none => .empty,
            .node, .node_or_none => .{ .node = value },
            .list, .list_or_none => .{ .list = tree.list(value) },
            .option_header => part_of_list(tree, tree.option_header(index).title),
            .routine_header => part_of_list(tree, tree.routine_header(index).parameters),
        };
    }

    fn part_of_list(tree: *const Ast, list_index: ExtraIndex) Children.Part {
        assert(list_index == none or list_index < tree.extra_data.len);
        return if (list_index == none) .empty else .{ .list = tree.list(list_index) };
    }
};

/// The child nodes of one node, in order (`Ast.children`).
pub const Children = struct {
    parts: [2]Part,
    part: u32 = 0,
    position: u32 = 0,

    pub const Part = union(enum) {
        empty,
        node: NodeIndex,
        list: []const NodeIndex,
    };

    pub fn next(children: *Children) ?NodeIndex {
        assert(children.part <= children.parts.len);
        while (children.part < children.parts.len) {
            const position = children.position;
            switch (children.parts[children.part]) {
                .empty => {},
                .node => |child| if (position == 0) {
                    children.position = 1;
                    return child;
                },
                .list => |items| if (position < items.len) {
                    children.position += 1;
                    return items[position];
                },
            }
            children.part += 1;
            children.position = 0;
        }
        return null;
    }
};
