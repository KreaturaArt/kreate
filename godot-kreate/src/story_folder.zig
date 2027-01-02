//! The files of a story's folder in the project, `res://story`, each with its path in the story.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const compiler = @import("compiler");
const kreate = @import("kreate");
const variants = @import("variants.zig");

const DirAccess = godot.class.DirAccess;
const FileAccess = godot.class.FileAccess;
const PackedStringArray = godot.builtin.PackedStringArray;
const String = godot.builtin.String;

/// The folders of a story, at most.
const folders_max = compiler.story_walk.folders_max;

pub const Error = Allocator.Error || error{
    /// No file of a story is there.
    NotAStory,
    /// A file is there and can't be read.
    Unreadable,
    TooManyFolders,
};

/// The files of the story in the folder `root`, of `arena`, in no order.
pub fn read(arena: Allocator, root: []const u8) Error![]const kreate.File {
    assert(root.len > 0);
    var files: std.ArrayList(kreate.File) = .empty;
    // Each folder's path in the story, the root's empty, as they are found.
    var folders: std.ArrayList([]const u8) = .empty;
    try folders.append(arena, "");
    for (0..folders_max) |index| {
        if (index == folders.items.len) break;
        const folder = folders.items[index];
        const path = try join(arena, root, folder);
        var place = variants.string_of(path);
        defer place.deinit();
        var names = DirAccess.getFilesAt(place);
        defer names.deinit();
        for (0..@intCast(names.size())) |name_index| {
            const file = try join(arena, folder, try name_at(arena, &names, name_index));
            if (!is_story_file(file)) continue;
            const bytes = try read_file(arena, try join(arena, root, file));
            try files.append(arena, .{ .path = file, .bytes = bytes });
        }
        var children = DirAccess.getDirectoriesAt(place);
        defer children.deinit();
        for (0..@intCast(children.size())) |child_index| {
            const name = try name_at(arena, &children, child_index);
            const translations = folder.len == 0 and std.mem.eql(u8, name, "l10n");
            const in_them = std.mem.startsWith(u8, folder, "l10n");
            if (compiler.story_files.is_skipped(name) and !translations) continue;
            if (in_them and std.mem.eql(u8, name, "preview")) continue;
            try folders.append(arena, try join(arena, folder, name));
        }
    }
    if (folders.items.len > folders_max) return error.TooManyFolders;
    if (files.items.len == 0) return error.NotAStory;
    return files.items;
}

/// Whether the file at `path` is one of the story's or of its translations.
pub fn is_story_file(path: []const u8) bool {
    const files = compiler.story_files;
    return files.kind_of(path) != null or files.is_lock(path) or files.is_catalog(path) or
        files.is_overlay(path);
}

fn name_at(arena: Allocator, names: *const PackedStringArray, index: usize) Allocator.Error![]u8 {
    var name = names.get(@intCast(index));
    defer name.deinit();
    var bytes = name.toUtf8Buffer();
    defer bytes.deinit();
    return arena.dupe(u8, variants.slice_of(&bytes));
}

fn join(arena: Allocator, folder: []const u8, name: []const u8) Allocator.Error![]const u8 {
    if (folder.len == 0) return name;
    if (name.len == 0) return folder;
    return std.fmt.allocPrint(arena, "{s}/{s}", .{ folder, name });
}

fn read_file(arena: Allocator, path: []const u8) Error![]const u8 {
    var place = variants.string_of(path);
    defer place.deinit();
    var bytes = FileAccess.getFileAsBytes(place);
    defer bytes.deinit();
    if (FileAccess.getOpenError() != .ok) return error.Unreadable;
    return arena.dupe(u8, variants.slice_of(&bytes));
}
