//! What kreate's server has to do with Ziggy's, `ziggy lsp` (ziggy.zig): it hands on the open
//! Ziggy files and the requests that need no story, and joins both servers' diagnostics
//! (spec §11.5.6). Whoever runs the process tells of it here: that it started or can't, what
//! it wrote, how much was written to it, and that it ended.
//!
//! A changed file waits here until Ziggy's server takes it, and a request until that server has
//! its file as it is. When that server ends, or was never there, what waits gets an empty
//! answer.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const lsp = @import("lsp");
const limits = @import("limits.zig");
const publishing = @import("publishing.zig");
const ranges = @import("ranges.zig");
const server_module = @import("server.zig");
const ziggy_module = @import("ziggy.zig");

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Id = lsp.JsonRPCMessage.ID;
const Method = ziggy_module.Method;
const Request = ziggy_module.Request;
const Server = server_module.Server;
const Value = std.json.Value;

pub const Error = server_module.Error;
const SendError = error{OutboxFull} || Allocator.Error;

const parse_options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
const stringify_options = server_module.stringify_options;
/// A message with an open file's text, but for the text and its URI.
const message_frame_bytes = 1024;
/// Ziggy's server cuts this off a file's URI without a look at it.
const scheme = "file://";

comptime {
    const text_bytes_max = core.limits.file_bytes_max + limits.uri_bytes_max;
    const bytes_max = 6 * text_bytes_max + message_frame_bytes;
    // Any file is sent once nothing else waits.
    assert(limits.ziggy_outbox_bytes >= limits.ziggy_outbox_spare_bytes + bytes_max);
}

/// Notes that the file in `slot` was opened, if it is Ziggy's.
pub fn opened(server: *Server, slot: u32) void {
    const ziggy = &server.ziggy;
    assert(ziggy.copies[slot] == .none and !ziggy.is_shown[slot]);
    if (server.documents.documents[slot].language == .script) return;
    if (server.documents.uris.get(slot).len < scheme.len) return;
    ziggy.copies[slot] = .unsent;
    ziggy.want();
}

/// Notes that the text of the open file in `slot` changed.
pub fn changed(server: *Server, slot: u32) Error!void {
    const ziggy = &server.ziggy;
    if (ziggy.copies[slot] == .none) return;
    if (ziggy.copies[slot] == .current) ziggy.copies[slot] = .stale;
    ziggy.want();
    // Their places were in the text before.
    try answer_null(server, .{ .unsent_of = slot });
    // A text that is too long is never sent, so nothing would replace the list.
    if (server.documents.text_of(slot) == null) ziggy.lists.remove(slot);
}

/// Notes that the open file in `slot` closes, which is still there.
pub fn closing(server: *Server, slot: u32) Error!void {
    const ziggy = &server.ziggy;
    const copy = ziggy.copies[slot];
    if (copy == .none) return;
    try answer_null(server, .{ .of = slot });
    if (copy != .unsent) {
        const uri = server.documents.uris.get(slot);
        const params: types.TextDocument.DidCloseParams = .{ .textDocument = .{ .uri = uri } };
        notify(server, "textDocument/didClose", @TypeOf(params), params, 0) catch {
            // It keeps a file more, until it is opened again.
            try server.say("ziggy lsp isn't told that '{s}' closed", .{uri});
        };
    }
    ziggy.copies[slot] = .none;
    if (ziggy.lists.get(slot).len > 0) {
        ziggy.lists.remove(slot);
        try server.publish(publishing.publish_again(server, slot));
    }
    assert(!ziggy.is_shown[slot]);
}

/// Hands a request of the editor's on to Ziggy's server; false when it gets no answer there,
/// so that the caller gives an empty one.
pub fn ask(
    server: *Server,
    id: Id,
    method: Method,
    uri: []const u8,
    position: types.Position,
) bool {
    const ziggy = &server.ziggy;
    const slot = server.documents.find(uri) orelse return false;
    if (ziggy.copies[slot] == .none) return false;
    if (ziggy.state == .idle or ziggy.state == .gone) return false;
    if (method == .@"textDocument/completion") {
        const text = server.documents.text_of(slot) orelse return false;
        const offset = ranges.offset_at(text, position, server.encoding);
        if (ziggy_module.is_in_map(text, offset)) return false;
    }
    return ziggy.add_request(.{
        .method = method,
        .slot = slot,
        .position = position,
        .number = null,
        .id = ziggy_module.EditorId.of(id) orelse return false,
    });
}

