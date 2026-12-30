//! `kreate lsp [--story-memory MIB]` (spec §11.5): the language server on standard input and
//! output. All its memory is reserved here, before the first message is read; the system gives
//! a page of it only once it is used. The `ziggy lsp` it runs has its own.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;
const Streams = @import("lsp_streams.zig").Streams;

const forwarding = lsp_server.forwarding;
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
    return serve(context, std.Io.File.stdin(), .{ .story_mebibytes = story_mebibytes });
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

pub const Options = struct {
    story_mebibytes: u32,
    /// The program whose `lsp` is Ziggy's own server, looked for on the PATH.
    ziggy: []const u8 = "ziggy",
};

/// Serves the editor that writes to `input`, and reads `context.out`.
pub fn serve(context: *const Context, input: std.Io.File, options: Options) Status {
    var service: Service = undefined;
    service.init(context, input, options) catch {
        const format = "kreate lsp: the system doesn't give {d} stories {d} MiB each; " ++
            "--story-memory asks for less\n";
        const mebibytes = options.story_mebibytes;
        context.err.print(format, .{ limits.stories_max, mebibytes }) catch {};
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

/// The server and its streams. It must stay where it is.
pub const Service = struct {
    context: *const Context,
    options: Options,
    reserved: Reserved,
    inbox: Inbox,
    server: Server,
    streams: Streams,

    pub fn init(
        service: *Service,
        context: *const Context,
        input: std.Io.File,
        options: Options,
    ) error{OutOfMemory}!void {
        assert(options.ziggy.len > 0);
        service.context = context;
        service.options = options;
        service.reserved = try .init(options.story_mebibytes);
        const budget = service.reserved.budget();
        service.inbox = .init(budget.inbox);
        service.server = .init(&budget, context.io, context.out, context.err);
        service.streams.init(input);
    }

    pub fn deinit(service: *Service) void {
        service.streams.deinit(service.context.io);
        service.server.deinit();
        service.reserved.deinit();
        service.* = undefined;
    }

    /// Hands the server one message, or else what comes next: from the editor, from Ziggy's
    /// server, or, when nothing does for that long, what is due.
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
        if (server.ziggy.state == .wanted) return service.start_ziggy();
        if (server.ziggy.is_running()) {
            switch (try forwarding.take_next(server)) {
                .taken => return,
                .broken => return service.end_ziggy(),
                .none => {},
            }
        }
        // First what the editor sent meanwhile, as a change makes a link wait.
        const patience = server.wait(now);
        const event = try service.streams.wait(io, &service.inbox, &server.ziggy, patience);
        switch (event) {
            .nothing => {},
            .editor_sent => |count| service.inbox.received(count),
            .ziggy_sent => |count| server.ziggy.inbox.received(count),
            .ziggy_took => |count| try forwarding.wrote(server, count),
            .ziggy_ended => try service.end_ziggy(),
        }
        // Its messages come first too, unless they never end.
        try server.tick(.now(io, .awake));
    }

    fn start_ziggy(service: *Service) !void {
        const context = service.context;
        const program = service.options.ziggy;
        service.streams.start(context.io, program, context.environ_map) catch |failure| {
            var buffer: [256]u8 = undefined;
            const reason = switch (failure) {
                error.FileNotFound => "no 'ziggy' on the PATH",
                else => |other| std.fmt.bufPrint(&buffer, "'ziggy lsp' doesn't start: {t}", .{
                    other,
                }) catch unreachable,
            };
            return forwarding.missing(&service.server, reason);
        };
        try forwarding.started(&service.server);
    }

    fn end_ziggy(service: *Service) !void {
        service.streams.end(service.context.io);
        try forwarding.ended(&service.server);
    }
};
