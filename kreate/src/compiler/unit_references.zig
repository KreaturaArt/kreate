//! A unit's references (M2.4): every name the file uses, unresolved, with the form it is
//! used in and the scope its lookup starts from (spec §3.3, §3.4).
//!
//! An expression nests as deep as it is long (`a + a + … + a`), so no walk keeps a frame per
//! node. Instead each node learns its parent in one pass, and its innermost enclosing block
//! (an area, character, function, routine, cue or option) and the part of that block it
//! stands in, in a second pass from the last node down: a parent always comes after its
//! children, but the root, which comes first. A third pass in node order records the
//! references, and a call's item arguments right after it. Whatever stands in a `broken`
//! node, or in no node at all, is skipped.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const line_text = @import("line_text.zig");
const parser = @import("parser.zig");
const unit_module = @import("unit.zig");
const unit_declare = @import("unit_declare.zig");

const DeclarationIndex = unit_module.DeclarationIndex;
const ReferenceForm = unit_module.ReferenceForm;
const PositionIndex = unit_module.PositionIndex;
const Node = ast.Node;
const none = ast.none;

/// Where in its block a node stands, for the rules that depend on it (spec §6.5.5).
pub const Part = enum(u8) {
    /// In an area, character, function or routine.
    body,
    /// In an option's title.
    title,
    /// In a cue's or option's `needs` line.
    needs,
    /// In an option's `wants` line.
    wants,
    /// In an option's refusal.
    refusal,
    /// In a cue's or option's rows, options and joins.
    row,
};

/// The block word of a node in nothing the walk reads: an orphan, or inside `broken`.
pub const skipped: u32 = none - 1;

/// What the passes read and write; each per-node buffer is as long as the tree's nodes.
pub const Context = struct {
    tree: *const ast.Ast,
    builder: *unit_module.Builder,
    line_starts: *const core.source_place.LineStarts,
    /// From unit_declare.zig: each node's declaration, or `none`.
    node_declarations: []const DeclarationIndex,
    node_parents: []u32,
    /// Each node's innermost enclosing block, `none` at the file's level, or `skipped`.
    node_blocks: []u32,
    node_parts: []Part,
    /// Each path's, item's, setting's, answer's and typed parameter's reference, from
    /// `record`; `none` for any other node.
    node_references: []unit_module.ReferenceIndex,
    /// Each node's record in its structure table (unit_structure.zig).
    node_records: []u32,
    /// From unit_declare.zig: each declaration's node.
    declaration_nodes: []const u32,
    name_buffer: []u8,
    /// The parse's buffer of line_text pieces, free once the tree is built: a pass that
    /// reads a line token's text scans it again into this.
    line_pieces: []line_text.Piece,
};

/// Fills each node's parent, block and part (the first two passes).
pub fn place_nodes(context: *const Context) void {
    const tree = context.tree;
    const count: u32 = @intCast(tree.node_tags.len);
    assert(context.node_parents.len >= count and context.node_blocks.len >= count);
    assert(context.node_parts.len >= count);
    const parents = context.node_parents[0..count];
    const blocks = context.node_blocks[0..count];
    const parts = context.node_parts[0..count];
    @memset(parents, none);
    for (0..count) |position| {
        const index: u32 = @intCast(position);
        var children = tree.children(index);
        while (children.next()) |child| {
            assert(child != 0 and (index == 0 or child < index));
            parents[child] = index;
        }
    }
    blocks[0] = none;
    parts[0] = .body;
    var index = count;
    while (index > 1) {
        index -= 1;
        const parent = parents[index];
        if (parent == none or blocks[parent] == skipped or tree.node_tags[parent] == .broken) {
            blocks[index] = skipped;
            parts[index] = .body;
        } else if (is_block(tree.node_tags[parent])) {
            blocks[index] = parent;
            parts[index] = part_in(tree, parent, index);
        } else {
            blocks[index] = blocks[parent];
            parts[index] = parts[parent];
        }
    }
    assert(blocks[0] == none);
}

pub fn is_block(tag: Node.Tag) bool {
    return switch (tag) {
        .area, .character, .function, .function_table, .routine, .cue, .option => true,
        else => false,
    };
}

