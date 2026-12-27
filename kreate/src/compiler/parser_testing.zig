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

/// A node's child nodes, in order (`ast.Ast.children`), in a buffer the next call reuses.
pub fn children_of(tree: *const ast.Ast, index: ast.NodeIndex) []const u32 {
    var children = tree.children(index);
    var count: u32 = 0;
    while (children.next()) |child| {
        assert(count < children_buffer.len);
        children_buffer[count] = child;
        count += 1;
    }
    assert(count <= tree.node_tags.len);
    return children_buffer[0..count];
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
        // A parameter outside its callable's label: in a `broken` node.
        .parameter => try writer.writeAll(tree.token_text(node.main_token)),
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
        .broken => try writer.writeAll("broken"),
        .text_run => try writer.writeAll("text"),
        .branch => try writer.writeAll("branch"),
        .effect_set => try writer.writeAll("="),
        .effect_add => try writer.writeAll("+="),
        .effect_subtract => try writer.writeAll("-="),
        .prose, .prompt, .tag => try writer.writeAll(tree.token_text(main)[0..1]),
        .cue => {
            try writer.print("cue {s}", .{name_text(tree, main + 1)});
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
            try writer.print("{s} {s}", .{ tree.token_text(main), name_text(tree, main + 1) });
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

/// A block's name, the token after its keyword, or `?` when the name is missing (a header
/// that a syntax error stopped).
fn name_text(tree: *const ast.Ast, token: ast.TokenIndex) []const u8 {
    assert(token < tree.token_tags.len);
    return if (tree.token_tags[token] == .identifier) tree.token_text(token) else "?";
}

/// `[extern] function NAME(params)` or `[extern] routine NAME(params) [@wait]`.
fn write_callable(writer: *std.Io.Writer, tree: *const ast.Ast, index: ast.NodeIndex) !void {
    const node = tree.node(index);
    const main = node.main_token;
    if (main > 0 and tree.token_tags[main - 1] == .keyword_extern) try writer.writeAll("extern ");
    try writer.print("{s} {s}", .{ tree.token_text(main), name_text(tree, main + 1) });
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
/// their tokens; line tokens are their sigil, with their inline heads as children. A
/// function's or routine's parameters are written in its label (`write_callable`), which also
/// tells an empty `()` from none, so they aren't written again as its children. A block
/// whose name is missing is labelled `?`.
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
            const callable = tree.node_tags[index] == .function or
                tree.node_tags[index] == .function_table or tree.node_tags[index] == .routine;
            if (callable and tree.node_tags[items[position]] == .parameter) continue;
            try stack.push(.{ .node = items[position] });
        }
    }
    return writer.buffered();
}

/// Each node's words hold what its tag's shape says, its children come before it (but the
/// root's, which is added first), each child has one parent, and each error is at a token.
pub fn check_tree(tree: *const ast.Ast) void {
    assert(tree.node_tags.len >= 1 and tree.node_tags[0] == .root);
    assert(tree.node_tags.len <= parents_buffer.len);
    const parents = parents_buffer[0..tree.node_tags.len];
    @memset(parents, none);
    for (0..tree.node_tags.len) |position| {
        const index: ast.NodeIndex = @intCast(position);
        const node = tree.node(index);
        assert(node.main_token < tree.token_tags.len);
        const bounds: ast.Bounds = .{
            .node = if (index == 0) @intCast(tree.node_tags.len) else index,
            .tokens = @intCast(tree.token_tags.len),
            .extra = @intCast(tree.extra_data.len),
            .errors = @intCast(tree.errors.len),
        };
        const shape = node.tag.shape();
        assert(ast.word_fits(shape.lhs, node.data.lhs, bounds));
        assert(ast.word_fits(shape.rhs, node.data.rhs, bounds));
        if (node.tag == .path or node.tag == .item) assert(node.data.lhs >= node.main_token);
        var children = tree.children(index);
        while (children.next()) |child| {
            assert(child < bounds.node and child != 0);
            assert(parents[child] == none);
            parents[child] = index;
        }
    }
    for (tree.errors) |failure| assert(failure.token < tree.token_tags.len);
}

var parents_buffer: [tokens_max]ast.NodeIndex = undefined;
