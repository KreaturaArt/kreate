//! The files of a story on disk (spec §3.1), for story_import.zig: a thin layer in front of
//! the import, so importing and linking never read a file system. A folder is walked with an
//! explicit stack; a script on its own brings the Ziggy files beside it.
//!
//! The walk skips what story_files.zig would drop (hidden files, `l10n/`, `tests/`, other
//! kinds) but for the lock file of line IDs. It lists one level deeper, one file more and one
//! byte more per file than the limits allow, so the import reports a story past a limit.
//! Folders deeper still are an error. Listing and reading are apart, so a watcher lists often
//! and reads rarely. All they return is allocated from `arena`, which the caller frees.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const story_files = @import("story_files.zig");

const Entry = story_files.Entry;
const Dir = std.Io.Dir;

/// How many folders a walk visits: a story holds at most as many files.
pub const folders_max = limits.files_per_story_max;
/// The most tests a listing holds, as many as `kreate test` runs.
pub const tests_max = 1024;

pub const Error = error{ FoldersTooDeep, TooManyFolders, NotAStory } ||
    std.mem.Allocator.Error || Dir.OpenError || Dir.StatFileError || Dir.ReadFileError ||
    Dir.Iterator.Error;

/// What tells one state of a file from another without reading it. A save by renaming keeps
/// neither the inode nor the times; a write in place within one tick of the file system's
/// clock may keep all but the size.
pub const Stamp = struct {
    size: u64,
    inode: std.Io.File.INode,
    modified: std.Io.Timestamp,
    changed: std.Io.Timestamp,
};

/// A story file that was found, not read: its path in the story and its stamp.
pub const Listed = struct {
    path: []const u8,
    stamp: Stamp,
};

/// The story at `path` under `directory`: a folder whose root holds `story.krt`, or a
/// script. Its entries' paths are in the story, so a single-file story's are file names.
pub fn walk(
    io: std.Io,
    arena: std.mem.Allocator,
    directory: Dir,
    path: []const u8,
) Error![]const Entry {
    const source: Source = try .open(io, directory, path);
    defer source.close(io);
    const listed = try source.list(io, arena);
    const entries = try arena.alloc(Entry, listed.len);
    for (entries, listed) |*entry, file| {
        entry.* = .{ .path = file.path, .bytes = try source.read(io, arena, file.path) };
    }
    return entries;
}

/// Where a story's files are: a story's folder, or a script and the folder it is in.
pub const Source = struct {
    folder: Dir,
    script: ?[]const u8,

    pub fn open(io: std.Io, directory: Dir, path: []const u8) Error!Source {
        assert(path.len > 0);
        const stat = try directory.statFile(io, path, .{});
        if (stat.kind == .directory) {
            const folder = try directory.openDir(io, path, .{ .iterate = true });
            return .{ .folder = folder, .script = null };
        }
        const name = std.fs.path.basenamePosix(path);
        if (story_files.kind_of(name) != .script) return error.NotAStory;
        const parent = std.fs.path.dirnamePosix(path) orelse ".";
        const folder = try directory.openDir(io, parent, .{ .iterate = true });
        return .{ .folder = folder, .script = name };
    }

    pub fn close(source: Source, io: std.Io) void {
        source.folder.close(io);
    }

    /// Every file of the story, at least one, in path order.
    pub fn list(source: Source, io: std.Io, arena: std.mem.Allocator) Error![]const Listed {
        var files = if (source.script) |name|
            try list_beside(io, arena, source.folder, name)
        else
            try list_folder(io, arena, source.folder);
        // A folder with other files alone is no story; one with scripts but no `story.krt`
        // is reported by the import.
        if (files.items.len == 0) return error.NotAStory;
        const lock = story_files.lock_path;
        if (stamp_of(io, source.folder, lock)) |stamp| {
            try files.append(arena, .{ .path = lock, .stamp = stamp });
        } else |failure| switch (failure) {
            error.FileNotFound, error.NotDir => {},
            else => return failure,
        }
        std.mem.sort(Listed, files.items, {}, path_less);
        return files.items;
    }

    /// The story's translations, in path order: its catalogs, `l10n/CODE.po`, and its
    /// languages' data files, `l10n/CODE/PATH.ziggy`. More than its languages may be there, but
    /// of each kind not more than a story has files.
    pub fn list_translations(
        source: Source,
        io: std.Io,
        arena: std.mem.Allocator,
    ) Error![]const Listed {
        const name = comptime std.fs.path.dirnamePosix(story_files.lock_path).?;
        var folder = source.folder.openDir(io, name, .{ .iterate = true }) catch |failure| {
            return switch (failure) {
                error.FileNotFound, error.NotDir => &.{},
                else => failure,
            };
        };
        defer folder.close(io);
        var files: std.ArrayList(Listed) = .empty;
        var iterator = folder.iterate();
        while (try iterator.next(io)) |child| {
            if (child.kind == .directory) continue;
            const path = try join(arena, name, child.name);
            if (!story_files.is_catalog(path)) continue;
            if (files.items.len == limits.files_per_story_max) break;
            const stamp = try stamp_of(io, folder, child.name);
            try files.append(arena, .{ .path = path, .stamp = stamp });
        }
        for ((try list_folder(io, arena, folder)).items) |*own| {
            const path = try join(arena, name, own.path);
            if (!story_files.is_overlay(path)) continue;
            try files.append(arena, .{ .path = path, .stamp = own.stamp });
        }
        std.mem.sort(Listed, files.items, {}, path_less);
        return files.items;
    }

    /// The story's tests, in path order: `tests/*.krtest` in its folder, or beside a script
    /// those whose names begin with the script's, as an editor has them (spec §11.6.7). At most
    /// `tests_max`: those past it are left out.
    pub fn list_tests(source: Source, io: std.Io, arena: std.mem.Allocator) Error![]const Listed {
        const name = "tests";
        var folder = source.folder.openDir(io, name, .{ .iterate = true }) catch |failure| {
            return switch (failure) {
                error.FileNotFound, error.NotDir => &.{},
                else => failure,
            };
        };
        defer folder.close(io);
        const stem = if (source.script) |script| std.fs.path.stem(script) else "";
        var files: std.ArrayList(Listed) = .empty;
        var iterator = folder.iterate();
        while (try iterator.next(io)) |child| {
            if (child.kind == .directory) continue;
            if (!std.mem.startsWith(u8, child.name, stem)) continue;
            const path = try join(arena, name, child.name);
            if (!story_files.is_test(path)) continue;
            if (files.items.len == tests_max) break;
            const stamp = try stamp_of(io, folder, child.name);
            try files.append(arena, .{ .path = path, .stamp = stamp });
        }
        std.mem.sort(Listed, files.items, {}, path_less);
        assert(files.items.len <= tests_max);
        return files.items;
    }

    /// The bytes of the file listed at `path`, at most one past the limit of its kind.
    pub fn read(
        source: Source,
        io: std.Io,
        arena: std.mem.Allocator,
        path: []const u8,
    ) Error![]const u8 {
        const bytes_max: u32 = if (story_files.is_lock(path))
            limits.lock_file_bytes_max
        else if (story_files.is_catalog(path))
            limits.catalog_file_bytes_max
        else
            limits.file_bytes_max;
        assert(bytes_max != limits.file_bytes_max or story_files.kind_of(path) != null or
            story_files.is_overlay(path) or story_files.is_test(path));
        const stat = try source.folder.statFile(io, path, .{});
        const length: usize = @intCast(@min(stat.size, bytes_max + 1));
        const buffer = try arena.alloc(u8, length);
        const bytes = try source.folder.readFile(io, path, buffer);
        assert(bytes.len <= length);
        return bytes;
    }
};