/// What Ziggy's server last said of the open file in `slot`, but for the errors on a line
/// where one of `own` starts: they are most likely the same.
pub fn list_beside(
    server: *Server,
    slot: u32,
    own: []const types.Diagnostic,
) Allocator.Error![]const types.Diagnostic {
    const json = server.ziggy.lists.get(slot);
    if (json.len == 0) return &.{};
    const arena = server.request.allocator();
    const List = []types.Diagnostic;
    const list = std.json.parseFromSliceLeaky(List, arena, json, parse_options) catch |failure| {
        switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            // `keep_list` wrote it.
            else => unreachable,
        }
    };
    var count: u32 = 0;
    for (list) |diagnostic| {
        if (is_error(&diagnostic) and has_error_at(own, diagnostic.range.start.line)) continue;
        list[count] = diagnostic;
        count += 1;
    }
    return list[0..count];
}

fn is_error(diagnostic: *const types.Diagnostic) bool {
    return (diagnostic.severity orelse .Error) == .Error;
}

fn has_error_at(list: []const types.Diagnostic, line: u32) bool {
    for (list) |diagnostic| {
        const range = diagnostic.range;
        // One of the file as a whole stands at its start (reports.zig).
        const is_of_file = std.meta.eql(range.start, range.end);
        if (!is_of_file and range.start.line == line and is_error(&diagnostic)) return true;
    }
    return false;
}

/// Takes the news that a process was started, which it was wanted to: greets it, in the
/// editor's name.
pub fn started(server: *Server) Error!void {
    server.ziggy.start();
    server.request.reset();
    // It takes the first encoding offered.
    const encodings = [_]types.Position.EncodingKind{switch (server.encoding) {
        .@"utf-8" => .@"utf-8",
        .@"utf-16" => .@"utf-16",
        .@"utf-32" => unreachable,
    }};
    const hover_formats = formats_of(server.takes_markdown);
    const completion_formats = formats_of(server.takes_markdown_items);
    const params: types.InitializeParams = .{
        .clientInfo = .{ .name = "kreate" },
        .capabilities = .{
            .general = .{ .positionEncodings = &encodings },
            .textDocument = .{
                .hover = .{ .contentFormat = hover_formats },
                .completion = .{ .completionItem = .{ .documentationFormat = completion_formats } },
            },
        },
    };
    // The first message of all has the room it needs.
    request_of(server, ziggy_module.initialize_number, "initialize", params) catch unreachable;
}

fn formats_of(takes_markdown: bool) []const types.MarkupKind {
    return if (takes_markdown) &.{.markdown} else &.{.plaintext};
}

/// Takes the news that no process can be started, as `reason` says.
pub fn missing(server: *Server, reason: []const u8) Error!void {
    assert(server.ziggy.state == .wanted);
    try give_up(server, reason);
}

/// Takes the news that the process ended. It is started again, but not for ever: v0.3.0 crashes
/// on some completions in a document that isn't well-formed yet, and may do so on a file.
pub fn ended(server: *Server) Error!void {
    const ziggy = &server.ziggy;
    assert(ziggy.is_running());
    server.request.reset();
    if (server.phase != .running) {
        ziggy.state = .gone;
        return;
    }
    if (ziggy.state == .starting) return give_up(server, "'ziggy lsp' ends before it answers");
    try answer_null(server, .all);
    if (ziggy.starts_count == limits.ziggy_starts_max) {
        ziggy.state = .idle;
        return server.say("'ziggy lsp' ended: the next change starts it again", .{});
    }
    ziggy.state = .wanted;
    try server.say("'ziggy lsp' ended, and is started again", .{});
}

/// Goes on without Ziggy's server, and says so once.
fn give_up(server: *Server, reason: []const u8) Error!void {
    const ziggy = &server.ziggy;
    assert(ziggy.state != .gone and reason.len > 0);
    ziggy.state = .gone;
    server.request.reset();
    try answer_null(server, .all);
    for (0..limits.documents_max) |position| {
        const slot: u32 = @intCast(position);
        if (ziggy.lists.get(slot).len == 0) continue;
        ziggy.lists.remove(slot);
        server.request.reset();
        try server.publish(publishing.publish_again(server, slot));
    }
    server.request.reset();
    var buffer: [512]u8 = undefined;
    const format = "{s}: Ziggy files get no formatting, no completion and fewer errors";
    const text = std.fmt.bufPrint(&buffer, format, .{reason}) catch reason;
    try server.say("{s}", .{text});
    try server.notify("window/showMessage", types.window.ShowMessageParams, .{
        .type = .Warning,
        .message = text,
    });
}

/// Says that `count` bytes more of what waits were written to the process.
pub fn wrote(server: *Server, count: u32) Error!void {
    server.ziggy.written(count);
    try pump(server);
}

