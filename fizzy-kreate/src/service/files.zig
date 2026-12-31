//! The files of the open stories as they are now, by their URIs: the editor's text of those it
//! has open, and the disk's of the others. The language server holds them already.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const wire = @import("wire.zig");

const Server = lsp_server.Server;
const stories_max = lsp_server.limits.stories_max;
const uri_bytes_max = lsp_server.limits.uri_bytes_max;

/// A file of a story, whose path from the story's folder is `path`. It holds until the server
/// takes its next message.
pub const File = struct { root: []const u8, path: []const u8, text: []const u8 };

/// Goes through the files of every open story.
pub const Files = struct {
    server: *Server,
    story: u32 = 0,
    position: u32 = 0,

    pub fn next(files: *Files) ?File {
        const stories = &files.server.stories;
        while (files.story < stories_max) : (files.story += 1) {
            if (stories.is_open[files.story]) {
                const entries = stories.files_of(&files.server.documents, files.story);
                if (files.position < entries.len) {
                    const entry = entries[files.position];
                    files.position += 1;
                    const root = stories.stories[files.story].place.root;
                    return .{ .root = root, .path = entry.path, .text = entry.bytes };
                }
            }
            files.position = 0;
        }
        return null;
    }
};

/// The text of the file of this URI, if it is open or a story's.
pub fn text_of(server: *Server, uri: []const u8) ?[]const u8 {
    if (server.documents.find(uri)) |slot| return server.documents.text_of(slot);
    var buffer: [uri_bytes_max]u8 = undefined;
    if (uri.len > buffer.len) return null;
    const path = lsp_server.uri.path_of(uri, &buffer) orelse return null;
    var files: Files = .{ .server = server };
    // The server goes through them itself for every link.
    while (files.next()) |file| {
        if (!std.mem.startsWith(u8, path, file.root)) continue;
        if (is_under(path[file.root.len..], file.path)) return file.text;
    }
    return null;
}

/// Whether `rest`, what stands after a folder in a path, names `path` in it.
fn is_under(rest: []const u8, path: []const u8) bool {
    assert(path.len > 0);
    const name = if (rest.len > 0 and rest[0] == '/') rest[1..] else rest;
    return std.mem.eql(u8, name, path);
}

/// Line `line` of `text`, from 0, or an empty one where there is none.
pub fn line_of(text: []const u8, line: u32) []const u8 {
    const start = wire.offset_of(text, .{ .line = line, .character = 0 }) orelse return "";
    const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
    return text[start..end];
}

test "a line of a text" {
    const text = "one\n\n  two";
    for ([_][]const u8{ "one", "", "  two", "" }, 0..) |expected, line| {
        try std.testing.expectEqualStrings(expected, line_of(text, @intCast(line)));
    }
    try std.testing.expect(is_under("/a/b.krt", "a/b.krt"));
    try std.testing.expect(is_under("b.krt", "b.krt"));
    try std.testing.expect(!is_under("/a/b.krt", "b.krt"));
}
