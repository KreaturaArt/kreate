//! A unit's structure tables (M2.6): the flat records the runtime and the card table (spec
//! §11.6) read, one table per construct, for the whole language. A record names the
//! declaration of its construct (unit.zig), the records of its parts by index ranges, and its
//! code by a `CodeRange`, which stays empty until the bytecode steps (M2.7, M2.8) fill it.
//!
//! `Table` lists them: the unit's `tables`, its buffers, their lengths, the image's sections and
//! the tests' storage all follow from it, so a table is its record type, the pass that fills it
//! (unit_structure.zig), its load checks and its dump lines.
//!
//! Records are written in node order, children before their parents, so a record's parts exist
//! when it is written, and the parts of one owner are contiguous.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_module = @import("unit.zig");

const DeclarationIndex = unit_module.DeclarationIndex;
const PositionIndex = unit_module.PositionIndex;

/// Records `start` to `start + count` of another table.
pub const Range = extern struct {
    start: u32,
    count: u32,

    pub const empty: Range = .{ .start = 0, .count = 0 };

    pub fn fits(range: Range, length: usize) bool {
        return range.start <= length and range.count <= length - range.start;
    }
};

/// A piece of the unit's code. Until the code section exists (M2.7) every one is empty.
pub const CodeRange = extern struct {
    start: u32,
    count: u32,

    pub const empty: CodeRange = .{ .start = 0, .count = 0 };

    pub fn is_empty(range: CodeRange) bool {
        return range.start == 0 and range.count == 0;
    }
};

/// `var NAME = value` (spec §4.1), at folder scope, in an area or in a character.
pub const Variable = extern struct {
    declaration: DeclarationIndex,
    /// The starting value (§4.2).
    value: CodeRange,
};

/// `enum NAME: items` (spec §4.3).
pub const Enum = extern struct {
    declaration: DeclarationIndex,
    items: Range,
};

/// `.item [= value]`: its value is written, or the one before it plus one, from 1.
pub const Item = extern struct {
    declaration: DeclarationIndex,
    value: i32,
};

pub const FunctionFlags = packed struct(u32) {
    @"extern": bool,
    /// Its value is a table of arms, not one expression.
    table: bool,
    unused: u30 = 0,
};

/// `function NAME [params] = value`, or with a table of arms (spec §4.4). Its parameters'
/// declarations follow its own.
pub const Function = extern struct {
    declaration: DeclarationIndex,
    flags: FunctionFlags,
    parameters_count: u32,
    /// The value, for a function without a table.
    value: CodeRange,
    /// A table's arms, which follow the arms of the function before; the last is `else:`.
    arms: Range,
};

/// `if C: value`, `else if C: value` or `else: value` in a function's table.
pub const Arm = extern struct {
    /// Where its line starts.
    position: PositionIndex,
    condition: CodeRange,
    value: CodeRange,
};

pub const RoutineFlags = packed struct(u32) {
    @"extern": bool,
    /// An extern routine's `@wait`: the game resumes it (spec §4.5).
    wait: bool,
    /// It has rows: an extern routine's are its fallback.
    body: bool,
    unused: u29 = 0,
};

/// `[extern] routine NAME [params] [@wait]` (spec §4.5). Its parameters' declarations follow
/// its own.
pub const Routine = extern struct {
    declaration: DeclarationIndex,
    flags: RoutineFlags,
    parameters_count: u32,
    body: CodeRange,
};

pub const Table = enum {
    variables,
    enums,
    items,
    functions,
    arms,
    routines,

    pub fn Element(comptime table: Table) type {
        return switch (table) {
            .variables => Variable,
            .enums => Enum,
            .items => Item,
            .functions => Function,
            .arms => Arm,
            .routines => Routine,
        };
    }

    /// The fewest source bytes a record of the table stands for, with what separates it
    /// from the next: `var a=1` and a newline, `enum a:.b`, `.a,`, `function a=1`,
    /// `else:1`, `extern routine a`.
    fn record_bytes_min(table: Table) u32 {
        return switch (table) {
            .variables, .enums, .functions, .routines => 8,
            .items => 3,
            .arms => 4,
        };
    }
};

pub const tables = std.enums.values(Table);

/// A struct with a slice field per table, of its records: const for a unit, else its buffers.
fn TablesOf(comptime constant: bool) type {
    var types: [tables.len]type = undefined;
    for (tables, &types) |table, *field_type| {
        field_type.* = if (constant) []const table.Element() else []table.Element();
    }
    return @Struct(.auto, null, std.meta.fieldNames(Table), &types, &@splat(.{}));
}

/// A unit's tables.
pub const Tables = TablesOf(true);
/// The caller's storage for a unit's tables, each at least its `Lengths` long.
pub const Buffers = TablesOf(false);
/// Each table's length, or the count of its records so far.
pub const Lengths = std.EnumArray(Table, u32);

/// How many records a source of `source_bytes` bytes can need in each table.
pub fn lengths_of(source_bytes: u32) Lengths {
    assert(source_bytes <= limits.file_bytes_max);
    var lengths: Lengths = .initFill(0);
    for (tables) |table| {
        lengths.set(table, source_bytes / table.record_bytes_min() + unit_module.UnitLengths.base);
    }
    assert(lengths.get(.items) >= lengths.get(.enums));
    return lengths;
}

pub fn fit(buffers: *const Buffers, lengths: Lengths) bool {
    inline for (tables) |table| {
        if (@field(buffers, @tagName(table)).len < lengths.get(table)) return false;
    }
    return true;
}

/// Each table's first `counts` records.
pub fn slice(buffers: *const Buffers, counts: Lengths) Tables {
    var result: Tables = undefined;
    inline for (tables) |table| {
        const buffer = @field(buffers, @tagName(table));
        assert(counts.get(table) <= buffer.len);
        @field(result, @tagName(table)) = buffer[0..counts.get(table)];
    }
    return result;
}

/// Static storage for the tables of a source of up to `lengths`: a struct with an array field
/// per table.
pub fn Storage(comptime lengths: Lengths) type {
    var types: [tables.len]type = undefined;
    for (tables, &types) |table, *field_type| {
        field_type.* = [lengths.get(table)]table.Element();
    }
    return @Struct(.auto, null, std.meta.fieldNames(Table), &types, &@splat(.{}));
}

/// `storage`'s arrays, each cut to `lengths`.
pub fn buffers_of(storage: anytype, lengths: Lengths) Buffers {
    var result: Buffers = undefined;
    inline for (tables) |table| {
        const array = &@field(storage, @tagName(table));
        assert(lengths.get(table) <= array.len);
        @field(result, @tagName(table)) = array[0..lengths.get(table)];
    }
    return result;
}

comptime {
    for (tables) |table| {
        const Record = table.Element();
        assert(@typeInfo(Record).@"struct".layout == .@"extern");
        assert(@sizeOf(Record) % 4 == 0);
    }
}
