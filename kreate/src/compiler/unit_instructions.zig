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
const unit_module = @import("unit.zig");

pub const Opcode = enum(u8) {
    // Literals.
    /// A whole number.
    integer,
    /// A decimal: an f32's bits.
    decimal,
    text,
    true,
    false,
    /// `[a, b]`: pops its items, as many as the operand says, and pushes their set.
    set,
    /// A message's text, its slots worked out: a function's text line (spec §4.4).
    message,

    // Names.
    /// The value a reference names: a variable, a history, data, an item or an enum's set.
    load,
    /// A cue, option, area or folder, unevaluated, for the built-in that takes it.
    reference,
    /// Pops the arguments, as many as the reference's detail says, and calls the function.
    call,
    /// Pops the arguments and pushes the built-in's value.
    builtin,

    // Operators (spec §6.4).
    negate,
    not,
    multiply,
    divide,
    add,
    subtract,
    equal,
    not_equal,
    less,
    less_equal,
    greater,
    greater_equal,
    has,
    lacks,

    // Jumps, forward only, inside the code range.
    /// `and`: on false, jump and keep it; else pop it.
    jump_if_false_or_pop,
    /// `or`: on true, jump and keep it; else pop it.
    jump_if_true_or_pop,
    /// After a branch of a row group: to the group's end.
    jump,
    /// A branch's condition: pops it, and jumps on false.
    jump_if_false,

    // Rows (spec §5).
    /// Prints a text line or a spoken line (§5.1, §5.2).
    say,
    /// A tag that follows no line, for the next printed line (§5.1.2).
    tag,
    /// Pops the value into the variable an effect sets (§5.3).
    store,
    /// Pops the arguments, as many as the reference's detail says, and runs the routine (§5.4).
    run,
    /// Pops the arguments and runs the built-in routine.
    run_builtin,
    /// Pops a value for a setting of the `go` that follows (§5.5).
    setting,
    /// Moves to the area, then sets its settings: the run's cue, options, asks and routines
    /// end.
    go,
    /// Ends the run (§8.10).
    finish,
    /// Offers the ask's menu (§5.8), then goes on after it.
    ask,
};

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
};

/// A built-in's id (unit_builtins.builtins) and how many arguments it pops.
pub const BuiltinCall = packed struct(u32) {
    builtin: u8,
    arguments: u24,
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
        .count, .target, .message, .ask => u32,
        .builtin => BuiltinCall,
    };
}

/// The operand word of a typed operand.
pub fn word_of(comptime opcode: Opcode, operand: Operand(operand_kind(opcode))) u32 {
    return switch (comptime operand_kind(opcode)) {
        .none => 0,
        .integer, .decimal, .builtin => @bitCast(operand),
        .count, .target, .message, .ask => operand,
        .string, .reference => @backingInt(operand),
    };
}

/// The typed operand of an instruction of `opcode` whose word is `word`.
pub fn operand_of(comptime opcode: Opcode, word: u32) Operand(operand_kind(opcode)) {
    return switch (comptime operand_kind(opcode)) {
        .none => assert(word == 0),
        .integer, .decimal, .builtin => @bitCast(word),
        .count, .target, .message, .ask => word,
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
            .count, .target, .message, .ask => 42,
            .builtin => .{ .builtin = 16, .arguments = 3 },
        };
        const word = word_of(opcode, sample);
        try std.testing.expectEqual(sample, operand_of(opcode, word));
    }
}
