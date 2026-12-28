//! Lowers rows to code (M2.8, spec §5): a cue's, an option's, an option's refusal and a
//! routine's body, each one code range. A row's messages and asks were written before it, at
//! their own nodes (unit_messages.zig, unit_structure.zig), so a body's code is never
//! interrupted. A row group's branch holds only simple rows (§5.6), so nothing recurses.
//!
//! A variation row is a `vary` and a jump table: a jump to each choice's rows, and one past
//! them all, which `@once` takes when its choices are used up.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const ast = @import("ast.zig");
const unit_module = @import("unit.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_references = @import("unit_references.zig");
const unit_code = @import("unit_code.zig");
const unit_messages = @import("unit_messages.zig");
const unit_instructions = @import("unit_instructions.zig");

const Error = unit_module.Error;
const Context = unit_references.Context;
const CodeRange = unit_module.unit_tables.CodeRange;
const no_record = unit_module.unit_tables.no_record;
const emit = unit_code.emit;

/// The code of the rows among `items`, a body's list: what isn't a row (its notes, `needs`,
/// `wants`, refusal, options and joins) has none.
pub fn lower_body(context: *const Context, items: []const ast.NodeIndex) Error!CodeRange {
    const tree = context.tree;
    const start = context.builder.records_count(.code_opcodes);
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        switch (tree.node_tags[item]) {
            .note, .needs, .wants, .refusal, .option, .join, .broken => {},
            .if_group => try lower_group(context, item),
            .variation => try lower_variation(context, item),
            .ask => {
                const ask = context.node_records[item];
                if (ask != no_record) _ = try emit(context, .ask, ask);
            },
            else => try lower_row(context, item),
        }
    }
    return unit_code.range_since(context, start);
}

/// The code of a branch's rows, or of an option's refusal: the row and its `also:` rows.
pub fn lower_branch(context: *const Context, rows: []const ast.NodeIndex) Error!CodeRange {
    const start = context.builder.records_count(.code_opcodes);
    for (rows) |row| {
        if (context.node_blocks[row] == unit_references.skipped) continue;
        try lower_row(context, row);
    }
    return unit_code.range_since(context, start);
}

/// `if c: … else if c: … else: …`: each condition, a jump past its branch on false, and
/// after each branch but the last a jump to the group's end, patched there. Only the group
/// emits `jump`: its branches' rows hold none.
fn lower_group(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const builder = context.builder;
    const operands = builder.buffers.tables.code_operands;
    const opcodes = builder.buffers.tables.code_opcodes;
    const start = builder.records_count(.code_opcodes);
    const branches = tree.list(tree.node_data[index].lhs);
    for (branches, 0..) |branch, position| {
        if (context.node_blocks[branch] == unit_references.skipped) continue;
        if (tree.node_tags[branch] != .branch) continue;
        const node = tree.node(branch);
        var skip: ?u32 = null;
        if (node.data.lhs != ast.none) {
            _ = try unit_code.lower_expression(context, node.data.lhs);
            skip = try emit(context, .jump_if_false, 0);
        }
        _ = try lower_branch(context, tree.list(node.data.rhs));
        if (position + 1 < branches.len) _ = try emit(context, .jump, 0);
        if (skip) |jump| operands[jump] = builder.records_count(.code_opcodes);
    }
    const end = builder.records_count(.code_opcodes);
    for (start..end) |instruction| {
        if (opcodes[instruction] != @backingInt(unit_instructions.Opcode.jump)) continue;
        assert(operands[instruction] == 0);
        operands[instruction] = end;
    }
}

