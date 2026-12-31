//! What the system that runs the server gives it (spec §11.5.10): folders to read, and time to
//! wait by. A process of its own has the whole disk and a clock that wakes it. Under
//! WebAssembly it has the folders the editor opened, and only wakes when a message comes.

const std = @import("std");
const assert = std.debug.assert;

pub const Host = struct {
    io: std.Io,
    /// The folders it may read, none in another but for the first that holds the rest.
    folders: []const Folder,
    /// Whether it can wait for a time. Without that, the client says when the story is quiet.
    keeps_time: bool,

    pub const Folder = struct {
        /// Absolute, without a `/` at its end; empty for the root.
        path: []const u8,
        dir: std.Io.Dir,
    };

    /// For a process that reads any path the system does.
    pub fn of_process(io: std.Io) Host {
        return .{ .io = io, .folders = &.{}, .keeps_time = true };
    }

    /// Where the absolute `path` is: under which folder, and its path there. Null for one that
    /// the server can't see.
    pub fn place_of(host: *const Host, path: []const u8) ?Place {
        assert(path.len > 0);
        if (host.folders.len == 0) return .{ .dir = .cwd(), .path = path };
        var found: ?Place = null;
        var longest: usize = 0;
        for (host.folders) |folder| {
            const rest = path_in(folder.path, path) orelse continue;
            if (found != null and folder.path.len <= longest) continue;
            longest = folder.path.len;
            found = .{ .dir = folder.dir, .path = rest };
        }
        return found;
    }
};

pub const Place = struct { dir: std.Io.Dir, path: []const u8 };

/// `path` in `folder`, `.` for the folder itself; null for one elsewhere.
fn path_in(folder: []const u8, path: []const u8) ?[]const u8 {
    assert(folder.len == 0 or folder[folder.len - 1] != '/');
    if (!std.mem.startsWith(u8, path, folder)) return null;
    const rest = path[folder.len..];
    if (rest.len == 0) return ".";
    if (rest[0] != '/') return null;
    return if (rest.len == 1) "." else rest[1..];
}

test "a path is looked for in the folder that is nearest to it" {
    const root: std.Io.Dir = .cwd();
    var other = root;
    // Never used: only told apart.
    other.handle = undefined;
    const folders = [_]Host.Folder{
        .{ .path = "/workspaces/fair", .dir = other },
        .{ .path = "", .dir = root },
    };
    const cases = [_]struct { []const u8, []const u8, ?[]const u8 }{
        .{ "/workspaces/fair/a.krt", "a.krt", "a.krt" },
        .{ "/workspaces/fair/", ".", "." },
        .{ "/workspaces/fair", ".", "." },
        .{ "/workspaces/fairs/a.krt", "workspaces/fairs/a.krt", null },
        .{ "/a.krt", "a.krt", null },
        .{ "/", ".", null },
    };
    for (cases) |case| {
        const path, const in_all, const in_first = case;
        const all: Host = .{ .io = std.testing.io, .folders = &folders, .keeps_time = false };
        try std.testing.expectEqualStrings(in_all, all.place_of(path).?.path);
        var first = all;
        first.folders = folders[0..1];
        const found = if (first.place_of(path)) |place| place.path else null;
        if (in_first) |expected| {
            try std.testing.expectEqualStrings(expected, found.?);
        } else try std.testing.expectEqual(null, found);
    }
    const process: Host = .of_process(std.testing.io);
    try std.testing.expectEqualStrings("/a/b.krt", process.place_of("/a/b.krt").?.path);
}
