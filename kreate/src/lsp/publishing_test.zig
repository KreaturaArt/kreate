//! Lists of diagnostics at their limits (publishing.zig). What they usually say is in the
//! transcripts of `test/lsp`.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const lsp = @import("lsp");
const Session = @import("test_session.zig").Session;

const Allocator = std.mem.Allocator;
const Params = lsp.types.publish_diagnostics.Params;

/// Opens the story `story.krt` of `folder` with `text`, and returns what the server said of it
/// at once, or null.
fn said_of(session: *Session, arena: Allocator, folder: std.Io.Dir, text: []const u8) !?Params {
    try folder.writeFile(testing.io, .{ .sub_path = "story.krt", .data = "var a = 1\n" });
    const path = try folder.realPathFileAlloc(testing.io, "story.krt", arena);
    const open: struct {
        jsonrpc: []const u8 = "2.0",
        method: []const u8 = "textDocument/didOpen",
        params: struct { textDocument: lsp.types.TextDocument },
    } = .{ .params = .{ .textDocument = .{
        .uri = try std.fmt.allocPrint(arena, "file://{s}", .{path}),
        .languageId = .{ .custom_value = "kreate" },
        .version = 1,
        .text = text,
    } } };
    try session.receive(try std.json.Stringify.valueAlloc(arena, open, .{}));
    return last_said(session, arena);
}

/// The last list the server sent since this was asked, or null.
fn last_said(session: *Session, arena: Allocator) !?Params {
    var reader: std.Io.Reader = .fixed(session.out.written());
    var last: ?Params = null;
    // Every message takes some bytes.
    for (0..session.out.written().len + 1) |_| {
        if (reader.bufferedLen() == 0) break;
        const message = try lsp.readJsonMessage(&reader, arena);
        const Notification = struct { method: []const u8, params: Params };
        const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
        const sent = try std.json.parseFromSliceLeaky(Notification, arena, message, options);
        try testing.expectEqualStrings("textDocument/publishDiagnostics", sent.method);
        last = sent.params;
    } else unreachable;
    session.out.clearRetainingCapacity();
    return last;
}

test "a file's errors past the limit are counted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const errors_max = core.limits.errors_per_file_max;
    const lines: [errors_max + 10][]const u8 = @splat("var = 1\n");
    const text = try std.mem.concat(arena, u8, &lines);
    const said = (try said_of(&session, arena, folder.dir, text)).?;
    try testing.expectEqual(errors_max + 1, said.diagnostics.len);
    const last_kept = said.diagnostics[errors_max - 1];
    try testing.expectEqualStrings("expected a name", last_kept.message.string);
    const last = said.diagnostics[errors_max];
    try testing.expectEqualStrings("and 10 more errors", last.message.string);
    try testing.expectEqual(0, last.range.start.line);
    try session.wait(200);
    const linked = (try last_said(&session, arena)).?;
    try testing.expectEqual(errors_max + 1, linked.diagnostics.len);
    try session.expect_log("");
}

test "a file that is too long says so, and keeps saying it after a link" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const text = try arena.alloc(u8, core.limits.file_bytes_max + 1);
    @memset(text, '\n');
    const said = (try said_of(&session, arena, folder.dir, text)).?;
    try testing.expectEqual(1, said.diagnostics.len);
    const start = "a file is at most ";
    try testing.expectStringStartsWith(said.diagnostics[0].message.string, start);
    try session.wait(200);
    try testing.expectEqual(null, try last_said(&session, arena));
}