fn path_less(_: void, left: Listed, right: Listed) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}

/// Every story file under `root`, at most one past the limits.
fn list_folder(
    io: std.Io,
    arena: std.mem.Allocator,
    root: Dir,
) Error!std.ArrayList(Listed) {
    var files: std.ArrayList(Listed) = .empty;
    var pending: core.BoundedStack([]const u8, folders_max) = .{};
    pending.push("") catch unreachable;
    var folders_visited: u32 = 0;
    while (pending.pop()) |folder_path| {
        folders_visited += 1;
        if (folders_visited > folders_max) return error.TooManyFolders;
        const opened_path = if (folder_path.len == 0) "." else folder_path;
        var folder = try root.openDir(io, opened_path, .{ .iterate = true });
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
            if (files.items.len > limits.files_per_story_max) break;
            const stamp = try stamp_of(io, folder, child.name);
            try files.append(arena, .{ .path = child_path, .stamp = stamp });
        }
    }
    assert(files.items.len <= limits.files_per_story_max + 1);
    return files;
}

/// The script `name` in `folder` and the Ziggy files beside it; and the other scripts there
/// when a data file is, which story_files.zig reports (spec §3.1.1).
fn list_beside(
    io: std.Io,
    arena: std.mem.Allocator,
    folder: Dir,
    name: []const u8,
) Error!std.ArrayList(Listed) {
    var files: std.ArrayList(Listed) = .empty;
    var others: std.ArrayList([]const u8) = .empty;
    var data_files: u32 = 0;
    var iterator = folder.iterate();
    while (try iterator.next(io)) |child| {
        if (child.kind == .directory) continue;
        const kind = story_files.kind_of(child.name) orelse continue;
        if (files.items.len + others.items.len > limits.files_per_story_max) break;
        const child_name = try arena.dupe(u8, child.name);
        if (kind == .script and !std.mem.eql(u8, child_name, name)) {
            try others.append(arena, child_name);
            continue;
        }
        if (kind == .document and !story_files.is_tool_document(child_name)) data_files += 1;
        const stamp = try stamp_of(io, folder, child_name);
        try files.append(arena, .{ .path = child_name, .stamp = stamp });
    }
    if (data_files > 0) {
        for (others.items) |other| {
            const stamp = try stamp_of(io, folder, other);
            try files.append(arena, .{ .path = other, .stamp = stamp });
        }
    }
    assert(files.items.len >= 1 or data_files == 0);
    return files;
}

fn stamp_of(io: std.Io, folder: Dir, name: []const u8) Error!Stamp {
    assert(name.len > 0);
    const stat = try folder.statFile(io, name, .{});
    return .{
        .size = stat.size,
        .inode = stat.inode,
        .modified = stat.mtime,
        .changed = stat.ctime,
    };
}

fn join(arena: std.mem.Allocator, folder: []const u8, name: []const u8) ![]const u8 {
    assert(name.len > 0);
    if (folder.len == 0) return arena.dupe(u8, name);
    return std.mem.concat(arena, u8, &.{ folder, "/", name });
}
