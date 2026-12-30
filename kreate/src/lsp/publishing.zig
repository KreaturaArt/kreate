//! Sends the editor the diagnostics of an open story (spec §11.5.4–5): of a script right after
//! it changed, what is wrong with it alone, and of every file after a link. The editor shows
//! a file's list until the next one, so a list is sent only if it isn't empty or the last one
//! wasn't. Its memory is what is left of a request's.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const lsp = @import("lsp");
const limits = @import("limits.zig");
const open_story = @import("open_story.zig");
const Reports = @import("reports.zig").Reports;
const server_module = @import("server.zig");
const uri_module = @import("uri.zig");

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Entry = compiler.story_files.Entry;
const Link = open_story.Link;
const OpenStory = open_story.OpenStory;
const Server = server_module.Server;
const Sink = compiler.story_diagnostics.Sink;

pub const Error = server_module.Error || Allocator.Error;

/// Sends the lists after `link` of the open story at `index`, whose files are the editor's and
/// the disk's at this moment.
pub fn publish_link(server: *Server, index: u32, link: *const Link) Error!void {
    const story = &server.stories.stories[index];
    assert(link.entries.len > 0);
    var reports: Reports = try reports_of(server, index, link);
    try reports.add_sink(&link.imported.sink, null);
    if (link.worked()) try reports.add_notes(&link.linking.?.story.?);
    for (link.entries, 0..) |entry, position| {
        // It was linked with the disk's text, for want of the editor's.
        if (is_too_long(server, index, entry.path)) continue;
        const list = try reports.list_of(@intCast(position));
        // Without a link to go wrong, all there is comes from reading the files.
        try publish_file(server, index, entry.path, list, link.linking == null);
    }
    // Each turn but the last clears one.
    for (0..story.published.count() + 1) |_| {
        const path = story.published_without_file(link.entries) orelse return;
        try clear_file(server, story, path);
    }
    unreachable;
}

/// Sends the list of the script `entry` after it changed: what reading it found, in `own`,
/// and what the last link said of it. While reading it finds nothing, as before the change,
/// the next link has its news.
pub fn publish_script(server: *Server, index: u32, entry: Entry, own: *const Sink) Error!void {
    const story = &server.stories.stories[index];
    const had_own = if (story.published.get(entry.path)) |published| published.has_own else false;
    const has_own = own.total() > 0;
    if (!has_own and !had_own) return;
    const arena = server.request.allocator();
    var list: std.ArrayList(types.Diagnostic) = .empty;
    var reports: Reports = .{
        .arena = arena,
        .encoding = server.encoding,
        .entries = &.{entry},
        .uris = &.{try uri_of(server, index, entry.path)},
    };
    try reports.add_sink(own, entry.path);
    try list.appendSlice(arena, try reports.list_of(0));
    if (story.last) |link| if (link.linking != null) {
        var linked: Reports = try reports_of(server, index, link);
        try linked.add_sink(&link.imported.sink, entry.path);
        if (link.worked()) try linked.add_notes(&link.linking.?.story.?);
        for (link.entries, 0..) |file, position| {
            if (!std.mem.eql(u8, file.path, entry.path)) continue;
            try list.appendSlice(arena, try linked.list_of(@intCast(position)));
        }
    };
    try publish_file(server, index, entry.path, list.items, has_own);
}

/// Says of the open file at `path` that it is too long to be read.
pub fn publish_too_long(server: *Server, index: u32, path: []const u8) Error!void {
    const message = std.fmt.comptimePrint("a file is at most {d} bytes long", .{
        core.limits.file_bytes_max,
    });
    const start: types.Position = .{ .line = 0, .character = 0 };
    try publish_file(server, index, path, &.{.{
        .range = .{ .start = start, .end = start },
        .severity = .Error,
        .code = .{ .string = "limit" },
        .source = "kreate",
        .message = .{ .string = message },
    }}, true);
}

fn is_too_long(server: *const Server, index: u32, path: []const u8) bool {
    const slot = server.stories.slot_of(&server.documents, index, path) orelse return false;
    return server.documents.text_of(slot) == null;
}

/// Sends an empty list for every file that has one of a link's, as the story doesn't link any
/// more, or for every file, as it closes.
pub fn clear(server: *Server, index: u32, scope: enum { linked, all }) Error!void {
    const story = &server.stories.stories[index];
    const arena = server.request.allocator();
    var paths: std.ArrayList([]const u8) = .empty;
    var published = story.published.iterator();
    while (published.next()) |file| {
        if (scope == .linked and file.value_ptr.has_own) continue;
        try paths.append(arena, file.key_ptr.*);
    }
    for (paths.items) |path| try clear_file(server, story, path);
}

fn reports_of(server: *Server, index: u32, link: *const Link) Allocator.Error!Reports {
    const arena = server.request.allocator();
    const uris = try arena.alloc([]const u8, link.entries.len);
    for (uris, link.entries) |*uri, entry| uri.* = try uri_of(server, index, entry.path);
    return .{
        .arena = arena,
        .encoding = server.encoding,
        .entries = link.entries,
        .uris = uris,
    };
}

/// The URI of a story's file: the editor's own for one it has open.
pub fn uri_of(server: *Server, index: u32, path: []const u8) Allocator.Error![]const u8 {
    if (server.stories.slot_of(&server.documents, index, path)) |slot| {
        return server.documents.uris.get(slot);
    }
    const root = server.stories.stories[index].place.root;
    var writer: std.Io.Writer.Allocating = .init(server.request.allocator());
    uri_module.write(&writer.writer, root, path) catch return error.OutOfMemory;
    return writer.written();
}

fn publish_file(
    server: *Server,
    index: u32,
    path: []const u8,
    list: []const types.Diagnostic,
    has_own: bool,
) Error!void {
    const story = &server.stories.stories[index];
    const uri = try uri_of(server, index, path);
    if (story.published.get(path)) |last| {
        // The editor called the file something else when it opened or closed it.
        if (!std.mem.eql(u8, last.uri, uri)) try clear_file(server, story, path);
    }
    if (list.len == 0) {
        if (story.published.contains(path)) try clear_file(server, story, path);
        return;
    }
    // Noted first: a list that isn't noted would stay for ever.
    try story.note_published(path, uri, has_own);
    const slot = server.stories.slot_of(&server.documents, index, path);
    try server.notify("textDocument/publishDiagnostics", types.publish_diagnostics.Params, .{
        .uri = uri,
        .version = if (slot) |open| server.documents.documents[open].version else null,
        .diagnostics = list,
    });
}

fn clear_file(server: *Server, story: *OpenStory, path: []const u8) Error!void {
    const published = story.published.get(path) orelse unreachable;
    try server.notify("textDocument/publishDiagnostics", types.publish_diagnostics.Params, .{
        .uri = published.uri,
        .diagnostics = &.{},
    });
    story.forget_published(path);
}

comptime {
    // What a story's lists take is far below what a request's memory has.
    const diagnostic_bytes = 16 * compiler.story_diagnostics.message_bytes_max;
    const lists_bytes = compiler.story_diagnostics.diagnostics_max * diagnostic_bytes;
    assert(4 * lists_bytes <= limits.request_bytes_max);
}
