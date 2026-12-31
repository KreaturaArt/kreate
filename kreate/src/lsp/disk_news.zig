//! What the editor says of files that changed on the disk (spec §11.5.3): an editor watches its
//! folders anyway, and where the server can't, as under WebAssembly, no one else does. It says
//! no more than an event of the system's does: the files are read again to see what changed.

const std = @import("std");
const assert = std.debug.assert;
const lsp = @import("lsp");
const limits = @import("limits.zig");
const schema_files = @import("schema_files.zig");
const server_module = @import("server.zig");
const uri_module = @import("uri.zig");

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Event = types.workspace.FileSystemWatcher.Event;
const Server = server_module.Server;
const Timestamp = std.Io.Timestamp;

const method = "workspace/didChangeWatchedFiles";
/// The files that a story reads, and the schemas above it.
const pattern = "**/*.{krt,kreate,ziggy,ziggy-schema}";

/// Asks the editor to tell of the files, which only one that can be asked does.
pub fn register(server: *Server) server_module.Error!void {
    assert(server.phase == .running);
    if (!server.tells_disk_news) return;
    const arena = server.request.allocator();
    const options = options_of(arena) catch return server.say("no memory for '{s}'", .{method});
    try server.ask("client/registerCapability", types.Registration.Params, .{
        .registrations = &.{.{ .id = "disk", .method = method, .registerOptions = options }},
    });
}

/// `{"watchers":[{"globPattern":"…"}]}`.
fn options_of(arena: Allocator) Allocator.Error!std.json.Value {
    var watcher: std.json.ObjectMap = .empty;
    try watcher.put(arena, "globPattern", .{ .string = pattern });
    var watchers: std.json.Array = .init(arena);
    try watchers.append(.{ .object = watcher });
    var options: std.json.ObjectMap = .empty;
    try options.put(arena, "watchers", .{ .array = watchers });
    return .{ .object = options };
}

/// Has the files looked at that the editor says were made, changed or deleted.
pub fn take(server: *Server, changes: []const Event, now: Timestamp) void {
    // To look at everything takes no longer than to find out what to look at.
    if (changes.len > limits.watched_files_max) return take_all(server, now);
    for (changes) |change| {
        var buffer: [limits.uri_bytes_max]u8 = undefined;
        if (change.uri.len > buffer.len) continue;
        take_file(server, uri_module.path_of(change.uri, &buffer) orelse continue, now);
    }
}

fn take_file(server: *Server, path: []const u8, now: Timestamp) void {
    assert(path.len > 0);
    const stories = &server.stories;
    for (&stories.stories, stories.is_open) |*story, is_open| {
        if (!is_open) continue;
        if (std.mem.startsWith(u8, path, story.place.root)) story.look_again(now);
    }
    for (0..limits.documents_max) |position| {
        const slot: u32 = @intCast(position);
        const document = server.documents.documents[slot];
        if (!document.is_open or document.language != .document) continue;
        const document_path = server.documents.path_of(slot) orelse continue;
        if (schema_files.is_candidate(path, document_path)) server.checks.is_marked[slot] = true;
    }
}

fn take_all(server: *Server, now: Timestamp) void {
    const stories = &server.stories;
    for (&stories.stories, stories.is_open) |*story, is_open| {
        if (is_open) story.look_again(now);
    }
    for (server.documents.documents, &server.checks.is_marked) |document, *is_marked| {
        if (document.is_open and document.language == .document) is_marked.* = true;
    }
}
