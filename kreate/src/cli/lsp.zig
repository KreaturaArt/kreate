//! `kreate lsp [--story-memory MIB]` (spec §11.5): the language server on standard input and
//! output. All its memory is reserved here, before the first message is read; the system gives
//! a page of it only once it is used.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp_server = @import("lsp_server");
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;

const limits = lsp_server.limits;
const Block = []align(alignment_max) u8;
const Budget = lsp_server.Budget;
const Inbox = lsp_server.Inbox;
const Server = lsp_server.Server;

const alignment_max = compiler.memory_carver.alignment_max;
const alignment = std.mem.Alignment.fromByteUnits(alignment_max);
const mebibyte = 1024 * 1024;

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
    const budget: Budget = .init(reserved.shared, reserved.stories);
    var inbox: Inbox = .init(budget.inbox);
    var server: Server = .init(&budget, context.out, context.err);
    // Until the editor exits, or ends one of the streams.
    while (!server.has_exited()) {
        take_next(context.io, input, &inbox, &server) catch |failure| {
            context.err.print("kreate lsp: the editor is gone: {t}\n", .{failure}) catch {};
            return .failed;
        };
    }
    return if (server.phase == .exited) .ok else .failed;
}

/// Hands the server the next message, or reads more of it.
fn take_next(io: std.Io, input: std.Io.File, inbox: *Inbox, server: *Server) !void {
    switch (inbox.next()) {
        .message => |json| try server.receive(json),
        .too_long => |bytes| try server.refuse_too_long(bytes),
        .no_header => try server.refuse_headerless(),
        .none => {
            const space = inbox.free_space();
            assert(space.len > 0);
            inbox.received(try input.readStreaming(io, &.{space}));
        },
    }
}

/// The server's memory, from the system's pages. It isn't filled as an allocation is in a
/// debug build, which would use every page of it.
const Reserved = struct {
    shared: Block,
    stories: [limits.stories_max]Block,

    fn init(story_mebibytes: u32) error{OutOfMemory}!Reserved {
        assert(story_mebibytes >= limits.story_mebibytes_min);
        var reserved: Reserved = .{ .shared = &.{}, .stories = @splat(&.{}) };
        errdefer reserved.deinit();
        reserved.shared = try reserve(Budget.shared_bytes());
        for (&reserved.stories) |*story| {
            story.* = try reserve(@as(u64, story_mebibytes) * mebibyte);
        }
        return reserved;
    }

    fn deinit(reserved: *Reserved) void {
        const pages = std.heap.page_allocator;
        for (reserved.stories ++ .{reserved.shared}) |block| {
            if (block.len > 0) pages.rawFree(block, alignment, @returnAddress());
        }
        reserved.* = undefined;
    }

    fn reserve(bytes: u64) error{OutOfMemory}!Block {
        assert(bytes > 0);
        const len = std.math.cast(usize, bytes) orelse return error.OutOfMemory;
        const memory = std.heap.page_allocator.rawAlloc(len, alignment, @returnAddress()) orelse
            return error.OutOfMemory;
        return @alignCast(memory[0..len]);
    }
};
