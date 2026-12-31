//! A unit's declarations (M2.3): every name the file declares, in the scope it stands in
//! (spec §3.2), found by one walk of the tree on an explicit stack. A `broken` node is
//! skipped with everything in it: its error says what is wrong there.
//!
//! Besides the declarations section the walk fills a map from node to declaration, which the
//! later steps read and the unit doesn't keep.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const parser = @import("parser.zig");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");

const DeclarationIndex = unit_module.DeclarationIndex;
const DeclarationKind = unit_module.DeclarationKind;
const Node = ast.Node;

/// Of a literal that doesn't fit.
pub const whole_number_message = std.fmt.comptimePrint(
    "a whole number is from {d} to {d}",
    .{ std.math.minInt(i32), std.math.maxInt(i32) },
);

/// What the walk reads and writes.
pub const Context = struct {
    tree: *const ast.Ast,
    builder: *unit_module.Builder,
    line_starts: *const core.source_place.LineStarts,
    /// For each node, the declaration it makes, or `none`: as long as the tree's nodes.
    node_declarations: []DeclarationIndex,
    /// Where a quoted name (`@"end"`) is written without its escapes: as long as the source.
    name_buffer: []u8,
    /// For each declaration, the node that makes it: as long as the declarations buffer.
    declaration_nodes: []u32,
};

/// A node whose children the walk visits, with the scope they stand in.
const Frame = struct {
    children: ast.Children,
    scope: DeclarationIndex,
};

/// The root, then at most one frame per open block of the parser.
const frames_max = parser.nesting_max + 1;

/// Records the tree's declarations in source order, each after the one it stands in.
pub fn declare(context: *const Context) unit_module.Error!void {
    const tree = context.tree;
    assert(context.node_declarations.len >= tree.node_tags.len);
    assert(context.name_buffer.len >= tree.source.len);
    @memset(context.node_declarations[0..tree.node_tags.len], .none);
    var stack: core.BoundedStack(Frame, frames_max) = .{};
    stack.push(.{ .children = tree.children(0), .scope = .none }) catch unreachable;
    // Each node is visited once, as its parent's child.
    var visits: u32 = 0;
    while (stack.top()) |frame| {
        const child = frame.children.next() orelse {
            _ = stack.pop();
            continue;
        };
        assert(visits < tree.node_tags.len);
        visits += 1;
        const scope = frame.scope;
        const declared = try declare_node(context, child, scope);
        context.node_declarations[child] = declared;
        if (!declared.is_none()) context.declaration_nodes[declared.to_int()] = child;
        const tag = tree.node_tags[child];
        if (!holds_declarations(tag)) continue;
        // A cue's and an option's own options stand in their area or character.
        const inner = if (opens_scope(tag) and !declared.is_none()) declared else scope;
        // A block nests at most `parser.nesting_max` deep, so its frames fit.
        stack.push(.{ .children = tree.children(child), .scope = inner }) catch unreachable;
    }
    assert(visits < tree.node_tags.len);
}

/// Whether a node's children can declare anything. A `broken` node is skipped.
fn holds_declarations(tag: Node.Tag) bool {
    return switch (tag) {
        .root, .@"enum", .function, .function_table, .routine, .area, .character => true,
        .cue, .option, .ask => true,
        else => false,
    };
}

/// Whether the declaration a node makes is the scope of the declarations in it (spec §3.2).
fn opens_scope(tag: Node.Tag) bool {
    return switch (tag) {
        .@"enum", .function, .function_table, .routine, .area, .character => true,
        else => false,
    };
}

/// What a node declares, its name at the token `Node.Tag`'s comment names.
fn declare_node(
    context: *const Context,
    index: ast.NodeIndex,
    scope: DeclarationIndex,
) unit_module.Error!DeclarationIndex {
    const tree = context.tree;
    const node = tree.node(index);
    const main = node.main_token;
    return switch (node.tag) {
        .@"var" => add(context, .variable, main + 1, .identifier, scope),
        .@"enum" => add(context, .@"enum", main + 1, .identifier, scope),
        .enum_item => add(context, .item, main, .dot_name, scope),
        .function, .function_table => add(context, .function, main + 1, .identifier, scope),
        .parameter => declare_parameter(context, node, scope),
        .routine => add(context, .routine, main + 1, .identifier, scope),
        .area => add(context, .area, main + 1, .identifier, scope),
        .character => add(context, .character, main + 1, .identifier, scope),
        .prop => add(context, .prop, main + 1, .identifier, scope),
        .actor => add(context, .actor, main + 1, .string, scope),
        .answer => add(context, .answer, main + 1, .identifier, scope),
        .cue => add(context, .cue, main + 1, .identifier, scope),
        .option => option: {
            const name = tree.option_header(index).name;
            if (name == ast.none) break :option .none;
            break :option add(context, .option, name, .identifier, scope);
        },
        else => .none,
    };
}

/// A parameter, with the type its word names, if one does, and its range (spec §4.5.8).
fn declare_parameter(
    context: *const Context,
    node: Node,
    scope: DeclarationIndex,
) unit_module.Error!DeclarationIndex {
    assert(node.tag == .parameter);
    const tree = context.tree;
    const declared = try add(context, .parameter, node.main_token, .identifier, scope);
    const type_token = node.data.lhs;
    if (declared.is_none() or type_token == ast.none) return declared;
    if (tree.token_tags[type_token] != .identifier) return declared;
    // The parser took no other word as a type.
    const word = unit_module.ParameterWord.of(tree.token_text(type_token)).?;
    const range = if (node.data.rhs == ast.none)
        core.WholeRange.any
    else
        try range_of(context, node);
    context.builder.set_parameter_word(declared, word, range);
    return declared;
}

