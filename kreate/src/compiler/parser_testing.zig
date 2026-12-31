//! What the parser's tests share: static buffers, a node's children, and the s-expression a
//! subtree renders as, `(+ a (* b c))`.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const Parser = parser_module.Parser;
const node_tokens = @import("node_tokens.zig");
const line_text = @import("line_text.zig");
const tokenizer = @import("tokenizer.zig");
const limits = core.limits;
const none = ast.none;

/// The longest source the tests parse: the samples, the resilience corpus, the fuzz inputs.
pub const source_bytes_max = 32 * 1024;
const lengths_max = parser_module.BufferLengths.of(source_bytes_max);

pub const Storage = struct {
    token_tags: [lengths_max.tokens]tokenizer.Tag = undefined,
    token_starts: [lengths_max.tokens]u32 = undefined,
    node_tags: [lengths_max.nodes]ast.Node.Tag = undefined,
    node_main_tokens: [lengths_max.nodes]u32 = undefined,
    node_data: [lengths_max.nodes]ast.Node.Data = undefined,
    extra_data: [lengths_max.extra]u32 = undefined,
    errors: [lengths_max.errors]ast.Error = undefined,
    scratch: [lengths_max.tokens]u32 = undefined,
    pieces: [limits.line_token_bytes_max]line_text.Piece = undefined,

    /// Buffers of exactly the lengths a source of `source_bytes` bytes gets
    /// (`BufferLengths.of`), so a test fails when an input needs more.
    pub fn buffers(storage: *Storage, source_bytes: usize) parser_module.Buffers {
        assert(source_bytes <= source_bytes_max);
        const lengths = parser_module.BufferLengths.of(@intCast(source_bytes));
        assert(lengths.tokens <= lengths_max.tokens and lengths.extra <= lengths_max.extra);
        return .{
            .token_tags = storage.token_tags[0..lengths.tokens],
            .token_starts = storage.token_starts[0..lengths.tokens],
            .node_tags = storage.node_tags[0..lengths.nodes],
            .node_main_tokens = storage.node_main_tokens[0..lengths.nodes],
            .node_data = storage.node_data[0..lengths.nodes],
            .extra_data = storage.extra_data[0..lengths.extra],
            .errors = storage.errors[0..lengths.errors],
            .scratch = storage.scratch[0..lengths.tokens],
            .pieces = &storage.pieces,
        };
    }
};

pub var static_storage: Storage = .{};

/// A parser of `source` with the static storage's buffers, at exactly its lengths.
pub fn parser_for(source: []const u8) parser_module.ParseError!Parser {
    assert(source.len <= source_bytes_max);
    return Parser.init(source, static_storage.buffers(source.len));
}
var children_buffer: [lengths_max.nodes]u32 = undefined;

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
            if (found.data.rhs == none) continue;
            for (enum_type + 1..found.data.rhs + 1) |token| {
                try writer.writeAll(tree.token_text(@intCast(token)));
            }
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
    check_spans(tree);
}

/// Checks that every node's bytes hold its main token and its children's bytes, in their order
/// and apart from each other.
fn check_spans(tree: *const ast.Ast) void {
    for (0..tree.node_tags.len) |position| {
        const index: ast.NodeIndex = @intCast(position);
        // The root's first token is the file's, before its first child.
        const span = node_tokens.span_of(tree, index);
        const main_start = tree.token_starts[tree.node_main_tokens[index]];
        assert(span.start <= main_start and main_start <= span.end);
        var end = span.start;
        var children = tree.children(index);
        while (children.next()) |child| {
            const inner = node_tokens.span_of(tree, child);
            assert(inner.start >= end);
            assert(inner.end <= span.end);
            end = inner.end;
        }
    }
}

var parents_buffer: [lengths_max.nodes]ast.NodeIndex = undefined;
