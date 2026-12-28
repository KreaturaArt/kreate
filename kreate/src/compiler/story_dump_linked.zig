//! The linked story as text (story_linked.zig), for golden tests and for people: each unit's
//! file and where its records start, the count of positions, then the references and the
//! structure tables as a unit's dump writes them (unit_dump.zig), with the story's indices. The
//! strings and declarations are the tree's, which its own dump shows (story_dump.zig).

const std = @import("std");
const assert = std.debug.assert;
const unit_dump = @import("unit_dump.zig");
const unit_dump_tables = @import("unit_dump_tables.zig");
const story_linked = @import("story_linked.zig");

const Linked = story_linked.Linked;
const Writer = std.Io.Writer;

pub fn write(linked: *const Linked, writer: *Writer) Writer.Error!void {
    assert(linked.strings.count() >= 1);
    try writer.print("units {d}\n", .{linked.units.len});
    for (linked.units, 0..) |unit, index| {
        const folder = linked.tree.file_folders[unit.file];
        assert(folder < linked.tree.folders.len);
        try writer.print("  {d} file {d} positions {d}+{d} references {d}+{d}\n", .{
            index,
            unit.file,
            unit.positions.start,
            unit.positions.count,
            unit.references.start,
            unit.references.count,
        });
    }
    // The positions are the units', one after the other: their records say `at line:column`.
    try writer.print("positions {d}\n", .{linked.positions.len});
    try unit_dump.write_references(linked, writer);
    try unit_dump_tables.write(linked, writer);
}
