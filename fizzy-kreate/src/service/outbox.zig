//! What the server writes to: `Outbox` for its messages, which the clerk hears one by one, and
//! `LogWriter` for what it says of itself, which goes to fizzy's log line by line.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");
const Clerk = @import("clerk.zig").Clerk;

const Inbox = lsp_server.Inbox;
const Writer = std.Io.Writer;

/// Cuts the messages out of the bytes the server writes. It must stay where it is.
pub const Outbox = struct {
    clerk: *Clerk,
    /// Its buffer is the inbox's free space.
    writer: Writer,
    inbox: Inbox,
    memory: [Inbox.buffer_bytes]u8,

    pub fn init(outbox: *Outbox, clerk: *Clerk) void {
        outbox.clerk = clerk;
        outbox.inbox = .init(&outbox.memory);
        outbox.writer = .{ .vtable = &.{ .drain = drain }, .buffer = outbox.inbox.free_space() };
    }

    /// Hands the whole messages that were written to the clerk.
    pub fn read_all(outbox: *Outbox) void {
        outbox.inbox.received(outbox.writer.end);
        outbox.writer.end = 0;
        // Each message takes some of the bytes.
        for (0..outbox.memory.len) |_| {
            switch (outbox.inbox.next()) {
                .message => |json| outbox.clerk.hear(json),
                // The server's own memory for a message is no larger than what it may be.
                .too_long, .no_header => {},
                .none => break,
            }
        }
        outbox.writer.buffer = outbox.inbox.free_space();
        assert(outbox.writer.buffer.len > 0);
    }

    /// Makes room, and takes what fits there of the first bytes there are.
    fn drain(writer: *Writer, data: []const []const u8, splat: usize) Writer.Error!usize {
        const outbox: *Outbox = @alignCast(@fieldParentPtr("writer", writer));
        outbox.read_all();
        for (data, 0..) |bytes, index| {
            if (bytes.len == 0) continue;
            if (index == data.len - 1 and splat == 0) return 0;
            const count = @min(bytes.len, writer.buffer.len);
            @memcpy(writer.buffer[0..count], bytes[0..count]);
            writer.end = count;
            return count;
        }
        return 0;
    }
};

/// Cuts lines of the text written, a long one in pieces. It must stay where it is.
pub const LogWriter = struct {
    host: *const boundary.Host,
    writer: Writer,
    memory: [1024]u8,

    pub fn init(log: *LogWriter, host: *const boundary.Host) void {
        log.host = host;
        log.writer = .{ .vtable = &.{ .drain = drain }, .buffer = &log.memory };
    }

    fn drain(writer: *Writer, data: []const []const u8, splat: usize) Writer.Error!usize {
        const log: *LogWriter = @alignCast(@fieldParentPtr("writer", writer));
        log.write_lines(writer.buffered());
        writer.end = 0;
        var count: usize = 0;
        for (data[0 .. data.len - 1]) |bytes| {
            log.write_lines(bytes);
            count += bytes.len;
        }
        const pattern = data[data.len - 1];
        for (0..splat) |_| log.write_lines(pattern);
        return count + pattern.len * splat;
    }

    fn write_lines(log: *const LogWriter, text: []const u8) void {
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (line.len > 0) log.host.log(.of(line));
        }
    }
};
