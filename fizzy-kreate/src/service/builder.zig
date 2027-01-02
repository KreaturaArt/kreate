//! Writes the story's bundle for a game to load, as `kreate build` does (spec §11.4.1), by the same
//! code: from the files on the disk, to the place beside the story's folder or script.

const std = @import("std");
const assert = std.debug.assert;
const cli = @import("kreate_cli");
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");
const Sheet = @import("tray.zig").Sheet;

const Allocator = std.mem.Allocator;
const Arena = std.heap.ArenaAllocator;
const Found = boundary.Found;
const Io = std.Io;
const Rows = Sheet(boundary.Row);
const Server = lsp_server.Server;
const documents_max = lsp_server.limits.documents_max;

const Error = error{ NoRoom, OutOfMemory };

/// Builds the server's open story of the number `story`. What the message says is a line each, the
/// first of them for a person who reads only one.
pub fn build(io: Io, server: *const Server, story: u32, strict: bool, rows: *Rows) Error!Found {
    var arena_state: Arena = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var said: Io.Writer.Allocating = .init(arena);
    if (try unsaved(io, server, story, arena)) |path| {
        const format = "Not built: {s} has changes that aren't saved.";
        said.writer.print(format, .{std.fs.path.basename(path)}) catch return error.OutOfMemory;
        return .{ .message = try rows.copy(said.written()) };
    }
    const root, const name = try place_of(server, story, arena);
    var folder = Io.Dir.cwd().openDir(io, root, .{}) catch |failure| {
        const format = "Not built: '{s}' can't be opened: {t}.";
        said.writer.print(format, .{ root, failure }) catch return error.OutOfMemory;
        return .{ .message = try rows.copy(said.written()) };
    };
    defer folder.close(io);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = std.heap.smp_allocator,
        // The errors name the files from here.
        .cwd = folder,
        .out = &said.writer,
        .err = &said.writer,
    };
    const made = cli.build_story(&context, name, strict);
    const reasons = said.written();
    var message: Io.Writer.Allocating = .init(arena);
    write_message(&message.writer, made, reasons) catch return error.OutOfMemory;
    if (made) |built| try rows.add(.{ .path = try rows.copy(built.file), .kind = .file });
    return .{
        .rows = .{ .first = rows.list().ptr, .len = rows.count },
        .message = try rows.copy(message.written()),
    };
}

fn write_message(
    out: *Io.Writer,
    made: anytype,
    reasons: []const u8,
) Io.Writer.Error!void {
    if (made) |built| {
        try out.print("Built {s}", .{built.file});
        const start = if (built.codes.len == 1) ", with a pack for " else ", with packs for ";
        for (built.codes, 0..) |code, number| {
            try out.print("{s}{s}", .{ if (number == 0) start else ", ", code });
        }
        try out.writeAll(".\n");
    } else {
        assert(reasons.len > 0);
        try out.writeAll("Not built: ");
    }
    try out.writeAll(std.mem.cutPrefix(u8, reasons, "kreate: ") orelse reasons);
}

/// The folder that the story is read from, and its path from there.
fn place_of(
    server: *const Server,
    story: u32,
    arena: Allocator,
) error{OutOfMemory}!struct { []const u8, []const u8 } {
    const place = server.stories.stories[story].place;
    const root = try arena.dupe(u8, place.root);
    if (place.script) |script| return .{ root, try arena.dupe(u8, script) };
    return .{ root, "." };
}

/// The path of an open file of the story whose text the disk doesn't have.
fn unsaved(
    io: Io,
    server: *const Server,
    story: u32,
    arena: Allocator,
) error{OutOfMemory}!?[]const u8 {
    const documents = &server.documents;
    for (0..documents_max) |index| {
        const slot: u32 = @intCast(index);
        if (!documents.documents[slot].is_open) continue;
        if (!server.stories.holds(story, documents, slot)) continue;
        const path = documents.path_of(slot) orelse continue;
        // The build says that a file is too long.
        const text = documents.text_of(slot) orelse continue;
        const limit: Io.Limit = .limited(text.len + 1);
        const saved = Io.Dir.cwd().readFileAlloc(io, path, arena, limit) catch |failure| {
            if (failure == error.OutOfMemory) return error.OutOfMemory;
            return path;
        };
        if (!std.mem.eql(u8, text, saved)) return path;
    }
    return null;
}
