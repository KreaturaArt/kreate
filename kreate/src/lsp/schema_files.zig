//! The schema of an open document (spec §11.5.6), found as Ziggy's own server finds it:
//! `X.ziggy-schema` or `.X.ziggy-schema` beside `X.ziggy`, else a `.ziggy-schema` in its
//! folder or one above it. The editor's text of a schema that is open stands for the disk's.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = @import("limits.zig");
const Server = @import("server.zig").Server;
const uri_module = @import("uri.zig");

const Allocator = std.mem.Allocator;

/// The name of a schema for every document at and below its folder.
const folder_schema = ".ziggy-schema";
const suffix = "-schema";

pub const Schema = struct {
    path: []const u8,
    text: []const u8,
    /// The open file it is, if it is open.
    slot: ?u32,

    /// Its URI, the editor's own for one it has open.
    pub fn uri(
        schema: *const Schema,
        server: *const Server,
        arena: Allocator,
    ) error{OutOfMemory}![]const u8 {
        if (schema.slot) |slot| return server.documents.uris.get(slot);
        const folder, const name = parts_of(schema.path);
        var writer: std.Io.Writer.Allocating = .init(arena);
        uri_module.write(&writer.writer, folder, name) catch return error.OutOfMemory;
        return writer.written();
    }
};

/// The schema of the open document in `slot`, in `arena` or in the server; null for one that
/// has none, or that isn't on the disk.
pub fn find(server: *const Server, slot: u32, arena: Allocator) error{OutOfMemory}!?Schema {
    assert(server.documents.documents[slot].language == .document);
    const path = server.documents.path_of(slot) orelse return null;
    const folder, const name = parts_of(path);
    const join = std.mem.concat;
    const beside = [_][]const u8{
        try join(arena, u8, &.{ path, suffix }),
        try join(arena, u8, &.{ folder, ".", name, suffix }),
    };
    for (beside) |candidate| {
        if (try read(server, candidate, arena)) |schema| return schema;
    }
    var above = folder;
    for (0..core.limits.folder_depth_max + 1) |_| {
        const candidate = try join(arena, u8, &.{ above, folder_schema });
        if (try read(server, candidate, arena)) |schema| return schema;
        const end = std.mem.findScalarLast(u8, above[0 .. above.len - 1], '/') orelse return null;
        above = above[0 .. end + 1];
    }
    return null;
}

/// Whether `find` looks at `schema_path` for the document at `path`.
pub fn is_candidate(schema_path: []const u8, path: []const u8) bool {
    const schema_folder, const schema_name = parts_of(schema_path);
    const folder, const name = parts_of(path);
    if (std.mem.eql(u8, schema_name, folder_schema)) {
        return std.mem.startsWith(u8, folder, schema_folder);
    }
    if (!std.mem.eql(u8, schema_folder, folder)) return false;
    if (!std.mem.endsWith(u8, schema_name, suffix)) return false;
    const stem = schema_name[0 .. schema_name.len - suffix.len];
    if (std.mem.eql(u8, stem, name)) return true;
    return stem.len > 0 and stem[0] == '.' and std.mem.eql(u8, stem[1..], name);
}

/// The folder of an absolute path, with its `/`, and the name in it.
fn parts_of(path: []const u8) struct { []const u8, []const u8 } {
    const end = std.mem.findScalarLast(u8, path, '/') orelse return .{ "/", path };
    return .{ path[0 .. end + 1], path[end + 1 ..] };
}

/// The schema at `path`, or null if there is none that can be read.
fn read(server: *const Server, path: []const u8, arena: Allocator) error{OutOfMemory}!?Schema {
    const documents = &server.documents;
    for (documents.documents, 0..) |document, position| {
        const slot: u32 = @intCast(position);
        if (!document.is_open or document.language != .schema) continue;
        const open_path = documents.path_of(slot) orelse continue;
        if (!std.mem.eql(u8, open_path, path)) continue;
        const text = documents.text_of(slot) orelse return null;
        return .{ .path = path, .text = text, .slot = slot };
    }
    const host = &server.stories.host;
    const place = host.place_of(path) orelse return null;
    const limit: std.Io.Limit = .limited(core.limits.file_bytes_max);
    const text = place.dir.readFileAlloc(host.io, place.path, arena, limit) catch |failure| {
        return switch (failure) {
            error.OutOfMemory => error.OutOfMemory,
            // Mostly there is none. One that can't be read is the import's to tell of.
            else => null,
        };
    };
    return .{ .path = path, .text = text, .slot = null };
}

test "a document's schema is beside it or above it" {
    const cases = [_]struct { []const u8, []const u8, bool }{
        .{ "/a/b.ziggy-schema", "/a/b.ziggy", true },
        .{ "/a/.b.ziggy-schema", "/a/b.ziggy", true },
        .{ "/a/.ziggy-schema", "/a/b.ziggy", true },
        .{ "/a/.ziggy-schema", "/a/b/c.ziggy", true },
        .{ "/.ziggy-schema", "/a/b.ziggy", true },
        .{ "/a/b/.ziggy-schema", "/a/b.ziggy", false },
        .{ "/a/c.ziggy-schema", "/a/b.ziggy", false },
        .{ "/a/b.ziggy-schema", "/a/c/b.ziggy", false },
        .{ "/a/b.ziggy", "/a/b.ziggy", false },
    };
    for (cases) |case| {
        const schema_path, const path, const expected = case;
        try std.testing.expectEqual(expected, is_candidate(schema_path, path));
    }
    comptime assert(limits.uri_bytes_max > suffix.len);
}
