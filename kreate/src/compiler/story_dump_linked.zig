//! The linked story as text (story_linked.zig), for golden tests and for people: each unit's
//! file and where its records start, the count of positions, the references, their targets
//! and the paths into data, each variable's and function's kind, then the structure tables
//! as a unit's dump writes them (unit_dump.zig), with the story's indices. The strings and
//! declarations are the tree's, which its own dump shows (story_dump.zig).

const std = @import("std");
const assert = std.debug.assert;
const unit_dump = @import("unit_dump.zig");
const unit_dump_tables = @import("unit_dump_tables.zig");
const story_linked = @import("story_linked.zig");
const story_tree = @import("story_tree.zig");
const kreate_data = @import("kreate_data");

const Linked = story_linked.Linked;
const Writer = std.Io.Writer;

pub fn write(linked: *const Linked, writer: *Writer) Writer.Error!void {
    assert(linked.strings.count() >= 1);
    const sizes = linked.sizes();
    try writer.print(
        "sizes: variables {d}, areas {d}, cues {d}, options {d}, streams {d}, data bytes {d}\n",
        .{
            sizes.variables,
            sizes.areas,
            sizes.cues,
            sizes.options,
            sizes.streams,
            sizes.data_bytes,
        },
    );
    try write_data(linked, writer);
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
    try writer.print("targets {d}\n", .{linked.targets.len});
    for (linked.targets, 0..) |target, index| {
        try writer.print("  {d} ", .{index});
        try linked.write_target(writer, target);
        try writer.writeAll("\n");
    }
    try writer.print("paths {d}\n", .{linked.paths.len});
    for (linked.paths, 0..) |path, index| {
        try writer.print("  {d} from ", .{index});
        try linked.write_target(writer, path.start);
        for (linked.path_steps[path.steps.start..][0..path.steps.count]) |step| {
            try writer.print(" .{s}", .{linked.strings.get(step)});
        }
        if (path.end.data_file != story_tree.none) {
            try writer.print(" ends in data file {d} at type {d}", .{
                path.end.data_file,
                path.end.type,
            });
            if (path.end.node != kreate_data.document.none) {
                try writer.print(", node {d}", .{path.end.node});
            }
        }
        try writer.writeAll("\n");
    }
    try write_kinds(linked, writer);
    try unit_dump_tables.write(linked, writer);
}

/// Each message's line ID, for a story with a lock file.
fn write_line_ids(linked: *const Linked, writer: *Writer) Writer.Error!void {
    if (linked.line_ids.len == 0) return;
    assert(linked.line_ids.len == linked.tables.messages.len);
    try writer.writeAll("line IDs\n");
    for (0..linked.line_ids.len) |message| {
        const id = linked.line_id(@intCast(message)) orelse continue;
        try writer.print("  message {d} {s}\n", .{ message, id.text() });
    }
}

/// Each typed parameter's declaration and type.
fn write_parameter_types(linked: *const Linked, writer: *Writer) Writer.Error!void {
    assert(linked.parameter_types.len == linked.tree.declarations.len);
    try writer.writeAll("parameter types\n");
    for (linked.parameter_types, 0..) |the_type, declaration| {
        const kind = the_type.kind_of();
        if (kind == .unknown) continue;
        try writer.print("  {d} {t}", .{ declaration, kind });
        if (kind == .set) try writer.print(" of {d}", .{the_type.enum_declaration});
        const range = the_type.range;
        if (!range.is_any()) try writer.print(" from {d} to {d}", .{ range.first, range.last });
        try writer.writeAll("\n");
    }
}

/// Each variable's and function's kind, the state's order, the start area and the languages.
fn write_kinds(linked: *const Linked, writer: *Writer) Writer.Error!void {
    assert(linked.start_area.len <= 1);
    try writer.print("variable kinds {d}\n", .{linked.variable_kinds.len});
    for (linked.variable_kinds, 0..) |kind, index| {
        try writer.print("  {d} {t}\n", .{ index, kind });
    }
    try writer.print("function kinds {d}\n", .{linked.function_kinds.len});
    for (linked.function_kinds, 0..) |kind, index| {
        try writer.print("  {d} {t}\n", .{ index, kind });
    }
    try write_parameter_types(linked, writer);
    try writer.print("state order {d}\n", .{linked.state_order.len});
    for (linked.state_order, 0..) |entry, index| {
        try writer.print("  {d} {t} {d}\n", .{ index, entry.kind_of(), entry.record });
    }
    if (linked.start()) |record| {
        try writer.print("start area {d}\n", .{record});
    } else {
        try writer.writeAll("start area none\n");
    }
    try write_line_ids(linked, writer);
    if (linked.languages.len == 0) return;
    try writer.writeAll("languages");
    for (linked.languages) |*code| try writer.print(" {s}", .{code.text()});
    try writer.writeAll("\n");
}

/// Each data file that read: its name, and its schema's types and document's nodes.
fn write_data(linked: *const Linked, writer: *Writer) Writer.Error!void {
    const tree = &linked.tree;
    const reads = linked.documents.reads;
    assert(reads.len == tree.data_files.len);
    try writer.print("data files {d}\n", .{reads.len});
    for (reads, tree.data_files, 0..) |slot, data_file, index| {
        const name = tree.strings.get(data_file.name);
        const read = slot orelse {
            try writer.print("  {d} \"{s}\" unread\n", .{ index, name });
            continue;
        };
        try writer.print("  {d} \"{s}\" schema types {d}, document nodes {d}\n", .{
            index,
            name,
            read.schema.types.len,
            read.document.nodes.len,
        });
    }
    if (linked.documents.tag_schema) |schema| {
        try writer.print("tag schema types {d}\n", .{schema.types.len});
    }
}
