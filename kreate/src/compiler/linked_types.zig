//! The type of an expression in a story that linked, for the tools that check a translation
//! (spec §10.1.6.4): the link's own types (story_types.zig), of which the linked story keeps
//! the kinds, over its code. What the code doesn't settle is `unknown` here too.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const story_linked = @import("story_linked.zig");
const story_tree = @import("story_tree.zig");
const story_types = @import("story_types.zig");
const unit_tables = @import("unit_tables.zig");

const CodeRange = unit_tables.CodeRange;
const Linked = story_linked.Linked;
const Target = core.code.Target;
const Type = story_types.Type;
const none = story_tree.none;

/// The type of the value that `code` leaves. It stands in the function or the routine
/// `callable`, a declaration, or anywhere where no parameter is read.
pub fn type_of(
    arena: Allocator,
    linked: *const Linked,
    callable: u32,
    code: CodeRange,
) Allocator.Error!Type {
    assert(code.count > 0);
    const tables = &linked.tables;
    const opcodes = tables.code_opcodes[code.start..][0..code.count];
    const operands = tables.code_operands[code.start..][0..code.count];
    // No instruction leaves more than one value.
    var stack: story_types.Stack = .{ .values = try arena.alloc(Type, code.count) };
    for (opcodes, operands) |byte, operand| {
        const opcode: core.code.Opcode = @fromBackingInt(@intCast(byte));
        switch (opcode) {
            .load => stack.push(type_of_target(linked, callable, @bitCast(operand))),
            .call => {
                const target: Target = @bitCast(operand);
                stack.drop(parameters_of(linked, target));
                stack.push(type_of_target(linked, callable, target));
            },
            else => stack.apply(opcode, operand),
        }
    }
    assert(stack.count == 1);
    return stack.pop();
}

/// How many values a call of the function `target`, or of the one its path starts with, takes.
fn parameters_of(linked: *const Linked, target: Target) u32 {
    const called = if (target.kind == .path) linked.paths[target.index].start else target;
    assert(called.kind == .function);
    return linked.tables.functions[called.index].parameters_count;
}

fn type_of_target(linked: *const Linked, callable: u32, target: Target) Type {
    const declarations = linked.tree.declarations;
    switch (target.kind) {
        .path => {
            const end = linked.paths[target.index].end;
            return story_types.type_at(&linked.tree, &linked.documents, end);
        },
        .variable => return .{ .kind = linked.variable_kinds[target.index] },
        .function => return .{ .kind = linked.function_kinds[target.index] },
        .parameter => {
            const declaration = callable + 1 + target.index;
            assert(declarations[declaration].kind == .parameter);
            assert(declarations[declaration].scope == callable);
            return .{ .kind = linked.parameter_types[declaration].kind_of() };
        },
        .item => return .set(declarations[target.index].scope),
        .@"enum" => return .set(target.index),
        // A history.
        .cue, .option, .area => return .truth,
        else => return .unknown,
    }
}

const testing = std.testing;
const line_testing = @import("line_testing.zig");

/// The kinds of the values that the story's text lines print, in order.
fn expect_kinds(source: []const u8, expected: []const Type.Kind) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try line_testing.link(arena, &.{
        .{ .path = "story.krt", .bytes = source },
        .{ .path = "cards.ziggy", .bytes = "{ \"moth\": .{ .cost = 2, .name = \"Moth\" } }\n" },
        .{ .path = "cards.ziggy-schema", .bytes =
        \\/// kreate: enum Card
        \\$ = {:}Entry
        \\struct Entry {
        \\    cost: int,
        \\    name: bytes,
        \\}
        \\
        },
    });
    var count: u32 = 0;
    for (linked.tables.messages) |message| {
        const range = message.pieces;
        for (linked.tables.message_pieces[range.start..][0..range.count]) |piece| {
            if (piece.kind_of() != .value) continue;
            const owner = message.owner.to_int();
            const found = try type_of(arena, linked, owner, piece.code);
            try testing.expectEqual(expected[count], found.kind);
            count += 1;
        }
    }
    try testing.expectEqual(expected.len, count);
}

test "a value's kind: names, operators, built-ins, calls and paths" {
    try expect_kinds(
        \\var coins = 3
        \\var held = .moth
        \\extern function luck = 1
        \\function double(n: int) = n * 2
        \\function same(n) = n
        \\routine tell(amount: int, share: float, any_value)
        \\    | {coins} {coins + 1} {-coins} {share} {coins / share}
        \\    | {amount} {any_value} {same(coins)} {double(amount) - 1}
        \\    | {luck} {coins > 2} {coins + " left"} {@max(coins, 2)}
        \\    | {held} {held.cost} {held.name} {cards.moth.cost}
        \\end routine
        \\
    , &.{
        .whole, .whole,   .whole,   .decimal, .decimal,
        .whole, .unknown, .unknown, .whole,   .whole,
        .truth, .text,    .whole,   .set,     .whole,
        .text,  .whole,
    });
}
