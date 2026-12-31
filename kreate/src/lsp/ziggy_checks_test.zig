//! What is kept of the errors of Ziggy's module (ziggy_checks.zig), over messages in memory.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const limits = @import("limits.zig");
const Session = @import("test_session.zig").Session;

const file_bytes_max = core.limits.file_bytes_max;

/// Opens a file in no story, and gives the memory of its message back.
fn open(session: *Session, uri: []const u8, language: []const u8, text: []const u8) !void {
    const json = try std.json.Stringify.valueAlloc(testing.allocator, .{
        .jsonrpc = "2.0",
        .method = "textDocument/didOpen",
        .params = .{ .textDocument = .{
            .uri = uri,
            .languageId = language,
            .version = 1,
            .text = text,
        } },
    }, .{});
    defer testing.allocator.free(json);
    try session.receive(json);
}

test "of more errors than there is room for, the first are kept" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    try text.writer.writeAll("$ = Many\n\nstruct Many {\n");
    for (0..1000) |index| try text.writer.print("    field_{d}: Missing,\n", .{index});
    try text.writer.writeAll("}\n");
    try open(&session, "file:///nowhere/many.ziggy-schema", "ziggy_schema", text.written());
    const list = session.server.checks.lists.get(0);
    try testing.expect(list.len <= limits.ziggy_list_bytes_max);
    // It is halved until it fits.
    try testing.expect(list.len > limits.ziggy_list_bytes_max / 4);
    const first = "[{\"range\":{\"start\":{\"line\":3,";
    try testing.expectStringStartsWith(list, first);
    try testing.expect(std.mem.find(u8, session.out.written(), first) != null);
}

test "a file that takes too much memory is said to, and loses its list" {
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const uri = "file:///nowhere/large.ziggy";
    try open(&session, uri, "ziggy", ".{ .a = }\n");
    try testing.expect(session.server.checks.lists.get(0).len > 0);
    const text = try testing.allocator.alloc(u8, file_bytes_max);
    defer testing.allocator.free(text);
    @memset(text, '[');
    session.out.clearRetainingCapacity();
    try open(&session, uri, "ziggy", text);
    try testing.expectEqual(0, session.server.checks.lists.get(0).len);
    const empty = "\"diagnostics\":[]";
    try testing.expect(std.mem.find(u8, session.out.written(), empty) != null);
    try session.expect_log("kreate lsp: '" ++ uri ++
        "' is too large to be checked with Ziggy's module\n");
}
