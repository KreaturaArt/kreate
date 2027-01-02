//! What a command runs with: the file system, its output streams and its arena.

const std = @import("std");
const assert = std.debug.assert;

pub const Context = struct {
    io: std.Io,
    /// For a story's files and the link's memory, freed by the caller.
    arena: std.mem.Allocator,
    /// For a command that runs until it is stopped and frees as it goes.
    gpa: std.mem.Allocator,
    /// Where relative paths start.
    cwd: std.Io.Dir,
    /// What a command reports: the information list.
    out: *std.Io.Writer,
    /// The diagnostics and the command's own errors.
    err: *std.Io.Writer,
    /// What `kreate play` reads its lines from; null is an input that has ended.
    in: ?*std.Io.Reader = null,
    /// Whether `in` is a terminal, which shows what is typed.
    in_is_terminal: bool = false,
    /// The environment of the programs a command runs; null is kreate's own.
    environ_map: ?*const std.process.Environ.Map = null,
    /// Texts that an editor has open, which a story and its tests are read with in place of
    /// the disk's: by their paths as the story's are joined to the command's (story.zig).
    open_files: []const OpenFile = &.{},

    /// The open text of the file at `path`, if it has one.
    pub fn open_text(context: *const Context, path: []const u8) ?[]const u8 {
        assert(path.len > 0);
        for (context.open_files) |file| {
            if (std.mem.eql(u8, file.path, path)) return file.bytes;
        }
        return null;
    }
};

pub const OpenFile = struct { path: []const u8, bytes: []const u8 };
