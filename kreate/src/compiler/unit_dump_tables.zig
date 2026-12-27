//! The structure tables as text (unit_dump.zig): each table with its count, then one record a
//! line with its index. A record names its declaration by index and kind word (`decl 3`), or
//! `unnamed` when a syntax error left it none; a range is `start+count`; a code range is
//! written only once it holds code.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const Unit = unit_module.Unit;
const Writer = std.Io.Writer;

pub fn write(unit: *const Unit, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.items.len >= tables.enums.len or tables.enums.len > 0);
    try writer.print("variables {d}\n", .{tables.variables.len});
    for (tables.variables, 0..) |variable, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, variable.declaration);
        try write_code(writer, " value", variable.value);
        try writer.writeAll("\n");
    }
    try writer.print("enums {d}\n", .{tables.enums.len});
    for (tables.enums, 0..) |enumeration, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, enumeration.declaration);
        try write_range(writer, " items", enumeration.items);
        try writer.writeAll("\n");
    }
    try writer.print("items {d}\n", .{tables.items.len});
    for (tables.items, 0..) |item, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, item.declaration);
        try writer.print(" = {d}\n", .{item.value});
    }
}

/// `decl N "name"`, or `unnamed`.
fn write_declaration(
    unit: *const Unit,
    writer: *Writer,
    declaration: unit_module.DeclarationIndex,
) Writer.Error!void {
    if (declaration.is_none()) return writer.writeAll("unnamed");
    assert(declaration.to_int() < unit.declarations.len);
    const name = unit.strings.get(unit.declarations[declaration.to_int()].name);
    try writer.print("decl {d} \"{f}\"", .{ declaration.to_int(), std.zig.fmtString(name) });
}

fn write_range(writer: *Writer, label: []const u8, range: unit_tables.Range) Writer.Error!void {
    assert(label.len > 0);
    try writer.print("{s} {d}+{d}", .{ label, range.start, range.count });
}

fn write_code(
    writer: *Writer,
    label: []const u8,
    range: unit_tables.CodeRange,
) Writer.Error!void {
    assert(label.len > 0);
    if (range.is_empty()) return;
    try writer.print("{s} code {d}+{d}", .{ label, range.start, range.count });
}
