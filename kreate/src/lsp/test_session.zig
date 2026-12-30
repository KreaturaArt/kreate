//! A server for the tests, with an editor that sends and reads its messages in memory.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const lsp = @import("lsp");
const Budget = @import("budget.zig").Budget;
const Server = @import("server.zig").Server;

const alignment = std.mem.Alignment.fromByteUnits(compiler.memory_carver.alignment_max);

/// A server with its memory, and what it wrote. Its memory comes from the system's pages
/// without being filled, as the command's does: most of it is never touched.
pub const Session = struct {
    shared: []align(compiler.memory_carver.alignment_max) u8,
    story: [8]u8 align(compiler.memory_carver.alignment_max) = undefined,
    out: std.Io.Writer.Allocating,
    log: std.Io.Writer.Allocating,
    server: Server,
    io: std.Io = testing.io,

    pub fn init(session: *Session) !void {
        const bytes: usize = @intCast(Budget.shared_bytes());
        const pages = std.heap.page_allocator;
        const memory = pages.rawAlloc(bytes, alignment, @returnAddress()) orelse
            return error.OutOfMemory;
        session.io = testing.io;
        session.shared = @alignCast(memory[0..bytes]);
        session.out = .init(testing.allocator);
        session.log = .init(testing.allocator);
        const budget: Budget = .init(session.shared, @splat(&session.story));
        session.server = .init(&budget, &session.out.writer, &session.log.writer);
    }

    pub fn deinit(session: *Session) void {
        std.heap.page_allocator.rawFree(session.shared, alignment, @returnAddress());
        session.out.deinit();
        session.log.deinit();
    }

    /// Sends `json`, and checks what comes back: the messages' JSON, a line each.
    pub fn expect(session: *Session, json: []const u8, answers: []const u8) !void {
        session.out.clearRetainingCapacity();
        try session.server.receive(json);
        try session.expect_sent(answers);
    }

    pub fn expect_sent(session: *Session, answers: []const u8) !void {
        var reader: std.Io.Reader = .fixed(session.out.written());
        var lines: std.Io.Writer.Allocating = .init(testing.allocator);
        defer lines.deinit();
        while (reader.bufferedLen() > 0) {
            const message = try lsp.readJsonMessage(&reader, testing.allocator);
            defer testing.allocator.free(message);
            try lines.writer.print("{s}\n", .{message});
        }
        try testing.expectEqualStrings(answers, lines.written());
    }

    /// Checks that the server refused something, and why; `id` as in JSON.
    pub fn expect_refusal(session: *Session, id: []const u8, code: i32, text: []const u8) !void {
        var buffer: [256]u8 = undefined;
        const format = "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"error\":" ++
            "{{\"code\":{d},\"message\":\"{s}\"}}}}\n";
        try session.expect_sent(try std.fmt.bufPrint(&buffer, format, .{ id, code, text }));
        session.out.clearRetainingCapacity();
    }

    pub fn expect_log(session: *Session, text: []const u8) !void {
        try testing.expectEqualStrings(text, session.log.written());
        session.log.clearRetainingCapacity();
    }

    pub fn start(session: *Session) !void {
        try session.server.receive(
            \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}
        );
        try session.server.receive(
            \\{"jsonrpc":"2.0","method":"initialized","params":{}}
        );
        session.out.clearRetainingCapacity();
    }
};
