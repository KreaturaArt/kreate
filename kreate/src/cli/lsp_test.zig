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
    return lsp.serve(&context, input, story_mebibytes);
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
