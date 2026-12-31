//! The language server as a program of its own for WASI (spec §11.5.10), as VS Code's
//! extension runs it: standard input and output, and the folders that the host opened for it.
//! `kreate lsp` (cli/lsp.zig) is the one for a process, which also waits and watches the disk.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");

const Host = lsp_server.Host;
const Inbox = lsp_server.Inbox;
const Server = lsp_server.Server;
const limits = lsp_server.limits;

/// More folders than an editor has open at once.
const folders_max = 64;

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const errors = std.Io.File.stderr();
    const arguments = try init.minimal.args.toSlice(arena);
    // A host may give the program no name.
    const options = if (arguments.len > 0) arguments[1..] else arguments;
    const story_mebibytes = lsp_server.options.story_mebibytes(options) orelse {
        try errors.writeStreamingAll(io, "usage: kreate.wasm [--story-memory MIB]\n");
        return 2;
    };
    var folders: [folders_max]Host.Folder = undefined;
    const host: Host = .{
        .io = io,
        .folders = folders[0..find_folders(&init.preopens, &folders)],
        .keeps_time = false,
    };
    const reserved = lsp_server.Reserved.init(story_mebibytes) catch {
        const text = "kreate: the host doesn't give the memory; --story-memory asks for less\n";
        try errors.writeStreamingAll(io, text);
        return 1;
    };
    const budget = reserved.budget();
    var inbox: Inbox = .init(budget.inbox);
    var out_buffer: [4096]u8 = undefined;
    var out: Output = .init(io, .stdout(), &out_buffer);
    var log: Output = .init(io, errors, &.{});
    // Too large for the stack of some hosts.
    const server = try arena.create(Server);
    server.* = .init(&budget, host, &out.interface, &log.interface);
    while (!server.has_exited()) {
        if (try take_turn(server, &inbox, io)) continue;
        // The editor is gone without a word.
        return 1;
    }
    return if (server.phase == .exited) 0 else 1;
}

/// The folders that the host opened, which it names by their paths: how many.
fn find_folders(preopens: *const std.process.Preopens, folders: *[folders_max]Host.Folder) usize {
    var count: usize = 0;
    for (preopens.map.keys()) |name| {
        // The streams have no path. Ziggy's and this one's host give absolute ones.
        if (name.len == 0 or name[0] != '/') continue;
        if (count == folders.len) break;
        const resource = preopens.get(name).?;
        folders[count] = .{ .path = std.mem.trimEnd(u8, name, "/"), .dir = resource.dir };
        count += 1;
    }
    return count;
}

/// Hands the server the next message, or reads what the editor sends next, and waits for it:
/// false at its end.
fn take_turn(server: *Server, inbox: *Inbox, io: std.Io) !bool {
    switch (inbox.next()) {
        .message => |json| try server.receive(json, .now(io, .awake)),
        .too_long => |bytes| try server.refuse_too_long(bytes),
        .no_header => try server.refuse_headerless(),
        .none => {
            const space = inbox.free_space();
            assert(space.len > 0);
            const input: std.Io.File = .stdin();
            const count = input.readStreaming(io, &.{space}) catch |failure| switch (failure) {
                error.EndOfStream => return false,
                else => |other| return other,
            };
            inbox.received(count);
        },
    }
    return true;
}

/// A stream that gets one slice with each write: with more, VS Code's host (wasm-wasi-core
/// 1.0.4) writes the wrong bytes.
const Output = struct {
    io: std.Io,
    file: std.Io.File,
    interface: std.Io.Writer,

    fn init(io: std.Io, file: std.Io.File, buffer: []u8) Output {
        return .{
            .io = io,
            .file = file,
            .interface = .{ .vtable = &.{ .drain = drain }, .buffer = buffer },
        };
    }

    fn drain(
        writer: *std.Io.Writer,
        data: []const []const u8,
        splat: usize,
    ) std.Io.Writer.Error!usize {
        const output: *Output = @alignCast(@fieldParentPtr("interface", writer));
        try output.write(writer.buffered());
        writer.end = 0;
        var count: usize = 0;
        for (data[0 .. data.len - 1]) |bytes| {
            try output.write(bytes);
            count += bytes.len;
        }
        const pattern = data[data.len - 1];
        for (0..splat) |_| {
            try output.write(pattern);
            count += pattern.len;
        }
        return count;
    }

    fn write(output: *Output, bytes: []const u8) std.Io.Writer.Error!void {
        output.file.writeStreamingAll(output.io, bytes) catch return error.WriteFailed;
    }
};
