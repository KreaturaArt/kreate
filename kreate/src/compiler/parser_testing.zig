//! What the parser's tests share: static buffers, a node's children, and the s-expression a
//! subtree renders as, `(+ a (* b c))`.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const Parser = parser_module.Parser;
const line_text = @import("line_text.zig");
const tokenizer = @import("tokenizer.zig");
const limits = core.limits;
const none = ast.none;

pub const tokens_max = 8192;

pub const Storage = struct {
    token_tags: [tokens_max]tokenizer.Tag = undefined,
    token_starts: [tokens_max]u32 = undefined,
    node_tags: [tokens_max]ast.Node.Tag = undefined,
    node_main_tokens: [tokens_max]u32 = undefined,
    node_data: [tokens_max]ast.Node.Data = undefined,
    extra_data: [4 * tokens_max]u32 = undefined,
    errors: [tokens_max]ast.Error = undefined,
    scratch: [tokens_max]u32 = undefined,
    pieces: [limits.line_token_bytes_max]line_text.Piece = undefined,

    pub fn buffers(storage: *Storage) parser_module.Buffers {
        return .{
            .token_tags = &storage.token_tags,
            .token_starts = &storage.token_starts,
            .node_tags = &storage.node_tags,
            .node_main_tokens = &storage.node_main_tokens,
            .node_data = &storage.node_data,
            .extra_data = &storage.extra_data,
            .errors = &storage.errors,
            .scratch = &storage.scratch,
            .pieces = &storage.pieces,
        };
    }
};

pub var static_storage: Storage = .{};
var children_buffer: [tokens_max]u32 = undefined;

/// The tag of the token the parser stands at.
pub fn next_tag(parser: *const Parser) tokenizer.Tag {
    return parser.buffers.token_tags[parser.token_index];
}

pub fn print_errors(tree: *const ast.Ast) void {
    for (tree.errors) |failure| {
        const start = tree.token_starts[failure.token];
        std.debug.print("{s}\n  {t} at {d}\n", .{ tree.source, failure.tag, start });
    }
}

const Children = struct {
    count: u32 = 0,

    fn add(children: *Children, node: u32) void {
        if (node == none) return;
        children_buffer[children.count] = node;
        children.count += 1;
    }

    fn add_list(children: *Children, tree: *const ast.Ast, list: u32) void {
        if (list == none) return;
        for (tree.list(list)) |item| children.add(item);
    }
};

/// A node's child nodes, in order.
pub fn children_of(tree: *const ast.Ast, index: ast.NodeIndex) []const u32 {
    const node = tree.node(index);
    const data = node.data;
    var children: Children = .{};
    if (node.tag.is_binary()) {
        children.add(data.lhs);
        children.add(data.rhs);
    }
    switch (node.tag) {
        .negate, .not, .grouped, .form_if, .needs, .wants, .setting => children.add(data.lhs),
        .@"var" => children.add(data.lhs),
        .function => children.add(data.rhs),
        .function_table, .routine => children.add_list(tree, data.rhs),
        .@"enum", .area, .character => children.add_list(tree, data.lhs),
        .answer => {
            children.add(data.lhs);
            children.add_list(tree, data.rhs);
        },
        .effect_set, .effect_add, .effect_subtract, .table_arm, .answer_key => {
            children.add(data.lhs);
            children.add(data.rhs);
        },
        .call, .spoken, .go, .branch => {
            children.add(data.lhs);
            children.add_list(tree, data.rhs);
        },
        .builtin_call, .set, .form_builtin, .prose, .prompt, .tag => {
            children.add_list(tree, data.lhs);
        },
        .cue, .ask, .join, .refusal, .text_run, .if_group, .variation, .root => {
            children.add_list(tree, data.lhs);
        },
        .option => {
            children.add_list(tree, tree.option_header(index).title);
            children.add_list(tree, data.rhs);
        },
        else => {},
    }
    return children_buffer[0..children.count];
}

const Entry = union(enum) { node: ast.NodeIndex, close };

/// A node written without parentheses: a leaf, or a line token without inline heads.
fn write_leaf(writer: *std.Io.Writer, tree: *const ast.Ast, node: ast.Node) !bool {
    switch (node.tag) {
        .path, .item => {
            for (node.main_token..node.data.lhs + 1) |token| {
                try writer.writeAll(tree.token_text(@intCast(token)));
            }
        },
        .integer, .float, .string, .finish => try writer.writeAll(tree.token_text(node.main_token)),
        .note => try writer.writeAll("///"),
        .enum_item => {
            try writer.writeAll(tree.token_text(node.main_token));
            if (node.data.lhs == none) return true;
            try writer.writeByte('=');
            if (node.data.rhs != none) try writer.writeByte('-');
            try writer.writeAll(tree.token_text(node.data.lhs));
        },
        .form_builtin => {
            if (node.data.lhs != none) return false;
            try writer.writeAll(tree.token_text(node.main_token));
        },
        .prose, .prompt, .tag => {
            if (tree.list(node.data.lhs).len > 0) return false;
            try writer.writeAll(tree.token_text(node.main_token)[0..1]);
        },
        else => return false,
    }
    return true;
}

