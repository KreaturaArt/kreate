//! A unit as text, for golden tests and for people: its scalars, then each section, one
//! entry per line with its index. Strings are written escaped and quoted, as Zig writes them,
//! and positions as `line:column @offset`. Each later step of M2 adds its sections here.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const Unit = unit_module.Unit;
const unit_dump_tables = @import("unit_dump_tables.zig");

pub fn write(unit: *const Unit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(unit.strings.count() >= 1);
    assert(unit.path.to_int() < unit.strings.count());
    try writer.print("unit \"{f}\"\n", .{std.zig.fmtString(unit.path_text())});
    try writer.print("source {d} bytes, hash 0x{x:0>16}\n", .{
        unit.source_bytes,
        unit.source_hash,
    });
    try write_strings(unit, writer);
    try write_positions(unit, writer);
    try write_diagnostics(unit, writer);
    try write_declarations(unit, writer);
    try write_references(unit, writer);
    try unit_dump_tables.write(unit, writer);
}

fn write_strings(unit: *const Unit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const count = unit.strings.count();
    assert(count >= 1);
    try writer.print("strings {d}\n", .{count});
    for (0..count) |index| {
        const text = unit.strings.get(@fromBackingInt(@intCast(index)));
        try writer.print("  {d} \"{f}\"\n", .{ index, std.zig.fmtString(text) });
    }
}

fn write_positions(unit: *const Unit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(unit.positions.len <= std.math.maxInt(u32));
    try writer.print("positions {d}\n", .{unit.positions.len});
    for (unit.positions, 0..) |position, index| {
        assert(position.fits(unit.source_bytes));
        try writer.print("  {d} {d}:{d} @{d}\n", .{
            index,
            position.line,
            position.column,
            position.offset,
        });
    }
}

fn write_diagnostics(unit: *const Unit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(unit.diagnostics.len <= unit_module.diagnostics_max);
    try writer.print("diagnostics {d}, {d} dropped\n", .{
        unit.diagnostics.len,
        unit.diagnostics_dropped,
    });
    for (unit.diagnostics, 0..) |diagnostic, index| {
        const message = unit.strings.get(diagnostic.message);
        try writer.print("  {d} {t} ", .{ index, diagnostic.code_of() });
        if (diagnostic.position.is_none()) {
            try writer.writeAll("file");
        } else {
            try writer.print("position {d}", .{diagnostic.position.to_int()});
        }
        try writer.print(" \"{f}\"\n", .{std.zig.fmtString(message)});
    }
}

/// One line each: kind, name, scope (`folder`, or the declaration's index), a parameter's type
/// if a word names it, and place.
fn write_declarations(unit: *const Unit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    try writer.print("declarations {d}\n", .{unit.declarations.len});
    for (unit.declarations, 0..) |declaration, index| {
        const name = unit.strings.get(declaration.name);
        try writer.print("  {d} {t} \"{f}\" in ", .{
            index,
            declaration.kind_of(),
            std.zig.fmtString(name),
        });
        if (declaration.scope.is_none()) {
            try writer.writeAll("folder");
        } else {
            assert(declaration.scope.to_int() < index);
            try writer.print("{d}", .{declaration.scope.to_int()});
        }
        if (declaration.word_of() != .none) try writer.print(", {t}", .{declaration.word_of()});
        const range = declaration.range;
        if (!range.is_any()) try writer.print("({d}, {d})", .{ range.first, range.last });
        const position = unit.position(declaration.position);
        try writer.print(" at {d}:{d}\n", .{ position.line, position.column });
    }
}

/// One line each: form, path, scope, detail when its form has one, and place.
/// A unit's references, or the linked story's (story_dump_linked.zig).
pub fn write_references(unit: anytype, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(unit.references.len <= std.math.maxInt(u32));
    try writer.print("references {d}\n", .{unit.references.len});
    for (unit.references, 0..) |reference, index| {
        try writer.print("  {d} {t} ", .{ index, reference.form_of() });
        const names = unit.reference_names[reference.names_start..][0..reference.names_count];
        assert(names.len >= 1);
        for (names, 0..) |name, position| {
            if (position > 0) try writer.writeAll(".");
            try writer.print("\"{f}\"", .{std.zig.fmtString(unit.strings.get(name))});
        }
        if (reference.scope.is_none()) {
            try writer.writeAll(" from folder");
        } else {
            try writer.print(" from {d}", .{reference.scope.to_int()});
        }
        switch (reference.form_of()) {
            .value => if (reference.detail == 1) try writer.writeAll(", quoted"),
            .call, .use, .branch_use => try writer.print(", {d} arguments", .{reference.detail}),
            .item => if (reference.detail > 0) {
                try writer.print(", argument {d}", .{reference.detail - 1});
            },
            .parameter_type => try writer.print(", of {d}", .{reference.detail}),
            .setting => try writer.print(", of {d}", .{reference.detail}),
            else => assert(reference.detail == 0),
        }
        const position = unit.position(reference.position);
        try writer.print(" at {d}:{d}\n", .{ position.line, position.column });
    }
}
