//! A unit's instructions (M2.7), after inkz `src/core/instruction.zig`: a one-byte opcode and
//! a 32-bit operand, kept as two tables (`code_opcodes`, `code_operands`). A comptime table
//! gives each opcode its operand's kind, so building an instruction with the wrong operand is a
//! compile error. The code is stack code: an expression leaves its value on the stack, and a
//! row leaves the stack as it found it (M2.8).
//!
//! An operand that names something is a reference of the unit (unit.zig), which the linker
//! resolves, as it patches a relocation. No types are checked: values are dynamically typed
//! (spec §6.3).

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const unit_module = @import("unit.zig");

pub const Opcode = core.code.Opcode;
pub const BuiltinCall = core.code.BuiltinCall;

pub const OperandKind = enum {
    none,
    integer,
    decimal,
    string,
    reference,
    count,
    builtin,
    /// An instruction's index in the code.
    target,
    /// A record of the unit's `messages`.
    message,
    /// A record of the unit's `asks`.
    ask,
    /// A record of the unit's `variation_sites`.
    site,
};

pub fn operand_kind(opcode: Opcode) OperandKind {
    return switch (opcode) {
        .integer => .integer,
        .decimal => .decimal,
        .text => .string,
        .set => .count,
        .message, .say, .tag => .message,
        .load, .reference, .call, .store, .run, .setting, .go => .reference,
        .builtin, .run_builtin => .builtin,
        .jump_if_false_or_pop, .jump_if_true_or_pop, .jump, .jump_if_false => .target,
        .ask => .ask,
        .vary => .site,
        .true, .false, .negate, .not, .finish => .none,
        .multiply, .divide, .add, .subtract => .none,
        .equal, .not_equal, .less, .less_equal, .greater, .greater_equal, .has, .lacks => .none,
    };
}

/// The Zig type of an operand of kind `kind`.
pub fn Operand(comptime kind: OperandKind) type {
    return switch (kind) {
        .none => void,
        .integer => i32,
        .decimal => f32,
        .string => unit_module.StringId,
        .reference => unit_module.ReferenceIndex,
        .count, .target, .message, .ask, .site => u32,
        .builtin => BuiltinCall,
    };
}

/// The operand word of a typed operand.
pub fn word_of(comptime opcode: Opcode, operand: Operand(operand_kind(opcode))) u32 {
    return switch (comptime operand_kind(opcode)) {
        .none => 0,
        .integer, .decimal, .builtin => @bitCast(operand),
        .count, .target, .message, .ask, .site => operand,
        .string, .reference => @backingInt(operand),
    };
}

/// The typed operand of an instruction of `opcode` whose word is `word`.
pub fn operand_of(comptime opcode: Opcode, word: u32) Operand(operand_kind(opcode)) {
    return switch (comptime operand_kind(opcode)) {
        .none => assert(word == 0),
        .integer, .decimal, .builtin => @bitCast(word),
        .count, .target, .message, .ask, .site => word,
        .string, .reference => @fromBackingInt(word),
    };
}

/// The reference forms an opcode's operand may name.
pub fn takes_form(opcode: Opcode, form: unit_module.ReferenceForm) bool {
    assert(operand_kind(opcode) == .reference);
    return switch (opcode) {
        // An effect's `+` and `-` load the variable they set.
        .load => form == .value or form == .item or form == .target,
        .reference => form == .history or form == .folder,
        .call => form == .call,
        .store => form == .target,
        .run => form == .use or form == .branch_use,
        .setting => form == .setting,
        .go => form == .go,
        else => unreachable,
    };
}

test "every opcode's operand round-trips through its word" {
    inline for (comptime std.enums.values(Opcode)) |opcode| {
        const kind = comptime operand_kind(opcode);
        const sample: Operand(kind) = switch (kind) {
            .none => {},
            .integer => std.math.minInt(i32),
            .decimal => -2.5,
            .string, .reference => @fromBackingInt(7),
            .count, .target, .message, .ask, .site => 42,
            .builtin => .{ .builtin = 16, .arguments = 3 },
        };
        const word = word_of(opcode, sample);
        try std.testing.expectEqual(sample, operand_of(opcode, word));
    }
}
