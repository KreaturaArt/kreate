//! Messages cut out of the bytes an editor sends, however they arrive (inbox.zig).

const std = @import("std");
const testing = std.testing;
const limits = @import("limits.zig");
const inbox_module = @import("inbox.zig");

const Inbox = inbox_module.Inbox;
const Next = inbox_module.Next;

/// Room for a header of any length and messages of at most 32 bytes.
const buffer_bytes = limits.header_bytes_max + 32;

fn push(inbox: *Inbox, bytes: []const u8) void {
    const space = inbox.free_space();
    @memcpy(space[0..bytes.len], bytes);
    inbox.received(bytes.len);
}

fn expect_message(expected: []const u8, next: Next) !void {
    try testing.expectEqualStrings(expected, next.message);
}

test "messages that come in pieces, and several at once" {
    var buffer: [buffer_bytes]u8 = undefined;
    const all = "Content-Length: 2\r\n\r\n{}" ++
        "Content-Type: any\r\nContent-Length: 4\r\n\r\n[12]" ++ "Content-Length: 0\r\n\r\n";
    for (1..all.len + 1) |piece_len| {
        var inbox: Inbox = .init(&buffer);
        var messages: [3][8]u8 = undefined;
        var lengths: [3]usize = undefined;
        var count: u32 = 0;
        var pieces = std.mem.window(u8, all, piece_len, piece_len);
        while (pieces.next()) |piece| {
            push(&inbox, piece);
            for (0..messages.len + 1) |_| {
                const message = switch (inbox.next()) {
                    .message => |message| message,
                    .none => break,
                    else => return error.TestUnexpectedResult,
                };
                @memcpy(messages[count][0..message.len], message);
                lengths[count] = message.len;
                count += 1;
            }
        }
        try testing.expectEqual(3, count);
        try testing.expectEqualStrings("{}", messages[0][0..lengths[0]]);
        try testing.expectEqualStrings("[12]", messages[1][0..lengths[1]]);
        try testing.expectEqual(0, lengths[2]);
    }
}

test "a message that is too long is passed over, and the next one is read" {
    var buffer: [buffer_bytes]u8 = undefined;
    var inbox: Inbox = .init(&buffer);
    push(&inbox, "Content-Length: 100\r\n\r\n0123456789");
    try testing.expectEqual(Next{ .too_long = 100 }, inbox.next());
    try testing.expectEqual(Next.none, inbox.next());
    push(&inbox, &@as([80]u8, @splat('x')));
    try testing.expectEqual(Next.none, inbox.next());
    push(&inbox, "yyyyyyyyyyContent-Length: 2\r\n\r\n{}");
    try expect_message("{}", inbox.next());
    try testing.expectEqual(Next.none, inbox.next());
}

test "a header that says no length is dropped" {
    var buffer: [buffer_bytes]u8 = undefined;
    var inbox: Inbox = .init(&buffer);
    push(&inbox, "Content-Length: many\r\n\r\nContent-Length: 2\r\n\r\n{}");
    try testing.expectEqual(Next.no_header, inbox.next());
    try expect_message("{}", inbox.next());
    // Bytes without an end of a header, more than one may have.
    const noise: [limits.header_bytes_max]u8 = @splat('x');
    push(&inbox, &noise);
    try testing.expectEqual(Next.no_header, inbox.next());
    push(&inbox, "Content-Length: 2\r\n\r\n[]");
    try expect_message("[]", inbox.next());
}
