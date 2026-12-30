//! What the tests of the translation commands share: a folder on disk that a command runs in.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const cli = @import("root.zig");

/// A story in a temporary folder, and the command run on it.
pub const Folder = struct {
    temporary: testing.TmpDir,
    arena_state: std.heap.ArenaAllocator,

    pub fn init() Folder {
        return .{
            .temporary = testing.tmpDir(.{ .iterate = true }),
            .arena_state = .init(testing.allocator),
        };
    }

    pub fn deinit(folder: *Folder) void {
        folder.temporary.cleanup();
        folder.arena_state.deinit();
    }

    pub fn write(folder: *Folder, path: []const u8, bytes: []const u8) !void {
        assert(path.len > 0);
        const dir = folder.temporary.dir;
        if (std.fs.path.dirnamePosix(path)) |parent| try dir.createDirPath(testing.io, parent);
        try dir.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }

    pub fn read(folder: *Folder, path: []const u8) ![]const u8 {
        const arena = folder.arena_state.allocator();
        return folder.temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
    }

    const Ran = struct { status: cli.Status, out: []const u8, err: []const u8 };

    fn run_any(folder: *Folder, arguments: []const []const u8) Ran {
        assert(arguments.len > 0);
        const arena = folder.arena_state.allocator();
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        const context: cli.Context = .{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = folder.temporary.dir,
            .out = &out.writer,
            .err = &err.writer,
        };
        const status = cli.run(&context, arguments);
        return .{ .status = status, .out = out.written(), .err = err.written() };
    }

    /// What a run without a fault writes to its output.
    pub fn run(folder: *Folder, arguments: []const []const u8) ![]const u8 {
        const ran = folder.run_any(arguments);
        try testing.expectEqualStrings("", ran.err);
        try testing.expectEqual(.ok, ran.status);
        return ran.out;
    }

    pub fn expect_run(
        folder: *Folder,
        arguments: []const []const u8,
        status: cli.Status,
        out_expected: []const u8,
        err_expected: []const u8,
    ) !void {
        const ran = folder.run_any(arguments);
        try testing.expectEqualStrings(err_expected, ran.err);
        try testing.expectEqualStrings(out_expected, ran.out);
        try testing.expectEqual(status, ran.status);
    }
};
