//! The editor's stream to `kreate lsp`: a read of it goes on between two waits, so that the
//! server does what is due while the editor says nothing.

const std = @import("std");
const lsp_server = @import("lsp_server");

const Inbox = lsp_server.Inbox;
const Operation = std.Io.Operation;

/// It must stay where it is while a read goes on.
pub const Input = struct {
    file: std.Io.File,
    storage: [1]Operation.Storage,
    batch: std.Io.Batch,
    is_reading: bool,
    /// Where the bytes read go: the inbox's free space, which stays the same until they come.
    space: [1][]u8,

    pub fn init(input: *Input, file: std.Io.File) void {
        input.* = .{
            .file = file,
            .storage = undefined,
            .batch = .init(&input.storage),
            .is_reading = false,
            .space = undefined,
        };
    }

    pub fn deinit(input: *Input, io: std.Io) void {
        input.batch.cancel(io);
        input.* = undefined;
    }

    /// Waits until something comes from the editor or, if there is a `patience`, for that long:
    /// how many bytes are in the inbox's free space, or null when nothing came in time.
    pub fn wait(input: *Input, io: std.Io, inbox: *Inbox, patience: ?std.Io.Duration) !?u32 {
        if (!input.is_reading) {
            input.space = .{inbox.free_space()};
            input.batch.addAt(0, .{ .file_read_streaming = .{
                .file = input.file,
                .data = &input.space,
            } });
            input.is_reading = true;
        }
        const timeout: std.Io.Timeout = if (patience) |duration|
            .{ .duration = .{ .raw = duration, .clock = .awake } }
        else
            .none;
        input.batch.awaitConcurrent(io, timeout) catch |failure| switch (failure) {
            error.Timeout => return null,
            else => |other| return other,
        };
        const completion = input.batch.next() orelse return null;
        input.is_reading = false;
        return @intCast(try completion.result.file_read_streaming);
    }
};
