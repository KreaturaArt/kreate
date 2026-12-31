//! A node's first and last token, and so the bytes it stands on (as Zig's `Ast.firstToken` and
//! `lastToken`): what an editor marks, and how the node under a cursor is found.
//!
//! Both walk down the tree along its left or right edge in a loop. A node's words and its
//! tokens' order say where a closer (`)`, `]`, `end cue`) follows its last child. The nodes of
//! an inline head stand on tokens after the file's, so a line's range holds theirs by its
//! bytes, not by its tokens.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const parser_blocks = @import("parser_blocks.zig");
const token_sets = @import("token_sets.zig");
const parser_module = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");

const Ast = ast.Ast;
const BlockKind = parser_module.BlockKind;
const NodeIndex = ast.NodeIndex;
const TokenIndex = ast.TokenIndex;
const none = ast.none;

/// The bytes `source[start..end]`.
pub const Span = struct { start: u32, end: u32 };

/// The bytes from the node's first token to the end of its last.
pub fn span_of(tree: *const Ast, node: NodeIndex) Span {
    const first = first_token(tree, node);
    const last = last_token(tree, node);
    assert(first <= last);
    const last_start = tree.token_starts[last];
    const span: Span = .{
        .start = tree.token_starts[first],
        .end = tokenizer.token_end(tree.source, last_start, tree.token_tags[last]),
    };
    assert(span.start <= span.end and span.end <= tree.source.len);
    return span;
}

/// The token a node starts at. A branch starts at its `if` or `else`, and an extern function or
/// routine at its `extern`.
pub fn first_token(tree: *const Ast, start: NodeIndex) TokenIndex {
    var index = start;
    // An arm's or a branch's condition was entered, whose `if` stands before it.
    var is_condition = false;
    // A child's index is below its parent's.
    const token = for (0..tree.node_tags.len) |_| {
        const node = tree.node(index);
        switch (node.tag) {
            .effect_set, .effect_add, .effect_subtract, .spoken, .call => index = node.data.lhs,
            .table_arm, .branch => {
                assert(!is_condition);
                if (node.data.lhs == none) break before(tree, node.main_token, .keyword_else);
                is_condition = true;
                index = node.data.lhs;
            },
            .function, .function_table, .routine => {
                break before(tree, node.main_token, .keyword_extern);
            },
            else => {
                if (!node.tag.is_binary()) break node.main_token;
                index = node.data.lhs;
            },
        }
    } else unreachable;
    if (!is_condition) return token;
    assert(token > 0 and tree.token_tags[token - 1] == .keyword_if);
    return before(tree, token - 1, .keyword_else);
}

/// The token before `token` if it is a `tag`, or else `token`.
fn before(tree: *const Ast, token: TokenIndex, tag: tokenizer.Tag) TokenIndex {
    assert(token < tree.token_tags.len);
    const is_there = token > 0 and tree.token_tags[token - 1] == tag;
    return if (is_there) token - 1 else token;
}

/// The token a node ends with. A block that lacks its `end` ends with its last line, and a
/// broken line with the last node that could be read of it.
pub fn last_token(tree: *const Ast, start: NodeIndex) TokenIndex {
    // Every closer is one level of the parser's nesting, but for an answer's key.
    var closers: core.BoundedStack(Closer, parser_module.nesting_max + 1) = .{};
    var index = start;
    // A broken header is a block's last child, and starts at its `extern`, before the block's
    // own first word.
    var main_max: TokenIndex = 0;
    const reached = for (0..tree.node_tags.len) |_| {
        main_max = @max(main_max, tree.node_main_tokens[index]);
        if (closer_of(tree, index)) |closer| closers.push(closer) catch unreachable;
        index = switch (step_of(tree, index)) {
            .child => |child| child,
            .token => |last| break last,
        };
    } else unreachable;
    var token = @max(reached, main_max);
    // Where the parser stopped at a broken line, until a block's `end` was found after it.
    const is_broken = tree.node_tags[index] == .broken;
    var stopped_at: ?TokenIndex = if (is_broken) stop_of(tree, index) else null;
    for (0..closers.count) |_| {
        const kind = switch (closers.pop().?) {
            .token => {
                token += 1;
                continue;
            },
            .end => |kind| kind,
        };
        const word = end_word(tree, token, kind, stopped_at) orelse continue;
        token = word;
        stopped_at = null;
    }
    assert(token < tree.token_tags.len);
    return token;
}

/// What stands after a node's last child: `)` or `]`, or a block's `end` and its word, if it
/// has them.
const Closer = union(enum) { token, end: BlockKind };

fn closer_of(tree: *const Ast, index: NodeIndex) ?Closer {
    const data = tree.node_data[index];
    return switch (tree.node_tags[index]) {
        .set, .call, .builtin_call, .answer_key => .token,
        .form_builtin => if (data.lhs == none) null else .token,
        .go => if (data.rhs == none) null else .token,
        .area => .{ .end = .area },
        .character => .{ .end = .character },
        .routine => .{ .end = .routine },
        .function_table => .{ .end = .function_table },
        .cue => .{ .end = .cue },
        .ask => .{ .end = .ask },
        else => null,
    };
}

