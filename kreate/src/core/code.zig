//! The code's instructions, which the compiler writes and the runtime runs (spec §13.2): a
//! one-byte opcode and a 32-bit operand. The opcode values are the order below, which the
//! unit format and the linked story keep (docs/unit_format.md).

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

/// A built-in's id (builtins.zig) and how many arguments it pops.
pub const BuiltinCall = packed struct(u32) {
    builtin: u8,
    arguments: u24,
};
