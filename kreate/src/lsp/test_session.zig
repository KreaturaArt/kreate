//! A server for the tests, with an editor that sends and reads its messages in memory.

const std = @import("std");
const testing = std.testing;
const lsp = @import("lsp");
const limits = @import("limits.zig");
const Host = @import("host.zig").Host;
const Reserved = @import("reserved.zig").Reserved;
const Server = @import("server.zig").Server;

/// What each story may take: enough for the samples.
const story_mebibytes = limits.story_mebibytes_min;
/// How far the clock moves between two looks at the disk.
const step_ms = 25;
const file_bytes_max = 64 * 1024;

/// A server with its memory, and what it wrote. Its clock is the test's, and it looks at the
/// disk as the clock says, without the system's file events.
pub const Session = struct {
    reserved: Reserved,
    out: std.Io.Writer.Allocating,
    log: std.Io.Writer.Allocating,
    server: Server,
    now: std.Io.Timestamp,
    io: std.Io,
    /// The whole disk, for a server that is given its folders.
    folders: [1]Host.Folder,
    /// How long nothing was sent, for one that is told when that was long enough.
    quiet_ms: u32,

    pub fn init(session: *Session) !void {
        try session.init_on(.process);
    }

    /// What the server runs on: a process, or a host that gives it folders and no time.
    pub const Kind = enum { process, editor };

    pub fn init_on(session: *Session, kind: Kind) !void {
        session.reserved = try .init(story_mebibytes);
        session.io = testing.io;
        session.now = .zero;
        session.out = .init(testing.allocator);
        session.log = .init(testing.allocator);
        const budget = session.reserved.budget();
        const root = try std.Io.Dir.cwd().openDir(session.io, "/", .{});
        session.folders = .{.{ .path = "", .dir = root }};
        session.quiet_ms = 0;
        const host: Host = switch (kind) {
            .process => .of_process(session.io),
            .editor => .{ .io = session.io, .folders = &session.folders, .keeps_time = false },
        };
        session.server = .init(&budget, host, &session.out.writer, &session.log.writer);
        session.server.stories.watch_options.events = false;
    }

    pub fn deinit(session: *Session) void {
        session.server.deinit();
        session.folders[0].dir.close(session.io);
        session.reserved.deinit();
        session.out.deinit();
        session.log.deinit();
    }

    /// The path under which the server sees `folder`.
    pub fn open_folder(
        session: *Session,
        arena: std.mem.Allocator,
        folder: std.Io.Dir,
    ) ![]const u8 {
        return folder.realPathFileAlloc(session.io, ".", arena);
    }

    pub fn server_here(session: *Session) ?*Server {
        return &session.server;
    }

    pub fn receive(session: *Session, json: []const u8) !void {
        session.quiet_ms = 0;
        try session.server.receive(json, session.now);
    }

    /// Opens `story.krt` of a sample in a new session, which links it, and gives its URI.
    pub fn open_sample(session: *Session, arena: std.mem.Allocator, name: []const u8) ![]const u8 {
        try session.start();
        const path = try std.fs.path.join(arena, &.{ "../samples", name, "story.krt" });
        const folder = std.Io.Dir.cwd();
        const absolute = try folder.realPathFileAlloc(session.io, path, arena);
        const uri = try std.fmt.allocPrint(arena, "file://{s}", .{absolute});
        const text = try folder.readFileAlloc(session.io, path, arena, .limited(file_bytes_max));
        try session.receive(try std.json.Stringify.valueAlloc(arena, .{
            .jsonrpc = "2.0",
            .method = "textDocument/didOpen",
            .params = .{ .textDocument = .{
                .uri = uri,
                .languageId = "kreate",
                .version = 1,
                .text = text,
            } },
        }, .{}));
        try session.wait(200);
        try testing.expect(session.server.stories.stories[0].linked != null);
        return uri;
    }

    /// Lets the time pass, and the server do what waits for it.
    pub fn wait(session: *Session, milliseconds: u32) !void {
        const end = session.now.addDuration(.fromMilliseconds(milliseconds));
        if (!session.server.stories.host.keeps_time) {
            session.now = end;
            session.quiet_ms += milliseconds;
            if (session.quiet_ms < limits.quiet_ms) return;
            return session.receive(
                \\{"jsonrpc":"2.0","method":"kreate/quiet"}
            );
        }
        for (0..milliseconds / step_ms + 1) |_| {
            try session.server.tick(session.now);
            const left = @divTrunc(session.now.durationTo(end).nanoseconds, std.time.ns_per_ms);
            if (left == 0) return;
            const step: i64 = @intCast(@min(left, step_ms));
            session.now = session.now.addDuration(.fromMilliseconds(step));
        }
        try session.server.tick(session.now);
    }

    /// Sends `json`, and checks what comes back: the messages' JSON, a line each.
    pub fn expect(session: *Session, json: []const u8, answers: []const u8) !void {
        session.out.clearRetainingCapacity();
        try session.receive(json);
        try session.expect_sent(answers);
    }

    pub fn expect_sent(session: *Session, answers: []const u8) !void {
        var reader: std.Io.Reader = .fixed(session.out.written());
        var lines: std.Io.Writer.Allocating = .init(testing.allocator);
        defer lines.deinit();
        while (reader.bufferedLen() > 0) {
            const message = try lsp.readJsonMessage(&reader, testing.allocator);
            defer testing.allocator.free(message);
            try lines.writer.print("{s}\n", .{message});
        }
        try testing.expectEqualStrings(answers, lines.written());
    }

    /// Checks that the server refused something, and why; `id` as in JSON.
    pub fn expect_refusal(session: *Session, id: []const u8, code: i32, text: []const u8) !void {
        var buffer: [256]u8 = undefined;
        const format = "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"error\":" ++
            "{{\"code\":{d},\"message\":\"{s}\"}}}}\n";
        try session.expect_sent(try std.fmt.bufPrint(&buffer, format, .{ id, code, text }));
        session.out.clearRetainingCapacity();
    }

    pub fn expect_log(session: *Session, text: []const u8) !void {
        try testing.expectEqualStrings(text, session.log.written());
        session.log.clearRetainingCapacity();
    }

    pub fn start(session: *Session) !void {
        try session.receive(
            \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}
        );
        try session.receive(
            \\{"jsonrpc":"2.0","method":"initialized","params":{}}
        );
        session.out.clearRetainingCapacity();
    }
};
