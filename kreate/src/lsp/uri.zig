//! The URIs an editor names files by, and their paths. A path has `/` between its parts on
//! every system, as the URI does.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;

const scheme = "file://";

/// The absolute path of a file's URI, in `buffer`, which is at least as long as `uri`; null
/// for a URI of another kind, such as that of a text never saved.
pub fn path_of(uri: []const u8, buffer: []u8) ?[]const u8 {
    assert(buffer.len >= uri.len);
    if (!std.ascii.startsWithIgnoreCase(uri, scheme)) return null;
    var rest = uri[scheme.len..];
    const host = "localhost";
    if (std.ascii.startsWithIgnoreCase(rest, host)) rest = rest[host.len..];
    // A file of another machine.
    if (rest.len == 0 or rest[0] != '/') return null;
    if (std.mem.indexOfAny(u8, rest, "?#") != null) return null;
    var len: u32 = 0;
    var index: u32 = 0;
    while (index < rest.len) {
        var byte = rest[index];
        index += 1;
        if (byte == '%') {
            if (rest.len - index < 2) return null;
            // `parseInt` alone would take a sign.
            if (!std.ascii.isHex(rest[index])) return null;
            byte = std.fmt.parseInt(u8, rest[index..][0..2], 16) catch return null;
            index += 2;
        }
        if (byte == 0) return null;
        buffer[len] = byte;
        len += 1;
    }
    assert(len > 0 and len <= rest.len);
    const path = buffer[0..len];
    if (builtin.os.tag == .windows and has_drive(path)) return path[1..];
    return path;
}

/// Whether `path` is `/c:` or starts with `/c:/`, as the URI of a Windows path does.
fn has_drive(path: []const u8) bool {
    assert(path.len > 0 and path[0] == '/');
    if (path.len < 3 or path[2] != ':') return false;
    return std.ascii.isAlphabetic(path[1]) and (path.len == 3 or path[3] == '/');
}

/// Writes the URI of the file at `path` under the absolute path `root`.
pub fn write(writer: *std.Io.Writer, root: []const u8, path: []const u8) std.Io.Writer.Error!void {
    assert(root.len > 0 and path.len > 0);
    try writer.writeAll(scheme);
    if (root[0] != '/') try writer.writeByte('/');
    try write_encoded(writer, root);
    if (root[root.len - 1] != '/') try writer.writeByte('/');
    try write_encoded(writer, path);
}

fn write_encoded(writer: *std.Io.Writer, path: []const u8) std.Io.Writer.Error!void {
    for (path) |byte| switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '-', '.', '_', '~', '/' => try writer.writeByte(byte),
        else => try writer.print("%{X:0>2}", .{byte}),
    };
}

test "a file's URI gives its path, and no other URI does" {
    const cases = [_]struct { []const u8, ?[]const u8 }{
        .{ "file:///home/a/story.krt", "/home/a/story.krt" },
        .{ "file://localhost/a.krt", "/a.krt" },
        .{ "FILE:///a%20b/%C3%BC.krt", "/a b/ü.krt" },
        .{ "file:///a%2", null },
        .{ "file:///a%zz", null },
        .{ "file:///a%+1", null },
        .{ "file:///a%00", null },
        .{ "file:///a?b", null },
        .{ "file://server/a.krt", null },
        .{ "file://", null },
        .{ "untitled:Untitled-1", null },
        .{ "", null },
    };
    for (cases) |case| {
        const uri, const expected = case;
        var buffer: [64]u8 = undefined;
        const path = path_of(uri, &buffer);
        if (expected) |text| {
            try std.testing.expectEqualStrings(text, path.?);
        } else try std.testing.expectEqual(null, path);
    }
}

test "a path's URI gives the path again" {
    const cases = [_][3][]const u8{
        .{ "/home/a", "story.krt", "file:///home/a/story.krt" },
        .{ "/", "a b/ü#1.krt", "file:///a%20b/%C3%BC%231.krt" },
        .{ "c:/a", "b.krt", "file:///c%3A/a/b.krt" },
    };
    for (cases) |case| {
        const root, const path, const expected = case;
        var buffer: [64]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try write(&writer, root, path);
        try std.testing.expectEqualStrings(expected, writer.buffered());
        var path_buffer: [64]u8 = undefined;
        const found = path_of(expected, &path_buffer).?;
        try std.testing.expect(std.mem.endsWith(u8, found, path));
    }
}
