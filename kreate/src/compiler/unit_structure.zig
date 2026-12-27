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
            else => {},
        }
    }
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
