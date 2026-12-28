//! What a command runs with: the file system, its output streams and its arena.

const std = @import("std");

pub const Context = struct {
    io: std.Io,
    /// For a story's files and the link's memory, freed by the caller.
    arena: std.mem.Allocator,
    /// Where relative paths start.
    cwd: std.Io.Dir,
    /// What a command reports: the information list, the linked story's path.
    out: *std.Io.Writer,
    /// The diagnostics and the command's own errors.
    err: *std.Io.Writer,
};
