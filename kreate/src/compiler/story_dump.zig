//! A story's link as text, for golden tests: its tree (story_tree.zig) so far. Each folder
//! with its parent, each declaration with its scope and place, and the count of the merged
//! strings.

const std = @import("std");
const assert = std.debug.assert;
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");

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
