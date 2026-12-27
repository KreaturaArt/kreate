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
const Range = unit_module.unit_tables.Range;

/// A node's word in `node_records` when it has no record.
pub const no_record: u32 = std.math.maxInt(u32);

pub fn build(context: *const Context) Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    assert(context.builder.records_count(.variables) == 0);
    assert(context.node_records.len >= tree.node_tags.len);
    @memset(context.node_records[0..tree.node_tags.len], no_record);
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == unit_references.skipped) continue;
        switch (tree.node_tags[index]) {
            .@"var" => context.node_records[index] = try context.builder.add_record(.variables, .{
                .declaration = context.node_declarations[index],
                .value = .empty,
            }),
            .cue => try add_cue(context, index),
            .ask => try add_ask(context, index),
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

fn add_cue(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .cue);
    const word = node.data.rhs;
    const side = word != ast.none and tree.token_tags[word] == .keyword_side;
    const again = word != ast.none and (tree.token_tags[word] == .keyword_again or
        (side and tree.token_tags[word + 1] == .keyword_again));
    const items = tree.list(node.data.lhs);
    const conditions = try add_conditions(context, items);
    const offers = try add_menu(context, items);
    context.node_records[index] = try context.builder.add_record(.cues, .{
        .declaration = context.node_declarations[index],
        .flags = .{
            .once = word != ast.none and tree.token_tags[word] == .keyword_once,
            .again = again,
            .side = side,
        },
        .conditions = conditions,
        .rows = .empty,
        .offers = offers,
    });
}

fn add_ask(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    assert(tree.node_tags[index] == .ask);
    const position = try token_position(context, tree.node_main_tokens[index]);
    const offers = try add_menu(context, tree.list(tree.node_data[index].lhs));
    context.node_records[index] = try context.builder.add_record(.asks, .{
        .position = position,
        .offers = offers,
    });
    assert(context.node_records[index] < context.builder.records_count(.asks));
}

/// The `needs` and `wants` lines among `items`, as conditions.
fn add_conditions(context: *const Context, items: []const ast.NodeIndex) Error!Range {
    const tree = context.tree;
    const builder = context.builder;
    const start = builder.records_count(.conditions);
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        const kind: unit_module.unit_tables.ConditionKind = switch (tree.node_tags[item]) {
            .needs => .needs,
            .wants => .wants,
            else => continue,
        };
        context.node_records[item] = try builder.add_record(.conditions, .{
            .position = try token_position(context, tree.node_main_tokens[item]),
            .kind = @backingInt(kind),
            .code = .empty,
        });
    }
    const count = builder.records_count(.conditions) - start;
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

/// A cue's or an ask's options and joins among `items`, as offers: each option's record is
/// written here, so a menu's options are contiguous and in order.
fn add_menu(context: *const Context, items: []const ast.NodeIndex) Error!Range {
    const tree = context.tree;
    const builder = context.builder;
    const start = builder.records_count(.offers);
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        switch (tree.node_tags[item]) {
            .option => {
                const option = try add_option(context, item);
                _ = try builder.add_record(.offers, .{
                    .kind = @backingInt(unit_module.unit_tables.OfferKind.option),
                    .index = option,
                });
            },
            .join => for (tree.list(tree.node_data[item].lhs)) |path| {
                const reference = context.node_references[path];
                if (reference.is_none()) continue;
                _ = try builder.add_record(.offers, .{
                    .kind = @backingInt(unit_module.unit_tables.OfferKind.join),
                    .index = reference.to_int(),
                });
            },
            else => {},
        }
    }
    const count = builder.records_count(.offers) - start;
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

fn add_option(context: *const Context, index: ast.NodeIndex) Error!u32 {
    const tree = context.tree;
    const header = tree.option_header(index);
    const items = tree.list(tree.node_data[index].rhs);
    var refusal = false;
    for (items) |item| {
        if (tree.node_tags[item] == .refusal) refusal = true;
    }
    const word = if (header.word == ast.none) null else tree.token_tags[header.word];
    const position = try token_position(context, tree.node_main_tokens[index]);
    const conditions = try add_conditions(context, items);
    const option = try context.builder.add_record(.options, .{
        .declaration = context.node_declarations[index],
        .position = position,
        .flags = .{
            .say = tree.token_tags[tree.node_main_tokens[index]] == .keyword_say,
            .once = word == .keyword_once,
            .again = word == .keyword_again,
            .title = header.title != ast.none,
            .refusal = refusal,
        },
        .title = .empty,
        .conditions = conditions,
        .refusal = .empty,
        .rows = .empty,
    });
    context.node_records[index] = option;
    return option;
}

fn token_position(context: *const Context, token: ast.TokenIndex) Error!PositionIndex {
    assert(token < context.tree.token_starts.len);
    return unit_references.add_position(context, context.tree.token_starts[token]);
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
