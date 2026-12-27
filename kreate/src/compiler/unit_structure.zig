//! Fills the structure tables (unit_tables.zig) in one pass over the nodes in index order:
//! children come before their parents, so a record's parts are written before it, and the
//! parts of one owner are contiguous. A node a syntax error broke, or anything under one, has
//! no record.

const std = @import("std");
const assert = std.debug.assert;
const ast = @import("ast.zig");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_references = @import("unit_references.zig");

const Error = unit_module.Error;
const Context = unit_references.Context;
const PositionIndex = unit_module.PositionIndex;

pub fn build(context: *const Context) Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    assert(context.builder.records_count(.variables) == 0);
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == unit_references.skipped) continue;
        switch (tree.node_tags[index]) {
            .@"var" => _ = try context.builder.add_record(.variables, .{
                .declaration = context.node_declarations[index],
                .value = .empty,
            }),
            .@"enum" => try add_enum(context, index),
            .function, .function_table => try add_function(context, index),
            .routine => try add_routine(context, index),
            else => {},
        }
    }
}

/// Whether the declaration at `index` is written `extern`.
fn is_extern(tree: *const ast.Ast, index: ast.NodeIndex) bool {
    const keyword = tree.node_main_tokens[index];
    assert(keyword > 0 or tree.token_tags[keyword] != .keyword_extern);
    return keyword > 0 and tree.token_tags[keyword - 1] == .keyword_extern;
}

/// How many of `parameters`' declarations follow the declaration of the function or routine
/// at `index`: none when it has none itself.
fn parameters_count(
    context: *const Context,
    index: ast.NodeIndex,
    parameters: []const ast.NodeIndex,
) u32 {
    if (context.node_declarations[index].is_none()) return 0;
    var count: u32 = 0;
    for (parameters) |parameter| {
        assert(context.tree.node_tags[parameter] == .parameter);
        if (!context.node_declarations[parameter].is_none()) count += 1;
    }
    assert(count <= parameters.len);
    return count;
}

/// A function, and its table's arms, which follow the arms of the function before.
fn add_function(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    const builder = context.builder;
    const table = node.tag == .function_table;
    const parameters = if (node.data.lhs == ast.none) &.{} else tree.list(node.data.lhs);
    const start = builder.records_count(.arms);
    if (table) {
        for (tree.list(node.data.rhs)) |arm| {
            if (context.node_blocks[arm] == unit_references.skipped) continue;
            if (tree.node_tags[arm] != .table_arm) continue;
            _ = try builder.add_record(.arms, .{
                .position = try line_position(context, tree.node_main_tokens[arm]),
                .condition = .empty,
                .value = .empty,
            });
        }
    }
    _ = try builder.add_record(.functions, .{
        .declaration = context.node_declarations[index],
        .flags = .{ .@"extern" = is_extern(tree, index), .table = table },
        .parameters_count = parameters_count(context, index, parameters),
        .value = .empty,
        .arms = .{ .start = start, .count = builder.records_count(.arms) - start },
    });
}

fn add_routine(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const header = tree.routine_header(index);
    const parameters = if (header.parameters == ast.none) &.{} else tree.list(header.parameters);
    const external = is_extern(tree, index);
    var body = false;
    for (tree.list(tree.node_data[index].rhs)) |row| {
        if (tree.node_tags[row] != .note) body = true;
    }
    // A word on a routine that isn't extern is a syntax error, and only `@wait` is a word.
    const wait = external and header.word != ast.none and
        std.mem.eql(u8, tree.token_text(header.word), "@wait");
    _ = try context.builder.add_record(.routines, .{
        .declaration = context.node_declarations[index],
        .flags = .{ .@"extern" = external, .wait = wait, .body = body },
        .parameters_count = parameters_count(context, index, parameters),
        .body = .empty,
    });
}

/// A position at the first token of `token`'s line.
fn line_position(context: *const Context, token: ast.TokenIndex) Error!PositionIndex {
    const source = context.tree.source;
    const offset = context.tree.token_starts[token];
    const line = context.line_starts.place(offset).line;
    var first = context.line_starts.starts[line - 1];
    while (first < offset and source[first] == ' ') first += 1;
    assert(first <= offset);
    return unit_references.add_position(context, first);
}

/// An enum and its items, which follow the items of the enum before it.
fn add_enum(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    assert(tree.node_tags[index] == .@"enum");
    const builder = context.builder;
    const start = builder.records_count(.items);
    var value: ?i32 = 0;
    for (tree.list(tree.node_data[index].lhs)) |item| {
        value = unit_names.item_value(tree, item, value);
        _ = try builder.add_record(.items, .{
            .declaration = context.node_declarations[item],
            // Out of range is a diagnostic already (unit_names.check_enums).
            .value = value orelse 0,
        });
    }
    const count = builder.records_count(.items) - start;
    _ = try builder.add_record(.enums, .{
        .declaration = context.node_declarations[index],
        .items = .{ .start = start, .count = count },
    });
}
