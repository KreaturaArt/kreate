//! `kreate lsp` over files in place of the process's streams (lsp.zig).

const std = @import("std");
const testing = std.testing;
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;
const lsp = @import("lsp.zig");

const story_mebibytes = 16;

/// Serves an editor that sends `bytes` and then no more; what the server said is in `out` and
/// `err`.
fn serve(bytes: []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !Status {
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.writeFile(testing.io, .{ .sub_path = "input", .data = bytes });
    var input = try folder.dir.openFile(testing.io, "input", .{});
    defer input.close(testing.io);
    const context = context_of(out, err);
    return lsp.serve(&context, input, .{ .story_mebibytes = story_mebibytes });
}

fn context_of(out: *std.Io.Writer, err: *std.Io.Writer) Context {
    return .{
        .io = testing.io,
        // The server allocates nothing: its memory is reserved at the start.
        .arena = testing.failing_allocator,
        .gpa = testing.failing_allocator,
        .cwd = std.Io.Dir.cwd(),
        .out = out,
        .err = err,
    };
}

fn message(comptime json: []const u8) []const u8 {
    return std.fmt.comptimePrint("Content-Length: {d}\r\n\r\n{s}", .{ json.len, json });
}

const initialize = message(
    \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
);
const shutdown = message(
    \\{"jsonrpc":"2.0","id":2,"method":"shutdown"}
);
const exit = message(
    \\{"jsonrpc":"2.0","method":"exit"}
);

test "a session ends well after shutdown and exit, and badly without" {
    const cases = [_]struct { []const u8, Status, []const u8 }{
        .{ initialize ++ shutdown ++ exit, .ok, "" },
        .{ initialize ++ exit, .failed, "" },
        .{ initialize, .failed, "kreate lsp: the editor is gone: EndOfStream\n" },
        .{ "", .failed, "kreate lsp: the editor is gone: EndOfStream\n" },
    };
    for (cases) |case| {
        const bytes, const expected, const said = case;
        var out_buffer: [1024]u8 = undefined;
        var err_buffer: [1024]u8 = undefined;
        var out: std.Io.Writer = .fixed(&out_buffer);
        var err: std.Io.Writer = .fixed(&err_buffer);
        try testing.expectEqual(expected, try serve(bytes, &out, &err));
        try testing.expectEqualStrings(said, err.buffered());
        const answered = std.mem.count(u8, out.buffered(), "Content-Length: ");
        try testing.expectEqual(std.mem.count(u8, bytes, "\"id\""), answered);
    }
}

test "a command line that isn't lsp's says how to use it" {
    const cases = [_][]const []const u8{
        &.{"--stdio"},
        &.{"--story-memory"},
        &.{ "--story-memory", "15" },
        &.{ "--story-memory", "much" },
        &.{ "--story-memory", "64", "." },
    };
    for (cases) |arguments| {
        var err_buffer: [256]u8 = undefined;
        var out: std.Io.Writer = .fixed(&.{});
        var err: std.Io.Writer = .fixed(&err_buffer);
        const context = context_of(&out, &err);
        try testing.expectEqual(.usage, lsp.serve_editor(&context, arguments));
        try testing.expectEqualStrings(
            \\usage: kreate lsp [--story-memory MIB]
            \\MIB is from 16 to 1048576, 1024 by default
            \\
        , err.buffered());
    }
}

/// An editor at the other end of a pipe, which has `cat` between its ends: std has no pipe
/// alone.
const Editor = struct {
    pipe: std.process.Child,
    out: std.Io.Writer.Allocating,
    err: std.Io.Writer.Allocating,
    context: Context,
    service: lsp.Service,
    turns_count: u32 = 0,

    /// More than the turns a test takes, each of 250 ms at most.
    const turns_max = 1000;

    fn init(editor: *Editor, ziggy: []const u8) !void {
        const io = testing.io;
        editor.* = .{
            .pipe = std.process.spawn(io, .{
                .argv = &.{"cat"},
                .stdin = .pipe,
                .stdout = .pipe,
            }) catch return error.SkipZigTest,
            .out = .init(testing.allocator),
            .err = .init(testing.allocator),
            .context = undefined,
            .service = undefined,
        };
        editor.context = context_of(&editor.out.writer, &editor.err.writer);
        const options: lsp.Options = .{ .story_mebibytes = story_mebibytes, .ziggy = ziggy };
        try editor.service.init(&editor.context, editor.pipe.stdout.?, options);
        try editor.send(
            \\{"id":1,"method":"initialize","params":{"capabilities":{}}}
        );
        try editor.expect("\"id\":1,\"result\":{");
    }

    fn deinit(editor: *Editor) void {
        editor.service.deinit();
        editor.pipe.kill(testing.io);
        editor.out.deinit();
        editor.err.deinit();
    }

    /// Sends a message, which is written without its version.
    fn send(editor: *Editor, json: []const u8) !void {
        var buffer: [4096]u8 = undefined;
        var writer = editor.pipe.stdin.?.writerStreaming(testing.io, &buffer);
        const version = "{\"jsonrpc\":\"2.0\",";
        const bytes = version.len + json.len - 1;
        const format = "Content-Length: {d}\r\n\r\n{s}{s}";
        try writer.interface.print(format, .{ bytes, version, json[1..] });
        try writer.interface.flush();
    }

    /// Goes on until the server has said `text`.
    fn expect(editor: *Editor, text: []const u8) !void {
        while (std.mem.indexOf(u8, editor.out.written(), text) == null) {
            editor.turns_count += 1;
            if (editor.turns_count == turns_max) {
                std.debug.print("the server only said\n{s}\n{s}\n", .{
                    editor.out.written(), editor.err.written(),
                });
                return error.NeverSaid;
            }
            try editor.service.take_turn();
        }
        editor.out.clearRetainingCapacity();
    }
};

const open_document =
    \\{"method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///nowhere/a.ziggy",
    \\"languageId":"ziggy","version":1,"text":".{.a=1,.b=2}"}}}
;
const format_document =
    \\{"id":2,"method":"textDocument/formatting","params":{"textDocument":
    \\{"uri":"file:///nowhere/a.ziggy"},"options":{"tabSize":4,"insertSpaces":true}}}
;

test "a ziggy that isn't there, or ends at once, is given up" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "no-such-ziggy", "no 'ziggy' on the PATH" },
        .{ "false", "'ziggy lsp' ends before it answers" },
    };
    for (cases) |case| {
        const program, const reason = case;
        var editor: Editor = undefined;
        try editor.init(program);
        defer editor.deinit();
        try editor.send(open_document);
        try editor.expect(reason);
        try editor.send(format_document);
        try editor.expect("\"id\":2,\"result\":null");
    }
}

test "ziggy's own server formats a file, and says what is wrong with it" {
    var probe = std.process.spawn(testing.io, .{
        .argv = &.{ "ziggy", "version" },
        .stdin = .ignore,
        .stdout = .ignore,
    }) catch return error.SkipZigTest;
    probe.kill(testing.io);
    var editor: Editor = undefined;
    try editor.init("ziggy");
    defer editor.deinit();
    try editor.send(open_document);
    try editor.send(format_document);
    // As `ziggy fmt` has it.
    try editor.expect("\"newText\":\".{ .a = 1, .b = 2 }\\n\"");
    try editor.send(
        \\{"method":"textDocument/didChange","params":{"textDocument":{
        \\"uri":"file:///nowhere/a.ziggy","version":2},"contentChanges":[{"text":".{ .a = }"}]}}
    );
    try editor.expect("\"source\":\"ziggy\"");
}
