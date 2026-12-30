//! The streams of `kreate lsp`: the editor's, and those of the `ziggy lsp` it runs
//! (spec §11.5.6). One wait is for all of them, so neither the editor nor Ziggy's server can
//! hold up the other: nothing is written to Ziggy's server until it takes a chunk without
//! blocking.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");

const Child = std.process.Child;
const Inbox = lsp_server.Inbox;
const Operation = std.Io.Operation;
const Ziggy = lsp_server.Ziggy;

/// A pipe that can be written to takes this much at once without blocking (PIPE_BUF).
const chunk_bytes = if (@import("builtin").os.tag == .linux) 4096 else 512;

/// The streams, by their places in the batch.
const Stream = enum(u2) { editor, from_ziggy, to_ziggy };
const streams_count = @typeInfo(Stream).@"enum".field_names.len;

/// What a wait was for.
pub const Event = union(enum) {
    /// Nothing came in time.
    nothing,
    /// So many bytes of the editor's are in the inbox's free space.
    editor_sent: u32,
    /// And of Ziggy's server's, in its inbox's.
    ziggy_sent: u32,
    /// So many of the bytes for Ziggy's server were written.
    ziggy_took: u32,
    /// Its process ended, or can't be reached: `end` it.
    ziggy_ended,
};

/// It must stay where it is, as its reads and writes go on between two waits.
pub const Streams = struct {
    editor: std.Io.File,
    ziggy: ?Child,
    storage: [streams_count]Operation.Storage,
    batch: std.Io.Batch,
    /// Whether each stream's read or write goes on.
    is_pending: [streams_count]bool,
    /// Where the bytes read go: an inbox's free space, which stays the same until they come.
    editor_space: [1][]u8,
    ziggy_space: [1][]u8,
    /// The bytes being written, a copy, as the others may move meanwhile.
    chunk: [chunk_bytes]u8,
    chunk_data: [1][]const u8,
    /// A read of the editor's that ended while Ziggy's process did.
    editor_result: ?Operation.FileReadStreaming.Result,

    pub fn init(streams: *Streams, editor: std.Io.File) void {
        streams.* = .{
            .editor = editor,
            .ziggy = null,
            .storage = undefined,
            .batch = .init(&streams.storage),
            .is_pending = @splat(false),
            .editor_space = undefined,
            .ziggy_space = undefined,
            .chunk = undefined,
            .chunk_data = undefined,
            .editor_result = null,
        };
    }

    pub fn deinit(streams: *Streams, io: std.Io) void {
        streams.batch.cancel(io);
        if (streams.ziggy) |*child| child.kill(io);
        streams.* = undefined;
    }

    /// Starts `program lsp`. What it logs goes to kreate's own log.
    pub fn start(
        streams: *Streams,
        io: std.Io,
        program: []const u8,
        environ_map: ?*const std.process.Environ.Map,
    ) std.process.SpawnError!void {
        assert(streams.ziggy == null);
        assert(!streams.is_pending[@backingInt(Stream.from_ziggy)]);
        streams.ziggy = try std.process.spawn(io, .{
            .argv = &.{ program, "lsp" },
            .environ_map = environ_map,
            .stdin = .pipe,
            .stdout = .pipe,
        });
    }

    /// Ends Ziggy's process, if it didn't end by itself.
    pub fn end(streams: *Streams, io: std.Io) void {
        assert(streams.ziggy != null);
        // Its pipes close, so nothing may go on there. The editor's read starts again.
        streams.batch.cancel(io);
        for (0..streams_count + 1) |_| {
            const completion = streams.batch.next() orelse break;
            if (completion.index == @backingInt(Stream.editor)) {
                streams.editor_result = completion.result.file_read_streaming;
            }
        } else unreachable;
        streams.batch = .init(&streams.storage);
        streams.is_pending = @splat(false);
        streams.ziggy.?.kill(io);
        streams.ziggy = null;
    }

    /// Waits until something comes from the editor or from Ziggy's server, or some of what
    /// waits for it is written, or, if there is a `patience`, for that long.
    pub fn wait(
        streams: *Streams,
        io: std.Io,
        inbox: *Inbox,
        ziggy: *Ziggy,
        patience: ?std.Io.Duration,
    ) !Event {
        if (streams.editor_result) |result| {
            streams.editor_result = null;
            return .{ .editor_sent = @intCast(try result) };
        }
        streams.submit(inbox, ziggy);
        const timeout: std.Io.Timeout = if (patience) |duration|
            .{ .duration = .{ .raw = duration, .clock = .awake } }
        else
            .none;
        streams.batch.awaitConcurrent(io, timeout) catch |failure| switch (failure) {
            error.Timeout => return .nothing,
            else => |other| return other,
        };
        // One at a time: the others are still there at the next wait.
        const completion = streams.batch.next() orelse return .nothing;
        streams.is_pending[completion.index] = false;
        const stream: Stream = @fromBackingInt(@intCast(completion.index));
        return switch (stream) {
            .editor => .{ .editor_sent = @intCast(try completion.result.file_read_streaming) },
            .from_ziggy => {
                const count = completion.result.file_read_streaming catch return .ziggy_ended;
                return .{ .ziggy_sent = @intCast(count) };
            },
            .to_ziggy => {
                const count = completion.result.file_write_streaming catch return .ziggy_ended;
                return .{ .ziggy_took = @intCast(count) };
            },
        };
    }

    /// Starts each read and write that doesn't go on and has something to do.
    fn submit(streams: *Streams, inbox: *Inbox, ziggy: *Ziggy) void {
        if (streams.take_turn_of(.editor)) {
            streams.editor_space = .{inbox.free_space()};
            streams.read(.editor, streams.editor, &streams.editor_space);
        }
        const child = if (streams.ziggy) |*running| running else return;
        if (streams.take_turn_of(.from_ziggy)) {
            streams.ziggy_space = .{ziggy.inbox.free_space()};
            streams.read(.from_ziggy, child.stdout.?, &streams.ziggy_space);
        }
        const unwritten = ziggy.unwritten();
        if (unwritten.len > 0 and streams.take_turn_of(.to_ziggy)) {
            const chunk = streams.chunk[0..@min(unwritten.len, chunk_bytes)];
            @memcpy(chunk, unwritten[0..chunk.len]);
            streams.chunk_data = .{chunk};
            streams.batch.addAt(@backingInt(Stream.to_ziggy), .{ .file_write_streaming = .{
                .file = child.stdin.?,
                .data = &streams.chunk_data,
            } });
        }
    }

    /// Whether `stream` has nothing going on, which it has from now on.
    fn take_turn_of(streams: *Streams, stream: Stream) bool {
        const is_pending = &streams.is_pending[@backingInt(stream)];
        defer is_pending.* = true;
        return !is_pending.*;
    }

    fn read(
        streams: *Streams,
        stream: Stream,
        file: std.Io.File,
        space: *const [1][]u8,
    ) void {
        assert(space[0].len > 0);
        streams.batch.addAt(@backingInt(stream), .{ .file_read_streaming = .{
            .file = file,
            .data = space,
        } });
    }
};
