//! The folder with the files of a release, each under the name that it is downloaded by, and
//! their checksums.

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const Run = @import("run.zig").Run;

const Sha256 = std.crypto.hash.sha2.Sha256;

const files_max = 64;

pub const File = struct { name: []const u8, sha256: []const u8 };

pub const Output = struct {
    run: *Run,
    folder: Io.Dir,
    /// `OWNER/NAME` on GitHub, whose release has the files.
    repository: []const u8,
    version: []const u8,
    day: []const u8,
    files: std.ArrayList(File) = .empty,

    pub fn add(output: *Output, name: []const u8, bytes: []const u8) !void {
        assert(name.len > 0);
        assert(output.files.items.len < files_max);
        for (output.files.items) |file| {
            if (!std.mem.eql(u8, file.name, name)) continue;
            return output.run.refuse("two files are called {s}", .{name});
        }
        try output.run.write(output.folder, name, bytes);
        var digest: [Sha256.digest_length]u8 = undefined;
        Sha256.hash(bytes, &digest, .{});
        try output.files.append(output.run.arena, .{
            .name = name,
            .sha256 = try output.run.print("{x}", .{&digest}),
        });
    }

    pub fn checksum_of_last(output: *const Output) []const u8 {
        return output.files.getLast().sha256;
    }

    pub fn url_of(output: *const Output, name: []const u8) ![]const u8 {
        return output.run.print("https://github.com/{s}/releases/download/v{s}/{s}", .{
            output.repository, output.version, name,
        });
    }

    /// As `sha256sum --check` reads them.
    pub fn checksums(output: *const Output) ![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        for (output.files.items) |file| {
            try text.print(output.run.arena, "{s}  {s}\n", .{ file.sha256, file.name });
        }
        return text.items;
    }
};
