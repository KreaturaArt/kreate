//! `kreate lsp [--story-memory MIB]` (spec §11.5): the language server on standard input and
//! output. All its memory is reserved here, before the first message is read; the system gives
//! a page of it only once it is used.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;
const Input = @import("lsp_input.zig").Input;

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
    var service: Service = undefined;
    service.init(context, input, story_mebibytes) catch {
        const format = "kreate lsp: the system doesn't give {d} stories {d} MiB each; " ++
            "--story-memory asks for less\n";
        context.err.print(format, .{ limits.stories_max, story_mebibytes }) catch {};
        return .failed;
    };
    defer service.deinit();
    // Until the editor exits, or ends one of the streams.
    while (!service.server.has_exited()) {
        service.take_turn() catch |failure| {
            context.err.print("kreate lsp: the editor is gone: {t}\n", .{failure}) catch {};
            return .failed;
        };
    }
    return if (service.server.phase == .exited) .ok else .failed;
}

/// The server and its input. It must stay where it is.
pub const Service = struct {
    context: *const Context,
    reserved: Reserved,
    inbox: Inbox,
    server: Server,
    input: Input,

    pub fn init(
        service: *Service,
        context: *const Context,
        input: std.Io.File,
        story_mebibytes: u32,
    ) error{OutOfMemory}!void {
        assert(story_mebibytes >= limits.story_mebibytes_min);
        service.context = context;
        service.reserved = try .init(story_mebibytes);
        const budget = service.reserved.budget();
        service.inbox = .init(budget.inbox);
        service.server = .init(&budget, .of_process(context.io), context.out, context.err);
        service.input.init(input);
    }

    pub fn deinit(service: *Service) void {
        service.input.deinit(service.context.io);
        service.server.deinit();
        service.reserved.deinit();
        service.* = undefined;
    }

    /// Hands the server one message, or else reads what the editor sends next, and has the
    /// server do what is due.
    pub fn take_turn(service: *Service) !void {
        const io = service.context.io;
        const server = &service.server;
        const now: std.Io.Timestamp = .now(io, .awake);
        switch (service.inbox.next()) {
            .message => |json| return server.receive(json, now),
            .too_long => |bytes| return server.refuse_too_long(bytes),
            .no_header => return server.refuse_headerless(),
            .none => {},
        }
        // First what the editor sent meanwhile, as a change makes a link wait.
        const received = try service.input.wait(io, &service.inbox, server.wait(now));
        if (received) |count| service.inbox.received(count);
        try server.tick(.now(io, .awake));
    }
};
