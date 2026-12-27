//! Lowers expressions to code (M2.7, spec §6), in the manner of Zig's AstGen. The parser adds
//! an expression's nodes children first and without gaps, so the nodes from its first to its
//! root are its subtree in post order: a scan over them emits stack code, and needs no
//! recursion. Only `and` and `or` need more: the jump after their left operand, patched at
//! their own node, on a bounded stack.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const parser = @import("parser.zig");
const unit_module = @import("unit.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_declare = @import("unit_declare.zig");
const unit_references = @import("unit_references.zig");

const Error = unit_module.Error;
const Context = unit_references.Context;
const CodeRange = unit_module.unit_tables.CodeRange;
const Opcode = unit_instructions.Opcode;

const whole_number_message = std.fmt.comptimePrint(
    "a whole number is from {d} to {d}",
    .{ std.math.minInt(i32), std.math.maxInt(i32) },
);
const decimal_message = "a decimal is a 32-bit float: this one is too large";

/// The jumps of `and` and `or` waiting for their right operand. Each waits while the scan is
/// inside its right operand, which holds another without parentheses only for an `or` over
/// an `and`; parentheses and calls nest at most `parser.nesting_max` deep.
const jumps_max = 2 * (parser.nesting_max + 1);
const Jumps = core.BoundedStack(u32, jumps_max);

/// Adds an instruction and gives its index.
pub fn emit(
    context: *const Context,
    comptime opcode: Opcode,
    operand: unit_instructions.Operand(unit_instructions.operand_kind(opcode)),
) Error!u32 {
    const builder = context.builder;
    const word = unit_instructions.word_of(opcode, operand);
    const index = try builder.add_record(.code_opcodes, @backingInt(opcode));
    const operand_index = try builder.add_record(.code_operands, word);
    assert(index == operand_index);
    return index;
}

/// The code since `start`, as a range.
pub fn range_since(context: *const Context, start: u32) CodeRange {
    const count = context.builder.records_count(.code_opcodes) - start;
    assert(count == context.builder.records_count(.code_operands) - start);
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

/// The code of the expression at `root`, which leaves its value on the stack. An expression
/// a syntax error broke has none.
pub fn lower_expression(context: *const Context, root: ast.NodeIndex) Error!CodeRange {
    const tree = context.tree;
    if (root == ast.none) return .empty;
    if (context.node_blocks[root] == unit_references.skipped) return .empty;
    const start = context.builder.records_count(.code_opcodes);
    var jumps: Jumps = .{};
    var index = first_node(tree, root);
    while (index <= root) : (index += 1) {
        const parent = context.node_parents[index];
        assert(index == root or (parent > index and parent <= root));
        try lower_node(context, index, &jumps);
        if (index == root) break;
        const tag = tree.node_tags[parent];
        if (tree.node_data[parent].lhs != index) continue;
        // After an `and`'s or `or`'s left operand: its jump, to after its right one.
        const jump = switch (tag) {
            .@"and" => try emit(context, .jump_if_false_or_pop, 0),
            .@"or" => try emit(context, .jump_if_true_or_pop, 0),
            else => continue,
        };
        jumps.push(jump) catch unreachable; // `jumps_max` bounds them, as above.
    }
    assert(jumps.is_empty());
    return range_since(context, start);
}

/// The lowest node of `root`'s subtree: its first child's, down to a leaf.
fn first_node(tree: *const ast.Ast, root: ast.NodeIndex) ast.NodeIndex {
    var node = root;
    for (0..root + 1) |_| {
        var children = tree.children(node);
        const child = children.next() orelse return node;
        assert(child < node);
        node = child;
    }
    unreachable;
}

fn lower_node(context: *const Context, index: ast.NodeIndex, jumps: *Jumps) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    switch (node.tag) {
        .integer, .float => try lower_number(context, index),
        .string => {
            const quoted = tree.token_text(node.main_token);
            const text = unit_declare.name_of(quoted, context.name_buffer);
            _ = try emit(context, .text, try context.builder.strings.intern(text));
        },
        .path => try lower_path(context, index),
        .item => {
            const reference = context.node_references[index];
            if (!reference.is_none()) _ = try emit(context, .load, reference);
        },
        .set => _ = try emit(context, .set, @intCast(tree.list(node.data.lhs).len)),
        .call => {
            const reference = context.node_references[node.data.lhs];
            if (!reference.is_none()) _ = try emit(context, .call, reference);
        },
        .builtin_call => {
            // An unknown built-in is a diagnostic already (unit_builtins.zig).
            const id = unit_builtins.ids.get(tree.token_text(node.main_token)) orelse return;
            const arguments = tree.list(node.data.lhs).len;
            assert(arguments <= std.math.maxInt(u24));
            _ = try emit(context, .builtin, .{ .builtin = id, .arguments = @intCast(arguments) });
        },
        // A literal's `-` is the literal's (`lower_number`).
        .negate => if (!is_number(tree, node.data.lhs)) {
            _ = try emit(context, .negate, {});
        },
        .@"and", .@"or" => {
            const jump = jumps.pop().?;
            const target = context.builder.records_count(.code_opcodes);
            context.builder.buffers.tables.code_operands[jump] = target;
        },
        .grouped => {},
        .not => _ = try emit(context, .not, {}),
        .multiply => _ = try emit(context, .multiply, {}),
        .divide => _ = try emit(context, .divide, {}),
        .add => _ = try emit(context, .add, {}),
        .subtract => _ = try emit(context, .subtract, {}),
        .equal => _ = try emit(context, .equal, {}),
        .not_equal => _ = try emit(context, .not_equal, {}),
        .less => _ = try emit(context, .less, {}),
        .less_equal => _ = try emit(context, .less_equal, {}),
        .greater => _ = try emit(context, .greater, {}),
        .greater_equal => _ = try emit(context, .greater_equal, {}),
        .has => _ = try emit(context, .has, {}),
        .lacks => _ = try emit(context, .lacks, {}),
        else => {},
    }
}

fn is_number(tree: *const ast.Ast, index: ast.NodeIndex) bool {
    const tag = tree.node_tags[index];
    return tag == .integer or tag == .float;
}

/// A whole number or a decimal, negated when it is a `-`'s operand, so `-2147483648` fits.
fn lower_number(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const token = tree.node_main_tokens[index];
    const parent = context.node_parents[index];
    const negated = parent != ast.none and tree.node_tags[parent] == .negate;
    const text = tree.token_text(token);
    if (tree.node_tags[index] == .integer) {
        const magnitude = std.fmt.parseInt(i64, text, 10) catch std.math.maxInt(i64);
        const value = std.math.cast(i32, if (negated) -magnitude else magnitude) orelse {
            try unit_references.add_diagnostic(context, token, .limit, whole_number_message);
            _ = try emit(context, .integer, 0);
            return;
        };
        _ = try emit(context, .integer, value);
        return;
    }
    const magnitude = std.fmt.parseFloat(f32, text) catch std.math.inf(f32);
    if (!std.math.isFinite(magnitude)) {
        try unit_references.add_diagnostic(context, token, .limit, decimal_message);
        _ = try emit(context, .decimal, 0);
        return;
    }
    _ = try emit(context, .decimal, if (negated) -magnitude else magnitude);
}

/// A path: `true` or `false`, a value, or a cue, option, area or folder for a built-in. A
/// callee's path is its call's.
fn lower_path(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    if (unit_references.is_truth_value(tree, node)) {
        const truth = std.mem.eql(u8, tree.token_text(node.main_token), "true");
        _ = try if (truth) emit(context, .true, {}) else emit(context, .false, {});
        return;
    }
    const reference = context.node_references[index];
    if (reference.is_none()) return;
    const form = context.builder.buffers.references[reference.to_int()].form_of();
    switch (form) {
        .value => _ = try emit(context, .load, reference),
        .history, .folder => _ = try emit(context, .reference, reference),
        else => {},
    }
}