/// The words after `(`: an operator, a keyword, or a block's header.
fn write_label(writer: *std.Io.Writer, tree: *const ast.Ast, index: ast.NodeIndex) !void {
    const node = tree.node(index);
    const main = node.main_token;
    switch (node.tag) {
        .grouped => try writer.writeAll("paren"),
        .call => try writer.writeAll("call"),
        .set => try writer.writeAll("set"),
        .form_if, .if_group => try writer.writeAll("if"),
        .root => try writer.writeAll("root"),
        .text_run => try writer.writeAll("text"),
        .branch => try writer.writeAll("branch"),
        .effect_set => try writer.writeAll("="),
        .effect_add => try writer.writeAll("+="),
        .effect_subtract => try writer.writeAll("-="),
        .prose, .prompt, .tag => try writer.writeAll(tree.token_text(main)[0..1]),
        .cue => {
            try writer.print("cue {s}", .{tree.token_text(main + 1)});
            if (node.data.rhs != none) try writer.print(" {s}", .{tree.token_text(node.data.rhs)});
            const side_again = node.data.rhs != none and
                tree.token_tags[node.data.rhs] == .keyword_side and
                tree.token_tags[node.data.rhs + 1] == .keyword_again;
            if (side_again) try writer.writeAll(" again");
        },
        .option => {
            const header = tree.option_header(index);
            try writer.writeAll(tree.token_text(main));
            if (header.name != none) try writer.print(" {s}", .{tree.token_text(header.name)});
            if (header.word != none) try writer.print(" {s}", .{tree.token_text(header.word)});
        },
        .@"var", .@"enum", .area, .character => {
            try writer.print("{s} {s}", .{ tree.token_text(main), tree.token_text(main + 1) });
            const bark = node.tag == .area and tree.token_tags[main + 2] == .keyword_bark;
            if (bark) try writer.writeAll(" bark");
            if (node.tag == .area and node.data.rhs != none) {
                try writer.print(" {s}", .{tree.token_text(node.data.rhs)});
            }
        },
        .function, .function_table, .routine => try write_callable(writer, tree, index),
        .table_arm => try writer.writeAll("arm"),
        .actor => try writer.print("actor {s}", .{tree.token_text(main + 1)}),
        .prop => try writer.print(
            "prop {s} {s}",
            .{ tree.token_text(main + 1), tree.token_text(main + 2) },
        ),
        .answer => try writer.print("on {s}", .{tree.token_text(main + 1)}),
        .answer_key => try writer.writeAll("key"),
        .spoken => {
            try writer.writeAll("spoken");
            if (tree.token_tags[main + 1] == .paren_left) {
                try writer.print("({s})", .{tree.token_text(main + 2)});
            }
        },
        else => try writer.writeAll(tree.token_text(main)),
    }
}

/// `[extern] function NAME(params)` or `[extern] routine NAME(params) [@wait]`.
fn write_callable(writer: *std.Io.Writer, tree: *const ast.Ast, index: ast.NodeIndex) !void {
    const node = tree.node(index);
    const main = node.main_token;
    if (main > 0 and tree.token_tags[main - 1] == .keyword_extern) try writer.writeAll("extern ");
    try writer.print("{s} {s}", .{ tree.token_text(main), tree.token_text(main + 1) });
    const routine = node.tag == .routine;
    const parameters = if (routine) tree.routine_header(index).parameters else node.data.lhs;
    if (parameters != none) {
        try writer.writeByte('(');
        for (tree.list(parameters), 0..) |parameter, position| {
            if (position > 0) try writer.writeAll(", ");
            const found = tree.node(parameter);
            try writer.writeAll(tree.token_text(found.main_token));
            const enum_type = found.data.lhs;
            if (enum_type != none) try writer.print(": {s}", .{tree.token_text(enum_type)});
        }
        try writer.writeByte(')');
    }
    if (routine and tree.routine_header(index).word != none) {
        try writer.print(" {s}", .{tree.token_text(tree.routine_header(index).word)});
    }
}

/// The subtree at `root` as an s-expression. Leaves are their text; paths and items join
/// their tokens; line tokens are their sigil, with their inline heads as children.
pub fn render(tree: *const ast.Ast, root: ast.NodeIndex, buffer: []u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    var stack: core.BoundedStack(Entry, 4096) = .{};
    try stack.push(.{ .node = root });
    var first = true;
    while (stack.pop()) |entry| {
        const index = switch (entry) {
            .close => {
                try writer.writeByte(')');
                continue;
            },
            .node => |index| index,
        };
        if (!first) try writer.writeByte(' ');
        first = false;
        if (try write_leaf(&writer, tree, tree.node(index))) continue;
        try writer.writeByte('(');
        try write_label(&writer, tree, index);
        try stack.push(.close);
        const items = children_of(tree, index);
        var position = items.len;
        while (position > 0) {
            position -= 1;
            try stack.push(.{ .node = items[position] });
        }
    }
    return writer.buffered();
}

/// Each node's children come before it, each token index is in range, and each error is at
/// a token.
pub fn check_tree(tree: *const ast.Ast) void {
    assert(tree.node_tags.len >= 1 and tree.node_tags[0] == .root);
    for (1..tree.node_tags.len) |index| {
        const node = tree.node(@intCast(index));
        assert(node.main_token < tree.token_tags.len);
        if (node.tag == .path or node.tag == .item) {
            assert(node.data.lhs >= node.main_token and node.data.lhs < tree.token_tags.len);
        }
        for (children_of(tree, @intCast(index))) |child| assert(child < index);
    }
    for (tree.errors) |failure| assert(failure.token < tree.token_tags.len);
}
