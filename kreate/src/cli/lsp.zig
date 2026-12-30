//! `kreate lsp [--story-memory MIB]` (spec §11.5): the language server on standard input and
//! output. All its memory is reserved here, before the first message is read; the system gives
//! a page of it only once it is used.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;

const limits = lsp_server.limits;
const Inbox = lsp_server.Inbox;
const Reserved = lsp_server.Reserved;
const Server = lsp_server.Server;

const usage = "usage: kreate lsp [--story-memory MIB]\n";

/// Serves the editor at the process's standard input until it exits.
pub fn serve_editor(context: *const Context, arguments: []const []const u8) Status {
    const story_mebibytes = read_options(arguments) orelse {
        context.err.print("{s}MIB is from {d} to {d}, {d} by default\n", .{
            usage,
            limits.story_mebibytes_min,
            limits.story_mebibytes_max,
            limits.story_mebibytes_default,
        }) catch {};
        return .usage;
    };
    return serve(context, std.Io.File.stdin(), story_mebibytes);
}

/// The memory of a story, in MiB; null for a command line that isn't `lsp`'s.
fn read_options(arguments: []const []const u8) ?u32 {
    if (arguments.len == 0) return limits.story_mebibytes_default;
    if (arguments.len != 2) return null;
    if (!std.mem.eql(u8, arguments[0], "--story-memory")) return null;
    const mebibytes = std.fmt.parseUnsigned(u32, arguments[1], 10) catch return null;
    if (mebibytes < limits.story_mebibytes_min) return null;
    if (mebibytes > limits.story_mebibytes_max) return null;
    return mebibytes;
}

/// Serves the editor that writes to `input`, and reads `context.out`.
pub fn serve(context: *const Context, input: std.Io.File, story_mebibytes: u32) Status {
    var reserved = Reserved.init(story_mebibytes) catch {
        const format = "kreate lsp: the system doesn't give {d} stories {d} MiB each; " ++
            "--story-memory asks for less\n";
        context.err.print(format, .{ limits.stories_max, story_mebibytes }) catch {};
        return .failed;
    };
    defer reserved.deinit();
    const budget = reserved.budget();
    var inbox: Inbox = .init(budget.inbox);
    var server: Server = .init(&budget, context.io, context.out, context.err);
    defer server.deinit();
    var reading: Reading = undefined;
    reading.init(input);
    defer reading.batch.cancel(context.io);
    // Until the editor exits, or ends one of the streams.
    while (!server.has_exited()) {
        take_turn(context.io, &reading, &inbox, &server) catch |failure| {
            context.err.print("kreate lsp: the editor is gone: {t}\n", .{failure}) catch {};
            return .failed;
        };
    }
    return if (server.phase == .exited) .ok else .failed;
}

/// Hands the server what the editor sent, or what is due when it sends nothing for that long.
fn take_turn(io: std.Io, reading: *Reading, inbox: *Inbox, server: *Server) !void {
    const now: std.Io.Timestamp = .now(io, .awake);
    switch (inbox.next()) {
        .message => |json| return server.receive(json, now),
        .too_long => |bytes| return server.refuse_too_long(bytes),
        .no_header => return server.refuse_headerless(),
        .none => {},
    }
    // First what the editor sent meanwhile, as a change makes a link wait.
    if (try reading.read(io, inbox, server.wait(now))) |count| inbox.received(count);
    // Its messages come first too, unless they never end.
    try server.tick(.now(io, .awake));
}

/// A read of the editor's stream that goes on when nothing comes for a while. It must stay
/// where it is while it goes on.
const Reading = struct {
    input: std.Io.File,
    storage: [1]std.Io.Operation.Storage,
    batch: std.Io.Batch,
    /// Where the bytes go: the inbox's free space, which stays the same until they come.
    space: [1][]u8,
    is_pending: bool,

    fn init(reading: *Reading, input: std.Io.File) void {
        reading.* = .{
            .input = input,
            .storage = undefined,
            .batch = .init(&reading.storage),
            .space = undefined,
            .is_pending = false,
        };
    }

    /// How many bytes came, or null when none did in the time of `patience`, which without
    /// one never ends.
    fn read(
        reading: *Reading,
        io: std.Io,
        inbox: *Inbox,
        patience: ?std.Io.Duration,
    ) !?usize {
        if (!reading.is_pending) {
            reading.space = .{inbox.free_space()};
            assert(reading.space[0].len > 0);
            reading.batch.addAt(0, .{ .file_read_streaming = .{
                .file = reading.input,
                .data = &reading.space,
            } });
            reading.is_pending = true;
        }
        const timeout: std.Io.Timeout = if (patience) |duration|
            .{ .duration = .{ .raw = duration, .clock = .awake } }
        else
            .none;
        reading.batch.awaitConcurrent(io, timeout) catch |failure| switch (failure) {
            error.Timeout => return null,
            else => |other| return other,
        };
        const completion = reading.batch.next() orelse return null;
        reading.is_pending = false;
        return try completion.result.file_read_streaming;
    }
};