/// Takes the next message of what came from the process. After `broken`, no more can be read
/// from it, so it is to be ended.
pub fn take_next(server: *Server) Error!enum { taken, none, broken } {
    assert(server.ziggy.is_running());
    switch (server.ziggy.inbox.next()) {
        .none => return .none,
        .no_header => return .broken,
        .too_long => |bytes| {
            server.request.reset();
            try server.say("a message of {d} bytes from ziggy lsp is too long", .{bytes});
            // It may be any of the answers.
            try answer_null(server, .all);
        },
        .message => |json| {
            server.request.reset();
            try take(server, json);
        },
    }
    try pump(server);
    return .taken;
}

/// A message of Ziggy's server. It asks its editor nothing (v0.3.0), so what has a method is
/// a notification.
const Message = struct {
    id: ?Id = null,
    method: ?[]const u8 = null,
    params: Value = .null,
    result: Value = .null,
};

fn take(server: *Server, json: []const u8) Error!void {
    const arena = server.request.allocator();
    const read = std.json.parseFromSliceLeaky(Message, arena, json, parse_options);
    const message = read catch |failure| {
        try server.say("a message from ziggy lsp isn't read: {t}", .{failure});
        // It may be any of the answers.
        return answer_null(server, .all);
    };
    if (message.method) |method| {
        const publish_method = "textDocument/publishDiagnostics";
        if (!std.mem.eql(u8, method, publish_method)) return;
        return keep_list(server, message.params) catch |failure| switch (failure) {
            error.WriteFailed => |write_failed| return write_failed,
            else => |other| server.say("ziggy lsp's errors aren't read: {t}", .{other}),
        };
    }
    const id = message.id orelse return;
    const number = if (id == .number) std.math.cast(u32, id.number) orelse return else return;
    if (number == ziggy_module.initialize_number) return greeted(server);
    // Its file may have closed since.
    const request = server.ziggy.take_request(number) orelse return;
    // An error leaves `result` out, and is as good as nothing found.
    try server.respond_value(request.id.get(), message.result);
}

fn greeted(server: *Server) Error!void {
    if (server.ziggy.state != .starting) return;
    server.ziggy.state = .ready;
    notify(server, "initialized", types.InitializedParams, .{}, 0) catch unreachable;
}

/// Keeps what Ziggy's server says of a file, and tells the editor if it is news.
fn keep_list(server: *Server, value: Value) !void {
    const ziggy = &server.ziggy;
    const arena = server.request.allocator();
    const Params = types.publish_diagnostics.Params;
    const params = try std.json.parseFromValueLeaky(Params, arena, value, parse_options);
    const slot = server.documents.find(params.uri) orelse return;
    if (ziggy.copies[slot] == .none) return;
    // The last said of a text that is too long now.
    if (server.documents.text_of(slot) == null) return;
    const list = try arena.dupe(types.Diagnostic, params.diagnostics);
    for (list) |*diagnostic| {
        if (diagnostic.source == null) diagnostic.source = "ziggy";
    }
    const json = try json_of(arena, list);
    if (std.mem.eql(u8, json, ziggy.lists.get(slot))) return;
    // Every file has room for a list at its longest.
    ziggy.lists.put(slot, json) catch unreachable;
    try server.publish(publishing.publish_again(server, slot));
}

/// The JSON of as many of `list` as there is room for, or nothing for an empty list.
fn json_of(arena: Allocator, list: []const types.Diagnostic) Allocator.Error![]const u8 {
    var count = list.len;
    // Each turn but the last halves it.
    for (0..@bitSizeOf(usize) + 1) |_| {
        if (count == 0) return "";
        const json = try std.json.Stringify.valueAlloc(arena, list[0..count], stringify_options);
        if (json.len <= limits.ziggy_list_bytes_max) return json;
        count /= 2;
    }
    unreachable;
}

/// Writes what waits for Ziggy's server, as far as there is room: first the files, then the
/// requests of those it has as they are. It takes the memory for requests.
pub fn pump(server: *Server) Error!void {
    const ziggy = &server.ziggy;
    if (ziggy.state != .ready or server.phase != .running) return;
    for (&ziggy.copies, 0..) |*copy, position| {
        if (copy.* != .unsent and copy.* != .stale) continue;
        server.request.reset();
        const slot: u32 = @intCast(position);
        const text = server.documents.text_of(slot) orelse continue;
        send_text(server, slot, text, copy.* == .unsent) catch |failure| switch (failure) {
            error.OutboxFull => return,
            error.OutOfMemory => unreachable,
        };
        copy.* = .current;
    }
    for (&ziggy.requests) |*place| {
        const request = if (place.*) |*waiting| waiting else continue;
        if (request.number != null) continue;
        server.request.reset();
        if (server.documents.text_of(request.slot) == null) {
            const id = request.id;
            place.* = null;
            try server.respond_value(id.get(), .null);
            continue;
        }
        if (ziggy.copies[request.slot] != .current) continue;
        send_request(server, request) catch |failure| switch (failure) {
            error.OutboxFull => return,
            error.OutOfMemory => unreachable,
        };
    }
}