/// Where the walk to the last token goes: to the node's last child, or it ends, but for the
/// closers.
const Step = union(enum) { child: NodeIndex, token: TokenIndex };

fn step_of(tree: *const Ast, index: NodeIndex) Step {
    const node = tree.node(index);
    const main = node.main_token;
    const lhs = node.data.lhs;
    switch (node.tag) {
        // The nodes of a line's inline heads stand within its token.
        .prose, .prompt, .tag => return .{ .token = main },
        .path, .item => return .{ .token = lhs },
        .grouped => return .{ .token = node.data.rhs },
        .enum_item => return .{ .token = if (lhs == none) main else lhs },
        .parameter => return .{ .token = parameter_end(node) },
        .actor => return .{ .token = main + 1 },
        .prop => return .{ .token = main + 2 },
        else => {},
    }
    if (last_child(tree, index)) |child| return .{ .child = child };
    return switch (node.tag) {
        .area, .cue, .routine, .function_table, .option => .{ .token = header_end(tree, index) },
        // The `(` of an empty list.
        .builtin_call => .{ .token = main + 1 },
        .form_builtin => .{ .token = if (lhs == none) main else main + 1 },
        else => .{ .token = main },
    };
}

/// The last child after a node's header: none for a block or a list without any.
fn last_child(tree: *const Ast, index: NodeIndex) ?NodeIndex {
    const children = tree.children(index);
    const part = if (children.parts[1] == .empty) children.parts[0] else children.parts[1];
    return switch (part) {
        .empty => null,
        .node => |child| child,
        .list => |list| if (list.len == 0) null else list[list.len - 1],
    };
}

/// The last token of the header of a block, or of an option.
pub fn header_end(tree: *const Ast, index: NodeIndex) TokenIndex {
    const node = tree.node(index);
    const name = node.main_token + 1;
    switch (node.tag) {
        .area => {
            if (node.data.rhs != none) return node.data.rhs;
            return if (tree.token_tags[name + 1] == .keyword_bark) name + 1 else name;
        },
        .cue => {
            const word = node.data.rhs;
            if (word == none) return name;
            // Only `side` may have an `again` after it.
            const is_side = tree.token_tags[word] == .keyword_side;
            return if (is_side and tree.token_tags[word + 1] == .keyword_again) word + 1 else word;
        },
        .routine => {
            const header = tree.routine_header(index);
            if (header.word != none) return header.word;
            return parameters_end(tree, name, header.parameters);
        },
        .function_table => return parameters_end(tree, name, node.data.lhs),
        .option => {
            const header = tree.option_header(index);
            if (header.title != none) {
                const title = tree.list(header.title);
                return tree.node_main_tokens[title[title.len - 1]];
            }
            if (header.word != none) return header.word;
            return if (header.name != none) header.name else node.main_token;
        },
        else => unreachable,
    }
}

/// The `)` of a parameter list, or the callable's name without one.
fn parameters_end(tree: *const Ast, name: TokenIndex, parameters: ast.ExtraIndex) TokenIndex {
    assert(tree.token_tags[name] == .identifier);
    if (parameters == none) return name;
    const list = tree.list(parameters);
    if (list.len == 0) return name + 2;
    const last = tree.node(list[list.len - 1]);
    assert(last.tag == .parameter);
    return 1 + parameter_end(last);
}

/// The last token of a parameter: its range's `)`, its type or its name.
fn parameter_end(node: ast.Node) TokenIndex {
    assert(node.tag == .parameter);
    if (node.data.rhs != none) return node.data.rhs;
    return if (node.data.lhs == none) node.main_token else node.data.lhs;
}

/// The token the parser stopped at when it left the line `broken`, or its first where that
/// isn't known.
fn stop_of(tree: *const Ast, broken: NodeIndex) TokenIndex {
    const node = tree.node(broken);
    assert(node.tag == .broken);
    return if (node.data.rhs == none) node.main_token else tree.errors[node.data.rhs].token;
}

/// The word after the `end` of the block whose last line ends with `token`, or null if the
/// block has none. It follows at once, unless the line is broken: then it is looked for as the
/// parser did, from where it stopped (`parser_blocks.recover`).
fn end_word(
    tree: *const Ast,
    token: TokenIndex,
    kind: BlockKind,
    stopped_at: ?TokenIndex,
) ?TokenIndex {
    const stop = stopped_at orelse {
        // The parser read and dropped a header word that isn't the routine's to have.
        const is_dropped = kind == .routine and tree.token_tags[token + 1] == .builtin;
        const next = if (is_dropped) token + 2 else token + 1;
        return if (parser_blocks.is_end_of(tree, next, kind)) next + 1 else null;
    };
    for (@max(token + 1, stop)..tree.token_tags.len) |position| {
        const next: TokenIndex = @intCast(position);
        const tag = tree.token_tags[next];
        if (tag == .end_of_file) return null;
        if (!token_sets.resume_of(kind).contains(tag) or !tree.starts_line(next)) continue;
        return if (parser_blocks.is_end_of(tree, next, kind)) next + 1 else null;
    }
    unreachable;
}
