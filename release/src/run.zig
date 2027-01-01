//! What every part of the tool is given: memory, files, and a way to say why it stopped.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;

const file_bytes_max = 512 * 1024 * 1024;

pub const Refused = error{ Refused, OutOfMemory };

/// Everything one run needs. Its memory is the process's arena, which nothing gives back.
pub const Run = struct {
    arena: Allocator,
    io: Io,
    /// Why it ended with `error.Refused`.
    problem: []const u8 = "",

    pub fn refuse(run: *Run, comptime format: []const u8, arguments: anytype) Refused {
        assert(run.problem.len == 0);
        run.problem = try std.fmt.allocPrint(run.arena, format, arguments);
        return error.Refused;
    }

    pub fn print(
        run: *Run,
        comptime format: []const u8,
        arguments: anytype,
    ) error{OutOfMemory}![]const u8 {
        return std.fmt.allocPrint(run.arena, format, arguments);
    }

    pub fn read(run: *Run, folder: Io.Dir, path: []const u8) Refused![:0]const u8 {
        return folder.readFileAllocOptions(
            run.io,
            path,
            run.arena,
            .limited(file_bytes_max),
            .of(u8),
            0,
        ) catch |failure| run.refuse("can't read {s}: {t}", .{ path, failure });
    }

    pub fn write(run: *Run, folder: Io.Dir, path: []const u8, bytes: []const u8) Refused!void {
        folder.writeFile(run.io, .{ .sub_path = path, .data = bytes }) catch |failure| {
            return run.refuse("can't write {s}: {t}", .{ path, failure });
        };
    }

    /// Takes the fields that `T` has and leaves the rest.
    pub fn read_zon(run: *Run, comptime T: type, folder: Io.Dir, path: []const u8) Refused!T {
        const source = try run.read(folder, path);
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        return std.zon.parse.fromSlice(T, .{
            .gpa = run.arena,
            .arena = run.arena,
            .source = source,
            .diagnostics = &diagnostics,
            .ignore_unknown_fields = true,
        }) catch |failure| run.refuse("{s} isn't as it should be: {t}", .{ path, failure });
    }
};