/// The part of `block` its child `child` stands in.
fn part_in(tree: *const ast.Ast, block: ast.NodeIndex, child: ast.NodeIndex) Part {
    const tag = tree.node_tags[block];
    assert(is_block(tag));
    const child_tag = tree.node_tags[child];
    return switch (tag) {
        .cue => if (child_tag == .needs) .needs else .row,
        .option => switch (child_tag) {
            .needs => .needs,
            .wants => .wants,
            .refusal => .refusal,
            else => part: {
                const title = tree.option_header(block).title;
                if (title == none) break :part .row;
                const items = tree.list(title);
                break :part if (std.mem.indexOfScalar(u32, items, child) == null) .row else .title;
            },
        },
        else => .body,
    };
}

/// Where a reference in `block` is looked up from: the innermost enclosing function,
/// routine, area or character that declared its name, or the folder.
pub fn lookup_scope(context: *const Context, block_start: u32) DeclarationIndex {
    var block = block_start;
    // Blocks nest at most `parser.nesting_max` deep.
    var steps: u32 = 0;
    while (block != none) : (block = context.node_blocks[block]) {
        assert(block != skipped);
        assert(steps <= parser.nesting_max);
        steps += 1;
        const declared = context.node_declarations[block];
        if (declared.is_none()) continue;
        const kind = context.builder.buffers.declarations[declared.to_int()].kind_of();
        if (unit_module.is_lookup_scope(kind)) return declared;
    }
    return .none;
}

/// Whether a block of `tag` encloses `index`.
pub fn in_block(context: *const Context, index: ast.NodeIndex, tag: Node.Tag) bool {
    assert(is_block(tag));
    var block = context.node_blocks[index];
    var steps: u32 = 0;
    while (block != none) : (block = context.node_blocks[block]) {
        assert(block != skipped and steps <= parser.nesting_max);
        steps += 1;
        if (context.tree.node_tags[block] == tag) return true;
    }
    return false;
}

/// A diagnostic at `token`.
pub fn add_diagnostic(
    context: *const Context,
    token: ast.TokenIndex,
    code: unit_module.DiagnosticCode,
    message: []const u8,
) unit_module.Error!void {
    assert(token < context.tree.token_starts.len);
    return add_diagnostic_at(context, context.tree.token_starts[token], code, message);
}

/// As `add_diagnostic`, at the byte at `offset`.
pub fn add_diagnostic_at(
    context: *const Context,
    offset: u32,
    code: unit_module.DiagnosticCode,
    message: []const u8,
) unit_module.Error!void {
    assert(message.len > 0 and message.len <= unit_module.message_bytes_max);
    const position = try add_position(context, offset);
    try context.builder.add_diagnostic(code, position, message);
}

/// A position for the byte at `offset`, with its line and column.
pub fn add_position(context: *const Context, offset: u32) unit_module.Error!PositionIndex {
    assert(offset <= context.tree.source.len);
    const place = context.line_starts.place(offset);
    assert(place.line >= 1 and place.column >= 1);
    return context.builder.add_position(.{
        .offset = offset,
        .line = place.line,
        .column = place.column,
    });
}

/// Records every reference of the tree, in node order (the third pass).
pub fn record(context: *const Context) unit_module.Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    assert(context.node_references.len >= tree.node_tags.len);
    @memset(context.node_references[0..tree.node_tags.len], .none);
    var last_go: ?unit_module.ReferenceIndex = null;
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == skipped) continue;
        const node = tree.node(index);
        switch (node.tag) {
            .path => {
                const form = path_form(context, index);
                if (form == .value and is_truth_value(tree, node)) continue;
                const reference = try add_path(context, index, form);
                if (form == .go) last_go = reference;
                if (form == .call or form == .use or form == .branch_use) {
                    try add_item_arguments(context, context.node_parents[index]);
                }
                if (form == .value or form == .history) {
                    try check_self(context, index, reference);
                }
            },
            // An argument of a call or a use follows its call's reference.
            .item => if (context.node_references[index].is_none()) {
                _ = try add_path(context, index, .item);
            },
            .setting => {
                // A setting comes after its `go`'s path and before the next `go`.
                const go = last_go.?;
                _ = try add_names(context, index, node.main_token, node.main_token, .{
                    .form = .setting,
                    .detail = go.to_int(),
                });
            },
            .answer => {
                const event = node.main_token + 1;
                assert(tree.token_tags[event] == .identifier);
                _ = try add_names(context, index, event, event, .{ .form = .event });
            },
            .parameter => if (node.data.lhs != none) {
                const enum_name = node.data.lhs;
                // A word, `int`, names nothing: the declaration keeps it.
                if (tree.token_tags[enum_name] == .identifier) continue;
                _ = try add_names(context, index, enum_name, enum_name, .{
                    .form = .parameter_type,
                    .detail = @backingInt(context.node_declarations[index]),
                });
            },
            else => {},
        }
    }
}