/// `@cycle: … else: …` (spec §5.7): its site, `vary`, the jump table, then each choice's
/// rows and a jump to the end, all patched there.
fn lower_variation(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const builder = context.builder;
    const operands = builder.buffers.tables.code_operands;
    // An unknown built-in is a diagnostic already (unit_builtins.zig).
    const id = unit_builtins.ids.get(tree.token_text(tree.node_main_tokens[index])) orelse return;
    var choices: [limits.choices_per_site_max]ast.NodeIndex = undefined;
    var count: u32 = 0;
    for (tree.list(tree.node_data[index].lhs)) |branch| {
        if (context.node_blocks[branch] == unit_references.skipped) continue;
        if (tree.node_tags[branch] != .branch) continue;
        // More is a diagnostic already (unit_limits.zig).
        if (count == choices.len) break;
        choices[count] = branch;
        count += 1;
    }
    if (count == 0) return;
    const site = try builder.add_record(.variation_sites, .{
        .builtin = id,
        .choices = count,
        .holder = unit_messages.holder_of(context, index),
    });
    _ = try emit(context, .vary, site);
    const table = try emit(context, .jump, 0);
    for (1..count + 1) |_| _ = try emit(context, .jump, 0);
    var ends: [limits.choices_per_site_max]u32 = undefined;
    for (choices[0..count], 0..) |branch, choice| {
        operands[table + choice] = builder.records_count(.code_opcodes);
        _ = try lower_branch(context, tree.list(tree.node_data[branch].rhs));
        ends[choice] = try emit(context, .jump, 0);
    }
    const end = builder.records_count(.code_opcodes);
    operands[table + count] = end;
    for (ends[0..count]) |jump| operands[jump] = end;
}

/// A simple row: text, a spoken line, a tag, an effect, a use or a move.
fn lower_row(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    switch (node.tag) {
        .text_run => for (tree.list(node.data.lhs)) |line| {
            if (tree.node_tags[line] != .prose) continue;
            try say(context, line);
        },
        .spoken => for (tree.list(node.data.rhs)) |line| {
            if (tree.node_tags[line] == .prose) try say(context, line);
        },
        .tag => {
            const message = context.node_records[index];
            if (message != no_record) _ = try emit(context, .tag, message);
        },
        .effect_set, .effect_add, .effect_subtract => try lower_effect(context, index),
        .call => {
            const reference = context.node_references[node.data.lhs];
            try lower_arguments(context, tree.list(node.data.rhs));
            if (!reference.is_none()) _ = try emit(context, .run, reference);
        },
        .builtin_call => {
            const arguments = tree.list(node.data.lhs);
            try lower_arguments(context, arguments);
            // An unknown built-in is a diagnostic already (unit_builtins.zig).
            const id = unit_builtins.ids.get(tree.token_text(node.main_token)) orelse return;
            _ = try emit(context, .run_builtin, .{
                .builtin = id,
                .arguments = @intCast(arguments.len),
            });
        },
        .go => try lower_go(context, index),
        .finish => _ = try emit(context, .finish, {}),
        .note, .broken => {},
        else => unreachable,
    }
}

fn say(context: *const Context, line: ast.NodeIndex) Error!void {
    assert(context.tree.node_tags[line] == .prose);
    const message = context.node_records[line];
    if (message != no_record) _ = try emit(context, .say, message);
}

fn lower_arguments(context: *const Context, arguments: []const ast.NodeIndex) Error!void {
    assert(arguments.len <= std.math.maxInt(u24));
    for (arguments) |argument| _ = try unit_code.lower_expression(context, argument);
}

/// `x = v`, and `x + v` or `x - v` as `x = x + v` or `x = x - v` (spec §5.3).
fn lower_effect(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    const target = context.node_references[node.data.lhs];
    if (target.is_none()) return;
    if (node.tag != .effect_set) _ = try emit(context, .load, target);
    _ = try unit_code.lower_expression(context, node.data.rhs);
    switch (node.tag) {
        .effect_set => {},
        .effect_add => _ = try emit(context, .add, {}),
        .effect_subtract => _ = try emit(context, .subtract, {}),
        else => unreachable,
    }
    _ = try emit(context, .store, target);
}

/// `go a(x = v, …)`: each setting's value, worked out before the move (spec §5.5.1).
fn lower_go(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    const area = context.node_references[node.data.lhs];
    if (area.is_none()) return;
    const settings = if (node.data.rhs == ast.none) &.{} else tree.list(node.data.rhs);
    for (settings) |setting| {
        if (tree.node_tags[setting] != .setting) continue;
        const reference = context.node_references[setting];
        if (reference.is_none()) continue;
        _ = try unit_code.lower_expression(context, tree.node_data[setting].lhs);
        _ = try emit(context, .setting, reference);
    }
    _ = try emit(context, .go, area);
}
