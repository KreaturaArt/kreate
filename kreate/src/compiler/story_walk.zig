//! The files of a story on disk (spec §3.1), for story_import.zig: a thin layer in front of
//! the import, so importing and linking never read a file system. A folder is walked with an
//! explicit stack; a script on its own brings the Ziggy files beside it.
//!
//! The walk skips what story_files.zig would drop (hidden files, `l10n/`, `tests/`, other
//! kinds), and lists one level deeper, one file more and one byte more per file than the
//! limits allow, so the import reports a story past a limit. Folders deeper still are an
//! error. Everything it returns is allocated from `arena`, which the caller frees.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const story_files = @import("story_files.zig");

const Entry = story_files.Entry;
const Dir = std.Io.Dir;

/// How many folders a walk visits: a story holds at most as many files.
pub const folders_max = limits.files_per_story_max;

pub const Error = error{ FoldersTooDeep, TooManyFolders, NotAStory } ||
    std.mem.Allocator.Error || Dir.OpenError || Dir.StatFileError || Dir.ReadFileError ||
    Dir.Iterator.Error;

/// The story at `path` under `directory`: a folder whose root holds `story.krt`, or a
/// script. Its entries' paths are in the story, so a single-file story's are file names.
pub fn walk(
    io: std.Io,
    arena: std.mem.Allocator,
    directory: Dir,
    path: []const u8,
) Error![]const Entry {
    assert(path.len > 0);
    const stat = try directory.statFile(io, path, .{});
    if (stat.kind == .directory) {
        var folder = try directory.openDir(io, path, .{ .iterate = true });
        defer folder.close(io);
        const entries = try walk_folder(io, arena, folder);
        // A folder with other files alone is no story; one with scripts but no `story.krt`
        // is reported by the import.
        if (entries.len == 0) return error.NotAStory;
        return entries;
    }
    const name = std.fs.path.basenamePosix(path);
    if (story_files.kind_of(name) != .script) return error.NotAStory;
    const parent = std.fs.path.dirnamePosix(path) orelse ".";
    var folder = try directory.openDir(io, parent, .{ .iterate = true });
    defer folder.close(io);
    return walk_beside(io, arena, folder, name);
}

/// Every story file under `root`, at most one past the limits.
fn walk_folder(io: std.Io, arena: std.mem.Allocator, root: Dir) Error![]const Entry {
    var entries: std.ArrayList(Entry) = .empty;
    var pending: core.BoundedStack([]const u8, folders_max) = .{};
    pending.push("") catch unreachable;
    var folders_visited: u32 = 0;
    while (pending.pop()) |folder_path| {
        folders_visited += 1;
        if (folders_visited > folders_max) return error.TooManyFolders;
        var folder = if (folder_path.len == 0)
            try root.openDir(io, ".", .{ .iterate = true })
        else
            try root.openDir(io, folder_path, .{ .iterate = true });
        defer folder.close(io);
        var iterator = folder.iterate();
        while (try iterator.next(io)) |child| {
            if (story_files.is_skipped(child.name)) continue;
            const child_path = try join(arena, folder_path, child.name);
            if (child.kind == .directory) {
                if (story_files.depth_of(child_path) >= limits.folder_depth_max + 1) {
                    return error.FoldersTooDeep;
                }
                pending.push(child_path) catch return error.TooManyFolders;
                continue;
            }
            if (story_files.kind_of(child_path) == null) continue;
            if (entries.items.len > limits.files_per_story_max) break;
            try entries.append(arena, try read_entry(io, arena, folder, child.name, child_path));
        }
    }
    assert(entries.items.len <= limits.files_per_story_max + 1);
    return entries.items;
}

/// The script `name` in `folder` and the Ziggy files beside it; and the other scripts there
/// when a data file is, which story_files.zig reports (spec §3.1.1).
fn walk_beside(
    io: std.Io,
    arena: std.mem.Allocator,
    folder: Dir,
    name: []const u8,
) Error![]const Entry {
    var entries: std.ArrayList(Entry) = .empty;
    var others: std.ArrayList([]const u8) = .empty;
    var data_files: u32 = 0;
    var iterator = folder.iterate();
    while (try iterator.next(io)) |child| {
        if (child.kind == .directory) continue;
        const kind = story_files.kind_of(child.name) orelse continue;
        if (entries.items.len + others.items.len > limits.files_per_story_max) break;
        const child_name = try arena.dupe(u8, child.name);
        if (kind == .script and !std.mem.eql(u8, child_name, name)) {
            try others.append(arena, child_name);
            continue;
        }
        if (kind == .document and !story_files.is_tool_document(child_name)) data_files += 1;
        try entries.append(arena, try read_entry(io, arena, folder, child_name, child_name));
    }
    if (data_files > 0) {
        for (others.items) |other| {
            try entries.append(arena, try read_entry(io, arena, folder, other, other));
        }
    }
    assert(entries.items.len >= 1 or data_files == 0);
    return entries.items;
}

fn join(arena: std.mem.Allocator, folder: []const u8, name: []const u8) ![]const u8 {
    assert(name.len > 0);
    if (folder.len == 0) return arena.dupe(u8, name);
    return std.mem.concat(arena, u8, &.{ folder, "/", name });
}

/// The file `name` in `folder`, at most one byte past a story file's limit.
fn read_entry(
    io: std.Io,
    arena: std.mem.Allocator,
    folder: Dir,
    name: []const u8,
    path: []const u8,
) Error!Entry {
    assert(story_files.kind_of(path) != null);
    const stat = try folder.statFile(io, name, .{});
    const length: usize = @intCast(@min(stat.size, limits.file_bytes_max + 1));
    const buffer = try arena.alloc(u8, length);
    const bytes = try folder.readFile(io, name, buffer);
    assert(bytes.len <= length);
    return .{ .path = path, .bytes = bytes };
}