/// Whether a path is `true` or `false`, unquoted and alone: a literal (spec §3.5), not a name.
pub fn is_truth_value(tree: *const ast.Ast, path: Node) bool {
    assert(path.tag == .path);
    if (path.data.lhs != path.main_token) return false;
    const text = tree.token_text(path.main_token);
    return std.mem.eql(u8, text, "true") or std.mem.eql(u8, text, "false");
}

/// The form of a path from where it stands: the slot of its parent it fills.
fn path_form(context: *const Context, path: ast.NodeIndex) ReferenceForm {
    const tree = context.tree;
    const parent = context.node_parents[path];
    assert(parent != none);
    const node = tree.node(parent);
    const first = node.data.lhs == path;
    return switch (node.tag) {
        .call => if (!first)
            .value
        else if (!is_row(context, parent))
            .call
        else if (tree.node_tags[context.node_parents[parent]] == .branch)
            .branch_use
        else
            .use,
        .spoken => if (first) .speaker else .value,
        .effect_set, .effect_add, .effect_subtract => if (first) .target else .value,
        .go => if (first) .go else .value,
        .join => .with,
        .answer => .answer_area,
        .answer_key => if (first) .answer_key else .value,
        .builtin_call => builtin_argument_form(tree.token_text(node.main_token)),
        else => .value,
    };
}

/// Whether the node at `index` stands as a row of its parent, so a call there is a use
/// (spec §5.4), where one in an expression is a call. A branch's condition is no row.
pub fn is_row(context: *const Context, index: ast.NodeIndex) bool {
    const parent = context.node_parents[index];
    assert(parent != none);
    const node = context.tree.node(parent);
    return switch (node.tag) {
        .cue, .option, .routine, .refusal => true,
        .branch => node.data.lhs != index,
        else => false,
    };
}

/// What a path names as an argument of the built-in `name` (`@times`).
pub fn builtin_argument_form(name: []const u8) ReferenceForm {
    assert(name.len >= 1 and name[0] == '@');
    const histories = [_][]const u8{ "@times", "@this_visit", "@picks_since" };
    for (histories) |history| {
        if (std.mem.eql(u8, name, history)) return .history;
    }
    if (std.mem.eql(u8, name, "@reset")) return .folder;
    return .value;
}

/// The items among a call's arguments, each with its place among them plus one, right after
/// the call's reference: the linker checks them against typed parameters (spec §4.5.8).
fn add_item_arguments(context: *const Context, call: ast.NodeIndex) unit_module.Error!void {
    const tree = context.tree;
    assert(tree.node_tags[call] == .call);
    for (tree.list(tree.node_data[call].rhs), 1..) |argument, place| {
        if (tree.node_tags[argument] != .item) continue;
        if (context.node_blocks[argument] == skipped) continue;
        const node = tree.node(argument);
        assert(node.data.lhs >= node.main_token);
        _ = try add_names(context, argument, node.main_token, node.data.lhs, .{
            .form = .item,
            .detail = @intCast(place),
        });
    }
}

const Detail = struct {
    form: ReferenceForm,
    detail: u32 = 0,
};

/// A path's or an item's reference: its names are the tokens from its main token to the last
/// (`lhs`).
fn add_path(
    context: *const Context,
    index: ast.NodeIndex,
    form: ReferenceForm,
) unit_module.Error!unit_module.ReferenceIndex {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .path or node.tag == .item);
    assert(node.data.lhs >= node.main_token);
    var detail: u32 = 0;
    if (form == .call or form == .use or form == .branch_use) {
        const call = tree.node(context.node_parents[index]);
        detail = @intCast(tree.list(call.data.rhs).len);
    } else if (form == .value) {
        detail = @intFromBool(std.mem.startsWith(u8, tree.token_text(node.main_token), "@\""));
    }
    return add_names(context, index, node.main_token, node.data.lhs, .{
        .form = form,
        .detail = detail,
    });
}