fn send_text(server: *Server, slot: u32, text: []const u8, is_new: bool) SendError!void {
    const document = &server.documents.documents[slot];
    const uri = server.documents.uris.get(slot);
    const spare = limits.ziggy_outbox_spare_bytes;
    // Before the text is written as JSON, where a byte takes six at most: this is asked again
    // with each chunk that the process takes.
    const bytes_max = 6 * (text.len + uri.len) + message_frame_bytes;
    const waiting = server.ziggy.unwritten().len;
    if (limits.ziggy_outbox_bytes - waiting < spare + bytes_max) return error.OutboxFull;
    if (is_new) {
        const Params = types.TextDocument.DidOpenParams;
        return notify(server, "textDocument/didOpen", Params, .{ .textDocument = .{
            .uri = uri,
            .languageId = .{ .custom_value = switch (document.language) {
                .document => "ziggy",
                .schema => "ziggy_schema",
                .script => unreachable,
            } },
            .version = document.version,
            .text = text,
        } }, spare);
    }
    const Params = types.TextDocument.DidChangeParams;
    return notify(server, "textDocument/didChange", Params, .{
        .textDocument = .{ .uri = uri, .version = document.version },
        .contentChanges = &.{.{
            .text_document_content_change_whole_document = .{ .text = text },
        }},
    }, spare);
}

/// What each request for a place starts with.
const PlaceParams = struct {
    textDocument: types.TextDocument.Identifier,
    position: types.Position,
};

fn send_request(server: *Server, request: *Request) SendError!void {
    const number = server.ziggy.number_next;
    const document: types.TextDocument.Identifier = .{
        .uri = server.documents.uris.get(request.slot),
    };
    const position = request.position;
    switch (request.method) {
        .@"textDocument/formatting" => |method| {
            const params: types.document_formatting.Params = .{
                .textDocument = document,
                // It has one layout, but the protocol wants them.
                .options = .{ .tabSize = 4, .insertSpaces = true },
            };
            try request_of(server, number, @tagName(method), params);
        },
        .@"textDocument/completion",
        .@"textDocument/definition",
        .@"textDocument/hover",
        => |method| {
            const params: PlaceParams = .{ .textDocument = document, .position = position };
            try request_of(server, number, @tagName(method), params);
        },
    }
    request.number = number;
    server.ziggy.number_next += 1;
}

fn request_of(
    server: *Server,
    number: u32,
    method: []const u8,
    params: anytype,
) SendError!void {
    const ziggy = &server.ziggy;
    const arena = server.request.allocator();
    const id: Id = .{ .number = number };
    const Params = @TypeOf(params);
    var writer = ziggy.writer(0);
    const options = stringify_options;
    lsp.writeRequest(&writer, arena, id, method, Params, params, options) catch |failure| {
        return switch (failure) {
            error.WriteFailed => error.OutboxFull,
            error.OutOfMemory => error.OutOfMemory,
        };
    };
    ziggy.add(&writer);
}

fn notify(
    server: *Server,
    method: []const u8,
    comptime Params: type,
    params: Params,
    spare: u32,
) SendError!void {
    const ziggy = &server.ziggy;
    const arena = server.request.allocator();
    const options = stringify_options;
    var writer = ziggy.writer(spare);
    lsp.writeNotification(&writer, arena, method, Params, params, options) catch |failure| {
        return switch (failure) {
            error.WriteFailed => error.OutboxFull,
            error.OutOfMemory => error.OutOfMemory,
        };
    };
    ziggy.add(&writer);
}

const Which = union(enum) {
    all,
    /// Those of an open file, by its slot.
    of: u32,
    /// Those of an open file that Ziggy's server doesn't know of.
    unsent_of: u32,
};

/// Gives the requests that wait an empty answer. What comes for them later is passed over.
pub fn answer_null(server: *Server, which: Which) Error!void {
    for (&server.ziggy.requests) |*place| {
        const request = place.* orelse continue;
        const is_one = switch (which) {
            .all => true,
            .of => |slot| request.slot == slot,
            .unsent_of => |slot| request.slot == slot and request.number == null,
        };
        if (!is_one) continue;
        place.* = null;
        try server.respond_value(request.id.get(), .null);
    }
}
