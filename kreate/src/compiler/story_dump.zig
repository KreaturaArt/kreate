//! A story's link as text, for golden tests, so far: its tree (story_tree.zig), each folder
//! with its parent, each declaration with its scope and place, and the count of the merged
//! strings; and its references' resolutions (story_resolve.zig).

const std = @import("std");
const assert = std.debug.assert;
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");

const Writer = std.Io.Writer;

pub fn write_tree(
    imported: *const story_import.Imported,
    tree: *const story_tree.Tree,
    writer: *Writer,
) Writer.Error!void {
    assert(tree.folders.len >= 1);
    try writer.print("folders {d}\n", .{tree.folders.len});
    for (tree.folders, 0..) |folder, index| {
        try writer.print("  {d} {s}", .{ index, folder.path });
        if (folder.parent != story_tree.none) try writer.print(" in {d}", .{folder.parent});
        try writer.writeAll("\n");
    }
    try writer.print("declarations {d}\n", .{tree.declarations.len});
    for (tree.declarations, 0..) |declaration, index| {
        const name = tree.strings.get(declaration.name);
        try writer.print("  {d} {t} '{s}'", .{ index, declaration.kind, name });
        if (declaration.scope == story_tree.none) {
            try writer.print(" in folder {d}", .{declaration.folder});
        } else {
            try writer.print(" in {d}", .{declaration.scope});
        }
        const path = imported.listing.files[declaration.file].path;
        const place = declaration.place;
        try writer.print(" at {s}:{d}:{d}\n", .{ path, place.line, place.column });
    }
    try writer.print("data files {d}\n", .{tree.data_files.len});
    for (tree.data_files, 0..) |data_file, index| {
        const name = tree.strings.get(data_file.name);
        const path = imported.listing.files[data_file.document].path;
        try writer.print("  {d} '{s}' in folder {d} at {s}\n", .{
            index,
            name,
            data_file.folder,
            path,
        });
    }
    try writer.print("strings {d}\n", .{tree.strings.count()});
}

/// Each unit's references, under its path: where each stands, its form and path, and what it
/// found, with the fields after it.
pub fn write_resolutions(
    imported: *const story_import.Imported,
    tree: *const story_tree.Tree,
    resolved: *const story_resolve.Resolved,
    writer: *Writer,
) Writer.Error!void {
    assert(resolved.unit_reference_starts.len == imported.units.len + 1);
    try writer.print("references {d}\n", .{resolved.resolutions.len});
    for (0..imported.units.len) |unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        const file = imported.units[unit_index].file;
        try writer.print("  {s}\n", .{imported.listing.files[file].path});
        for (unit.references, 0..) |reference, local| {
            const position = unit.position(reference.position);
            const form = reference.form_of();
            try writer.print("    {d}:{d} {t} ", .{ position.line, position.column, form });
            if (form == .item or form == .parameter_type) try writer.writeAll(".");
            const names = unit.reference_names[reference.names_start..][0..reference.names_count];
            for (names, 0..) |name, index| {
                if (index > 0) try writer.writeAll(".");
                try writer.writeAll(unit.strings.get(name));
            }
            const resolution = resolved.resolution(@intCast(unit_index), @intCast(local));
            try write_resolution(tree, resolution, writer);
            if (resolution.kind != .unresolved and resolution.names_taken < names.len) {
                try writer.writeAll(", fields ");
                for (names[resolution.names_taken..], 0..) |name, index| {
                    if (index > 0) try writer.writeAll(".");
                    try writer.writeAll(unit.strings.get(name));
                }
            }
            try writer.writeAll("\n");
        }
    }
}

fn write_resolution(
    tree: *const story_tree.Tree,
    resolution: story_resolve.Resolution,
    writer: *Writer,
) Writer.Error!void {
    assert(resolution.kind == .unresolved or resolution.names_taken >= 1);
    switch (resolution.kind) {
        .unresolved => try writer.writeAll(" -> nothing"),
        .declaration => {
            const kind = tree.declarations[resolution.index].kind;
            try writer.print(" -> {t} {d}", .{ kind, resolution.index });
        },
        .folder => try writer.print(" -> folder {d}", .{resolution.index}),
        .data_file => try writer.print(" -> data file {d}", .{resolution.index}),
        .event => {
            const event: story_resolve.Event = @fromBackingInt(@intCast(resolution.index));
            try writer.print(" -> event {t}", .{event});
        },
    }
}
