//! Ziggy's own server at the limits (forwarding.zig). What it usually does is in the
//! transcripts of `test/lsp`.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const lsp = @import("lsp");
const forwarding = @import("forwarding.zig");
const limits = @import("limits.zig");
const Session = @import("test_session.zig").Session;

const Allocator = std.mem.Allocator;

/// A session in which Ziggy's server is ready.
fn start_ready(session: *Session) !void {
    try session.init();
    errdefer session.deinit();
    session.server.ziggy.state = .idle;
    try session.start();
    try open(session, "file:///nowhere/a.ziggy", "{}");
    try forwarding.started(&session.server);
    try say(session,
        \\{"id":1,"result":{"capabilities":{}}}
    );
    try testing.expectEqual(.ready, session.server.ziggy.state);
    session.server.ziggy.written(@intCast(session.server.ziggy.unwritten().len));
}

fn open(session: *Session, uri: []const u8, text: []const u8) !void {
    const message: struct {
        jsonrpc: []const u8 = "2.0",
        method: []const u8 = "textDocument/didOpen",
        params: struct { textDocument: lsp.types.TextDocument },
    } = .{ .params = .{ .textDocument = .{
        .uri = uri,
        .languageId = .{ .custom_value = "ziggy" },
        .version = 1,
        .text = text,
    } } };
    const json = try std.json.Stringify.valueAlloc(testing.allocator, message, .{});
    defer testing.allocator.free(json);
    try session.receive(json);
}

/// Has Ziggy's server send `json`.
fn say(session: *Session, json: []const u8) !void {
    const inbox = &session.server.ziggy.inbox;
    var writer: std.Io.Writer = .fixed(inbox.free_space());
    try lsp.writeJsonMessage(&writer, json);
    inbox.received(writer.end);
    try testing.expectEqual(.taken, try forwarding.take_next(&session.server));
    try testing.expectEqual(.none, try forwarding.take_next(&session.server));
}

fn ask_format(session: *Session, id: u32) !void {
    var buffer: [256]u8 = undefined;
    try session.receive(try std.fmt.bufPrint(&buffer, "{{\"jsonrpc\":\"2.0\",\"id\":{d}," ++
        "\"method\":\"textDocument/formatting\",\"params\":{{\"textDocument\":" ++
        "{{\"uri\":\"file:///nowhere/a.ziggy\"}},\"options\":" ++
        "{{\"tabSize\":4,\"insertSpaces\":true}}}}}}", .{id}));
}

test "a file waits until there is room for it whole" {
    var session: Session = undefined;
    try start_ready(&session);
    defer session.deinit();
    const text = try testing.allocator.alloc(u8, core.limits.file_bytes_max);
    defer testing.allocator.free(text);
    // Each is six bytes in JSON.
    @memset(text, 1);
    const ziggy = &session.server.ziggy;
    try open(&session, "file:///nowhere/b.ziggy", text);
    try open(&session, "file:///nowhere/c.ziggy", text);
    const waiting = ziggy.unwritten().len;
    try testing.expect(waiting > 2 * 6 * text.len);
    try open(&session, "file:///nowhere/d.ziggy", text);
    try testing.expectEqual(waiting, ziggy.unwritten().len);
    // A small one is sent, and what waits is sent before any more of a request.
    try ask_format(&session, 7);
    try testing.expectEqual(waiting, ziggy.unwritten().len);
    try forwarding.wrote(&session.server, @intCast(waiting));
    const rest = ziggy.unwritten();
    try testing.expect(rest.len > 6 * text.len);
    try testing.expect(std.mem.indexOf(u8, rest[rest.len - 200 ..], "formatting") != null);
}

test "one request more than may wait gets an empty answer" {
    var session: Session = undefined;
    try start_ready(&session);
    defer session.deinit();
    for (0..limits.ziggy_requests_max) |index| try ask_format(&session, @intCast(index + 10));
    try testing.expectEqual(0, session.out.written().len);
    try ask_format(&session, 9);
    try session.expect_sent("{\"jsonrpc\":\"2.0\",\"id\":9,\"result\":null}\n");
    session.out.clearRetainingCapacity();
    // What can't be read may be any answer.
    try say(&session, "[]");
    const answers = std.mem.count(u8, session.out.written(), "\"result\":null");
    try testing.expectEqual(limits.ziggy_requests_max, answers);
    try session.expect_log("kreate lsp: a message from ziggy lsp isn't read: UnexpectedToken\n");
}

test "a list that is too long is cut" {
    var session: Session = undefined;
    try start_ready(&session);
    defer session.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var list: std.ArrayList(u8) = .empty;
    try list.appendSlice(arena,
        \\{"method":"textDocument/publishDiagnostics","params":
        \\{"uri":"file:///nowhere/a.ziggy","diagnostics":[
    );
    const count = 1000;
    for (0..count) |index| {
        if (index > 0) try list.append(arena, ',');
        try list.print(arena, "{{\"range\":{{\"start\":{{\"line\":{d},\"character\":0}}," ++
            "\"end\":{{\"line\":{d},\"character\":1}}}},\"message\":\"wrong\"}}", .{
            index, index,
        });
    }
    try list.appendSlice(arena, "]}}");
    try say(&session, list.items);
    const kept = session.server.ziggy.lists.get(0).len;
    try testing.expect(kept > limits.ziggy_list_bytes_max / 4);
    try testing.expect(kept <= limits.ziggy_list_bytes_max);
    const sent = std.mem.count(u8, session.out.written(), "\"message\":\"wrong\"");
    try testing.expectEqual(count / 8, sent);
}

test "a stream without headers is broken" {
    var session: Session = undefined;
    try start_ready(&session);
    defer session.deinit();
    const inbox = &session.server.ziggy.inbox;
    const space = inbox.free_space()[0 .. limits.header_bytes_max + 1];
    @memset(space, 'a');
    inbox.received(space.len);
    try testing.expectEqual(.broken, try forwarding.take_next(&session.server));
    try forwarding.ended(&session.server);
    try testing.expectEqual(.wanted, session.server.ziggy.state);
}
