//! The bytes an editor sends, cut into messages (the protocol's base layer: a header with the
//! length, an empty line, then that many bytes of JSON). It holds one message of the longest
//! and what came after it; a longer one is dropped as it comes in.

const std = @import("std");
const assert = std.debug.assert;
const lsp = @import("lsp");
const limits = @import("limits.zig");

const header_end = "\r\n\r\n";

/// How much of the bytes read is looked at, or thrown away, by a `next`.
pub const Next = union(enum) {
    /// The JSON of a message, until the next `free_space`.
    message: []const u8,
    /// No whole message is there yet: read more.
    none,
    /// A message of this many bytes, more than one may have: it is passed over.
    too_long: u64,
    /// No header, so it can't be told where the next message starts: what came is dropped.
    no_header,
};

pub const Inbox = struct {
    buffer: []u8,
    /// What was read and not taken: `buffer[start..end]`.
    start: u32 = 0,
    end: u32 = 0,
    /// How much of a message that is too long is still to come.
    dropping: u64 = 0,

    pub const buffer_bytes = limits.header_bytes_max + limits.message_bytes_max;

    pub fn init(buffer: []u8) Inbox {
        assert(buffer.len > limits.header_bytes_max);
        assert(buffer.len <= buffer_bytes);
        return .{ .buffer = buffer };
    }

    /// Where the next bytes go, never empty once `next` gave `none`. It ends the message that
    /// `next` gave.
    pub fn free_space(inbox: *Inbox) []u8 {
        assert(inbox.start <= inbox.end);
        const waiting = inbox.buffer[inbox.start..inbox.end];
        // Only when it is needed: most reads bring one message.
        if (waiting.len == 0 or inbox.end == inbox.buffer.len) {
            @memmove(inbox.buffer[0..waiting.len], waiting);
            inbox.start = 0;
            inbox.end = @intCast(waiting.len);
        }
        return inbox.buffer[inbox.end..];
    }

    /// Says that `count` bytes were read into `free_space`.
    pub fn received(inbox: *Inbox, count: usize) void {
        assert(count <= inbox.buffer.len - inbox.end);
        inbox.end += @intCast(count);
    }

    /// The next message, or why there is none.
    pub fn next(inbox: *Inbox) Next {
        inbox.drop();
        const waiting = inbox.buffer[inbox.start..inbox.end];
        const looked_at = waiting[0..@min(waiting.len, limits.header_bytes_max)];
        const header_len = std.mem.indexOf(u8, looked_at, header_end) orelse {
            if (looked_at.len < limits.header_bytes_max) return .none;
            inbox.start = inbox.end;
            return .no_header;
        };
        const json_start: u32 = @intCast(header_len + header_end.len);
        const json_len = length_of(waiting[0..json_start]) orelse {
            inbox.start += json_start;
            return .no_header;
        };
        if (json_len > inbox.buffer.len - limits.header_bytes_max) {
            inbox.start += json_start;
            inbox.dropping = json_len;
            inbox.drop();
            return .{ .too_long = json_len };
        }
        if (waiting.len - json_start < json_len) return .none;
        inbox.start += json_start + @as(u32, @intCast(json_len));
        assert(inbox.start <= inbox.end);
        return .{ .message = waiting[json_start..][0..@intCast(json_len)] };
    }

    /// Drops what came of a message that is too long.
    fn drop(inbox: *Inbox) void {
        const count: u32 = @intCast(@min(inbox.dropping, inbox.end - inbox.start));
        inbox.start += count;
        inbox.dropping -= count;
        assert(inbox.dropping == 0 or inbox.start == inbox.end);
    }
};

/// The length that `header`, with its empty line, gives its message.
fn length_of(header: []const u8) ?u64 {
    assert(std.mem.endsWith(u8, header, header_end));
    assert(header.len <= limits.header_bytes_max);
    // lsp-kit wants a reader with a buffer of a least size, which a short header hasn't.
    var buffer: [limits.header_bytes_max]u8 = undefined;
    @memcpy(buffer[0..header.len], header);
    var reader: std.Io.Reader = .fixed(&buffer);
    reader.end = header.len;
    const parsed = lsp.BaseProtocolHeader.parse(&reader) catch return null;
    return parsed.content_length;
}