/// The range of the parameter `node`, `int(1, 999)`. One that can't be is reported, and is any.
fn range_of(context: *const Context, node: Node) unit_module.Error!core.WholeRange {
    const tree = context.tree;
    assert(node.tag == .parameter and node.data.rhs != ast.none);
    // `int ( [-] INT , [-] INT )`: the last number stands before the `)`, the first one before
    // the comma, which is one token before it or two.
    const last = node.data.rhs - 1;
    const comma = if (tree.token_tags[last - 1] == .minus) last - 2 else last - 1;
    assert(tree.token_tags[comma] == .comma);
    const first = comma - 1;
    var ends: [2]i32 = undefined;
    for ([_]ast.TokenIndex{ first, last }, &ends) |token, *end| {
        assert(tree.token_tags[token] == .integer);
        const magnitude = std.fmt.parseInt(i64, tree.token_text(token), 10) catch
            std.math.maxInt(i64);
        const negated = tree.token_tags[token - 1] == .minus;
        end.* = std.math.cast(i32, if (negated) -magnitude else magnitude) orelse {
            try report(context, token, .limit, whole_number_message);
            return .any;
        };
    }
    const range: core.WholeRange = .{ .first = ends[0], .last = ends[1] };
    if (range.is_valid()) return range;
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    const message = std.fmt.bufPrint(
        &buffer,
        "a range has its lower number first: none is from {d} to {d}",
        .{ range.first, range.last },
    ) catch unreachable;
    try report(context, first, .range, message);
    return .any;
}

fn report(
    context: *const Context,
    token: ast.TokenIndex,
    code: unit_module.DiagnosticCode,
    message: []const u8,
) unit_module.Error!void {
    const position = try add_position(context, token);
    try context.builder.add_diagnostic(code, position, message);
}

/// Adds a declaration named by `token`, unless the parser recorded an error that leaves it
/// unnamed or out of place, such as an option of an `ask` in a routine.
fn add(
    context: *const Context,
    kind: DeclarationKind,
    token: ast.TokenIndex,
    token_tag: @import("tokenizer.zig").Tag,
    scope: DeclarationIndex,
) unit_module.Error!DeclarationIndex {
    const tree = context.tree;
    const builder = context.builder;
    const scope_kind: ?DeclarationKind = if (scope.is_none())
        null
    else
        builder.buffers.declarations[scope.to_int()].kind_of();
    if (token >= tree.token_tags.len or tree.token_tags[token] != token_tag or
        !kind.may_stand_in(scope_kind))
    {
        assert(tree.errors.len > 0);
        return .none;
    }
    const position = try add_position(context, token);
    const text = tree.token_text(token);
    // An item's dot name, an actor's handle and an answer's event name no value.
    if (kind != .item and kind != .actor and kind != .answer) {
        try unit_names.check_reserved(builder, text, position);
    }
    return builder.add_declaration(kind, name_of(text, context.name_buffer), scope, position);
}

fn add_position(
    context: *const Context,
    token: ast.TokenIndex,
) unit_module.Error!unit_module.PositionIndex {
    const offset = context.tree.token_starts[token];
    const place = context.line_starts.place(offset);
    return context.builder.add_position(.{
        .offset = offset,
        .line = place.line,
        .column = place.column,
    });
}

/// A name token's name: an identifier as written, a dot name after its dot, and a quoted
/// name (`@"end"`, `.@"end"`) or a string between its quotes, its escapes undone.
pub fn name_of(text: []const u8, buffer: []u8) []const u8 {
    assert(text.len > 0);
    const bare = if (text[0] == '.') text[1..] else text;
    const quoted: []const u8 = if (std.mem.startsWith(u8, bare, "@\""))
        bare[2 .. bare.len - 1]
    else if (bare.len > 0 and bare[0] == '"')
        bare[1 .. bare.len - 1]
    else
        return bare;
    if (std.mem.indexOfScalar(u8, quoted, '\\') == null) return quoted;
    // The tokenizer took only `\"` and `\\` here.
    assert(buffer.len >= quoted.len);
    var length: u32 = 0;
    var escaped = false;
    for (quoted) |byte| {
        if (!escaped and byte == '\\') {
            escaped = true;
            continue;
        }
        escaped = false;
        buffer[length] = byte;
        length += 1;
    }
    assert(!escaped);
    return buffer[0..length];
}

test "a name token's name" {
    const testing = std.testing;
    var buffer: [16]u8 = undefined;
    try testing.expectEqualStrings("coins", name_of("coins", &buffer));
    try testing.expectEqualStrings("kitchen", name_of(".kitchen", &buffer));
    try testing.expectEqualStrings("end", name_of("@\"end\"", &buffer));
    try testing.expectEqualStrings("a b", name_of(".@\"a b\"", &buffer));
    try testing.expectEqualStrings("Wren", name_of("\"Wren\"", &buffer));
    try testing.expectEqualStrings("say \"hi\"\\", name_of("\"say \\\"hi\\\"\\\\\"", &buffer));
    try testing.expectEqualStrings("", name_of("@\"\"", &buffer));
}
