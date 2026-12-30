//! A server for the tests, with an editor that sends and reads its messages in memory.

const std = @import("std");
const testing = std.testing;
const lsp = @import("lsp");
const limits = @import("limits.zig");
const Reserved = @import("reserved.zig").Reserved;
const Server = @import("server.zig").Server;

/// What each story may take: enough for the samples.
const story_mebibytes = limits.story_mebibytes_min;
/// How far the clock moves between two looks at the disk.
const step_ms = 25;

/// A server with its memory, and what it wrote. Its clock is the test's, and it looks at the
/// disk as the clock says, without the system's file events.
pub const Session = struct {
    reserved: Reserved,
    out: std.Io.Writer.Allocating,
    log: std.Io.Writer.Allocating,
    server: Server,
    now: std.Io.Timestamp,
    io: std.Io,

    pub fn init(session: *Session) !void {
        session.reserved = try .init(story_mebibytes);
        session.io = testing.io;
        session.now = .zero;
        session.out = .init(testing.allocator);
        session.log = .init(testing.allocator);
        const budget = session.reserved.budget();
        const out = &session.out.writer;
        session.server = .init(&budget, session.io, out, &session.log.writer);
        session.server.stories.watch_options.events = false;
        // Without Ziggy's own server, unless a transcript plays it.
        session.server.ziggy.state = .gone;
    }

    pub fn deinit(session: *Session) void {
        session.server.deinit();
        session.reserved.deinit();
        session.out.deinit();
        session.log.deinit();
    }

    pub fn receive(session: *Session, json: []const u8) !void {
        try session.server.receive(json, session.now);
    }

    /// Lets the time pass, and the server do what waits for it.
    pub fn wait(session: *Session, milliseconds: u32) !void {
        const end = session.now.addDuration(.fromMilliseconds(milliseconds));
        for (0..milliseconds / step_ms + 1) |_| {
            try session.server.tick(session.now);
            const left = @divTrunc(session.now.durationTo(end).nanoseconds, std.time.ns_per_ms);
            if (left == 0) return;
            const step: i64 = @intCast(@min(left, step_ms));
            session.now = session.now.addDuration(.fromMilliseconds(step));
        }
        try session.server.tick(session.now);
    }

    /// Sends `json`, and checks what comes back: the messages' JSON, a line each.
    pub fn expect(session: *Session, json: []const u8, answers: []const u8) !void {
        session.out.clearRetainingCapacity();
        try session.receive(json);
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
        try session.receive(
            \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}
        );
        try session.receive(
            \\{"jsonrpc":"2.0","method":"initialized","params":{}}
        );
        session.out.clearRetainingCapacity();
    }
};