/// A reference whose path is the name tokens `first` to `last`, at `first`.
fn add_names(
    context: *const Context,
    index: ast.NodeIndex,
    first: ast.TokenIndex,
    last: ast.TokenIndex,
    detail: Detail,
) unit_module.Error!unit_module.ReferenceIndex {
    const tree = context.tree;
    const builder = context.builder;
    assert(first <= last and last < tree.token_tags.len);
    var token = first;
    while (token <= last) : (token += 1) {
        const tag = tree.token_tags[token];
        assert(tag == .identifier or tag == .dot_name);
        const name = unit_declare.name_of(tree.token_text(token), context.name_buffer);
        try builder.add_reference_name(name);
    }
    const offset = tree.token_starts[first];
    const place = context.line_starts.place(offset);
    const position = try builder.add_position(.{
        .offset = offset,
        .line = place.line,
        .column = place.column,
    });
    const scope = lookup_scope(context, context.node_blocks[index]);
    const reference = try builder.add_reference(detail.form, scope, detail.detail, position);
    assert(context.node_references[index].is_none());
    context.node_references[index] = reference;
    return reference;
}

/// A bare name read inside the cue, option or area it names is always true there, and
/// `@picks_since(x)` inside cue `x` (but in its `needs`) or in option `x`'s rows always 0
/// (spec §6.5.5). Paths name what one file can't tell, so only bare names are checked.
fn check_self(
    context: *const Context,
    path: ast.NodeIndex,
    reference_index: unit_module.ReferenceIndex,
) unit_module.Error!void {
    const builder = context.builder;
    const reference = builder.buffers.references[reference_index.to_int()];
    if (reference.names_count != 1) return;
    const name = builder.buffers.reference_names[reference.names_start];
    const history = reference.form_of() == .history;
    if (history) {
        const call = context.tree.node(context.node_parents[path]);
        const word = context.tree.token_text(call.main_token);
        if (!std.mem.eql(u8, word, "@picks_since")) return;
    }
    var block = context.node_blocks[path];
    var part = context.node_parts[path];
    var steps: u32 = 0;
    while (block != none) : ({
        part = context.node_parts[block];
        block = context.node_blocks[block];
    }) {
        assert(steps <= parser.nesting_max);
        steps += 1;
        const tag = context.tree.node_tags[block];
        if (tag != .cue and tag != .option and tag != .area) continue;
        const declared = context.node_declarations[block];
        if (declared.is_none()) continue;
        if (builder.buffers.declarations[declared.to_int()].name != name) continue;
        if (history) {
            const always_zero = (tag == .cue and part != .needs) or
                (tag == .option and part == .row);
            if (always_zero) try add_self(context, reference, .self_timing);
        } else {
            try add_self(context, reference, .self_name);
        }
        return;
    }
}

fn add_self(
    context: *const Context,
    reference: unit_module.Reference,
    code: unit_module.DiagnosticCode,
) unit_module.Error!void {
    const builder = context.builder;
    assert(code == .self_name or code == .self_timing);
    const name_id = builder.buffers.reference_names[reference.names_start];
    const name = builder.strings.strings().get(name_id);
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A message quotes the name twice at most, cut to `quoted_name_bytes_max`.
    write_self(&writer, name, code) catch unreachable;
    try builder.add_diagnostic(code, reference.position, writer.buffered());
}

fn write_self(
    writer: *std.Io.Writer,
    name: []const u8,
    code: unit_module.DiagnosticCode,
) std.Io.Writer.Error!void {
    const write_quoted = @import("unit_names.zig").write_quoted;
    if (code == .self_name) {
        try write_quoted(writer, "", name);
        try writer.writeAll(" is read inside itself, where it is always true");
    } else {
        try writer.writeAll("'@picks_since' of ");
        try write_quoted(writer, "", name);
        try writer.writeAll(" is always 0 inside it");
    }
}

comptime {
    assert(skipped != none);
}
