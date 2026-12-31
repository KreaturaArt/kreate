//! Plays every transcript of test/lsp to the server built for WASI (../lsp_wasi.zig), which
//! runs in wasmtime with the story's folder where VS Code's host has it: at `/workspace` when
//! one folder is open, or else at `/workspaces/NAME`, always beside an empty `/`.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const lsp = @import("lsp");
const limits = @import("limits.zig");
const Server = @import("server.zig").Server;
const transcript = @import("transcript.zig");
/// Where the build has the two programs: `wasmtime`, and `server`, compiled ahead for it.
const programs = @import("programs");

const transcripts_folder = "test/lsp";
const transcript_bytes_max = 1024 * 1024;
/// The most messages the server may send for one of the editor's.
const messages_max = 1024;

/// A request no server knows. As it answers the messages in order, all that it had to say to
/// one before has come once this has its refusal.
const fence =
    \\{"jsonrpc":"2.0","id":"fence","method":"kreate/fence"}
;
const fence_answer =
    \\{"jsonrpc":"2.0","id":"fence",
;
const quiet =
    \\{"jsonrpc":"2.0","method":"kreate/quiet"}
;
const exit =
    \\"method":"exit"
;

/// A server that runs in wasmtime, once it is given its folder.
const Session = struct {
    io: std.Io,
    /// What the server sent for the last message, as it came.
    out: std.Io.Writer.Allocating,
    /// Where the server has the folder.
    mount: []const u8,
    /// An empty folder.
    nothing: []const u8,
    /// What the server refuses goes here, and why it ended.
    log: std.Io.File,
    process: ?std.process.Child = null,
    quiet_ms: u32 = 0,
    reader: std.Io.File.Reader = undefined,
    reader_buffer: [64 * 1024]u8 = undefined,

    fn deinit(session: *Session) void {
        if (session.process) |*process| process.kill(session.io);
        session.out.deinit();
    }

    pub fn open_folder(
        session: *Session,
        arena: std.mem.Allocator,
        folder: std.Io.Dir,
    ) ![]const u8 {
        assert(session.process == null);
        const path = try folder.realPathFileAlloc(session.io, ".", arena);
        const process = try std.process.spawn(session.io, .{
            .argv = &.{
                programs.wasmtime,
                "run",
                "--allow-precompiled",
                "--dir",
                try std.fmt.allocPrint(arena, "{s}::{s}", .{ path, session.mount }),
                "--dir",
                try std.fmt.allocPrint(arena, "{s}::/", .{session.nothing}),
                programs.server,
                "--story-memory",
                std.fmt.comptimePrint("{d}", .{limits.story_mebibytes_min}),
            },
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .{ .file = session.log },
        });
        session.process = process;
        session.reader = process.stdout.?.readerStreaming(session.io, &session.reader_buffer);
        return session.mount;
    }

    pub fn server_here(_: *Session) ?*Server {
        return null;
    }

    /// Sends `json`, and takes all that the server has to say to it.
    pub fn receive(session: *Session, json: []const u8) !void {
        session.quiet_ms = 0;
        try session.send(json);
        if (std.mem.indexOf(u8, json, exit) != null) return session.expect_end();
        try session.send(fence);
        for (0..messages_max) |_| {
            const message = try lsp.readJsonMessage(&session.reader.interface, testing.allocator);
            defer testing.allocator.free(message);
            if (std.mem.startsWith(u8, message, fence_answer)) return;
            const format = "Content-Length: {d}\r\n\r\n{s}";
            try session.out.writer.print(format, .{ message.len, message });
        }
        return error.TooManyMessages;
    }

    /// Lets so much time pass for the server, which has none of its own: it is told of it.
    pub fn wait(session: *Session, milliseconds: u32) !void {
        session.quiet_ms += milliseconds;
        if (session.quiet_ms >= limits.quiet_ms) try session.receive(quiet);
    }

    fn send(session: *Session, json: []const u8) !void {
        var buffer: [4096]u8 = undefined;
        var writer = session.process.?.stdin.?.writerStreaming(session.io, &buffer);
        try writer.interface.print("Content-Length: {d}\r\n\r\n{s}", .{ json.len, json });
        try writer.interface.flush();
    }

    /// The server ends once it is told to, and says nothing more.
    fn expect_end(session: *Session) !void {
        try testing.expectError(error.EndOfStream, session.reader.interface.takeByte());
        const term = try session.process.?.wait(session.io);
        session.process = null;
        try testing.expect(term.success());
    }
};

fn play(name: []const u8, text: []const u8, mount: []const u8, report: *std.Io.Writer) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    var nothing = testing.tmpDir(.{});
    defer nothing.cleanup();
    var logs = testing.tmpDir(.{});
    defer logs.cleanup();
    const log = try logs.dir.createFile(testing.io, "log", .{});
    defer log.close(testing.io);
    var session: Session = .{
        .io = testing.io,
        .out = .init(testing.allocator),
        .mount = mount,
        .nothing = try nothing.dir.realPathFileAlloc(testing.io, ".", arena),
        .log = log,
    };
    defer session.deinit();
    transcript.play(&session, arena, name, text, folder.dir, report) catch |failure| {
        const limit: std.Io.Limit = .limited(transcript_bytes_max);
        const said = try logs.dir.readFileAlloc(testing.io, "log", arena, limit);
        try report.print("the server's log:\n{s}", .{said});
        return failure;
    };
}

fn play_all(mount: []const u8) !void {
    const io = testing.io;
    var folder = try std.Io.Dir.cwd().openDir(io, transcripts_folder, .{ .iterate = true });
    defer folder.close(io);
    var files = folder.iterate();
    var count: u32 = 0;
    var failed_count: u32 = 0;
    while (try files.next(io)) |file| {
        if (!std.mem.endsWith(u8, file.name, ".lsptest")) continue;
        count += 1;
        const limit: std.Io.Limit = .limited(transcript_bytes_max);
        const text = try folder.readFileAlloc(io, file.name, testing.allocator, limit);
        defer testing.allocator.free(text);
        var report: std.Io.Writer.Allocating = .init(testing.allocator);
        defer report.deinit();
        play(file.name, text, mount, &report.writer) catch |failure| {
            std.debug.print("{s}: {t}: {s}\n", .{ file.name, failure, report.written() });
            failed_count += 1;
        };
    }
    try testing.expect(count > 0);
    try testing.expectEqual(0, failed_count);
}

test "every transcript plays under WASI, in the one folder of an editor" {
    try play_all("/workspace");
}

test "every transcript plays under WASI, in one of an editor's folders" {
    try play_all("/workspaces/story");
}
