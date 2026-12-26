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
    /// `none`. Later steps add the tags of declarations, cues, options, `ask` and rows.
    pub const Tag = enum(u8) {
        /// Node 0, the file. `lhs` is the list of its declarations, `none` until the
        /// declaration parser (M1.4.3) fills it.
        root,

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

        // Inline text-form heads (spec §6.2): the code up to the form's `:`. The choices after
        // it are added with the rows (M1.4.2).
        /// `if c`: main token `if`, `lhs` the condition.
        form_if,
        /// `@em` or `@plural(n)`: main token the BUILTIN, `lhs` the list of arguments, or
        /// `none` without `( )`.
        form_builtin,

        pub fn is_binary(tag: Tag) bool {
            const first = @backingInt(Tag.multiply);
            const last = @backingInt(Tag.@"or");
            return @backingInt(tag) >= first and @backingInt(tag) <= last;
        }

        pub fn is_prefix(tag: Tag) bool {
            return tag == .negate or tag == .not;
        }
    };
};

/// A syntax error: what was wrong and the token where it was found, as Zig's `Ast.Error`.
pub const Error = struct {
    tag: Tag,
    token: TokenIndex,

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
        /// A text form's head goes on after its condition or arguments: `{@plural(n) + 1: …}`.
        expected_colon,
        /// A text form's head is neither `if` nor a built-in: `{coins: …}`.
        expected_form_head,

        pub fn message(tag: Tag) []const u8 {
            return switch (tag) {
                .invalid_token => "this doesn't read as a token",
                .expected_expression => "expected an expression",
                .expected_paren_right => "expected ')'",
                .expected_comma_or_paren_right => "expected ',' or ')'",
                .expected_comma_or_bracket_right => "expected ',' or ']'",
                .expected_arguments => "a built-in in an expression takes '( )', even empty",
                .chained_comparison => "comparisons don't chain: write 'a < b and b < c'",
                .nesting_too_deep => "nested deeper than 32",
                .expected_brace_right => "expected '}' after the expression",
                .expected_colon => "expected ':' after the text form's head",
                .expected_form_head => "a text form starts with 'if' or a built-in",
            };
        }
    };
};

pub const Ast = struct {
    source: []const u8,
    token_tags: []const tokenizer.Tag,
    token_starts: []const u32,
    node_tags: []const Node.Tag,
    node_main_tokens: []const TokenIndex,
    node_data: []const Node.Data,
    extra_data: []const u32,
    errors: []const Error,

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
        return tree.source[start..tokenizer.token_end(tree.source, start)];
    }

    /// The node indices of the list at `index` in `extra_data`.
    pub fn list(tree: *const Ast, index: ExtraIndex) []const NodeIndex {
        assert(index < tree.extra_data.len);
        const count = tree.extra_data[index];
        assert(index + 1 + count <= tree.extra_data.len);
        return tree.extra_data[index + 1 ..][0..count];
    }
};
