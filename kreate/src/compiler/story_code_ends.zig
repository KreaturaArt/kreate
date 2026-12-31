//! What takes the value of each expression of a unit, by where its code ends. An operator's or
//! a row's instruction takes its own operands; a condition, a declaration's value or a slot of
//! a line only has the range of its code, whose value story_keys.zig meets as its scan reaches
//! the end.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_instructions = @import("unit_instructions.zig");

const Unit = unit_module.Unit;
const CodeRange = unit_tables.CodeRange;
const PositionIndex = unit_module.PositionIndex;
const BuiltinCall = unit_instructions.BuiltinCall;

pub const Use = enum(u8) {
    none,
    /// A variable's or a function's value, or an arm's: any type.
    value,
    /// Conditions: a `needs` or a `wants` line, an arm's or a line's `if`.
    needs,
    wants,
    @"if",
    /// `{expr}`: what a line prints.
    printed,
    /// The arguments of a line's form, `{@plural(n): …`.
    form,
};

/// The operator whose right operand ends here, as its jump over it says.
pub const Operator = enum(u8) { none, @"and", @"or" };

pub const End = struct {
    use: Use = .none,
    operator: Operator = .none,
    /// Where what takes the value stands: a condition's line, a declaration's name, a line.
    position: PositionIndex = @fromBackingInt(0),
    /// For `form`: the built-in and how many values it takes.
    form: BuiltinCall = .{ .builtin = 0, .arguments = 0 },
};

/// The uses of `unit`'s expressions, in `ends`: at each index of the code, that of the one
/// that ends before it.
pub fn find(unit: *const Unit, ends: []End) void {
    const tables = unit.tables;
    assert(ends.len == tables.code_opcodes.len + 1);
    @memset(ends, .{});
    for (tables.variables) |variable| {
        add_value(unit, ends, variable.value, variable.declaration);
    }
    for (tables.functions) |function| {
        add_value(unit, ends, function.value, function.declaration);
    }
    for (tables.arms) |arm| {
        add(ends, arm.condition, .{ .use = .@"if", .position = arm.position });
        add(ends, arm.value, .{ .use = .value, .position = arm.position });
    }
    for (tables.conditions) |condition| {
        add(ends, condition.code, .{
            .use = if (condition.kind_of() == .needs) .needs else .wants,
            .position = condition.position,
        });
    }
    for (tables.messages) |message| {
        const pieces = tables.message_pieces[message.pieces.start..][0..message.pieces.count];
        for (pieces) |piece| {
            const use: Use = switch (piece.kind_of()) {
                .value => .printed,
                .form_if => .@"if",
                .form_builtin => .form,
                .text, .broken, .separator, .close, .glue => continue,
            };
            add(ends, piece.code, .{
                .use = use,
                .position = message.position,
                .form = if (use == .form) @bitCast(piece.builtin) else .{
                    .builtin = 0,
                    .arguments = 0,
                },
            });
        }
    }
}

fn add_value(
    unit: *const Unit,
    ends: []End,
    code: CodeRange,
    declaration: unit_module.DeclarationIndex,
) void {
    const position = unit.declarations[declaration.to_int()].position;
    add(ends, code, .{ .use = .value, .position = position });
}

/// Code without instructions, a form's without inputs say, leaves nothing to take.
fn add(ends: []End, code: CodeRange, end: End) void {
    assert(end.use != .none);
    if (code.count == 0) return;
    const index = code.start + code.count;
    assert(index < ends.len);
    // Two expressions share no code, so none ends where another does.
    assert(ends[index].use == .none);
    ends[index] = end;
}
