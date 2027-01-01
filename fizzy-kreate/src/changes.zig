//! What the plugin changes in a story's files at a person's word: a name everywhere, and the fix
//! of an error (spec §11.5.7). The service makes the new texts; an open file gets its one through
//! the text editor, where it can be undone, and another one on the disk.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const editor = @import("editor.zig");
const Place = @import("jumps.zig").Place;

const Allocator = std.mem.Allocator;
const Bytes = boundary.Bytes;
const FileText = boundary.FileText;
const calls = boundary.calls;

/// All of a story's script (spec §11.5.9) is less.
const file_bytes_max = 8 * 1024 * 1024;

/// The call that waits for the names to be changed.
var rename_ticket: ?u32 = null;

/// Who asked for the change, a person or an agent: the text editor's history says whose it is.
var renamer: ?sdk.Host.Acting = null;
var fixer: ?sdk.Host.Acting = null;

/// Names what stands at `place` `name`, in every file, and answers `call` when that is done.
pub fn rename(place: *const Place, name: []const u8, call: *sdk.Command.Call) !void {
    const text = editor.text_of(place.path, call.arena) orelse
        return call.fail("the file isn't open", .{});
    if (rename_ticket) |ticket| {
        sdk.host().finishCall(ticket, .{ .failed = "another name was asked for" });
    }
    rename_ticket = call.later();
    renamer = sdk.host().acted();
    send(.rename, place, text, name);
}

/// Fixes the problem at `place` as `title` says.
pub fn fix(place: *const Place, title: []const u8) void {
    const text = editor.text_of(place.path, sdk.host().arena()) orelse
        return tell("The file isn't open any more.");
    fixer = sdk.host().acted();
    send(.fix, place, text, title);
}

fn send(errand: boundary.Errand, place: *const Place, text: []const u8, words: []const u8) void {
    calls.kreate_service_send(errand, &.{
        .path = .of(place.path),
        .text = .of(text),
        .offset = editor.offset_of(text, place.line, place.column),
    }, .of(words));
}

/// Makes the changes that the service has ready.
pub fn receive() void {
    var found: boundary.Found = .empty;
    if (calls.kreate_service_receive(.fix, &found) == .found) {
        if (make(&found, fixer)) |failure| tell(failure);
    }
    if (calls.kreate_service_receive(.rename, &found) != .found) return;
    const ticket = rename_ticket orelse return;
    rename_ticket = null;
    const host = sdk.host();
    if (make(&found, renamer)) |failure| {
        tell(failure);
        return host.finishCall(ticket, .{ .failed = failure });
    }
    const note = found.message.slice();
    const count = found.files.len;
    const said = std.fmt.allocPrint(host.arena(), "Renamed in {d} {s}.{s}{s}", .{
        count,
        if (count == 1) "file" else "files",
        if (note.len == 0) "" else " Mind that ",
        note,
    }) catch "Renamed.";
    tell(said);
    host.finishCall(ticket, .{ .ok = null });
}

/// Shows it for a moment, and keeps it in fizzy's *Output*.
pub fn tell(message: []const u8) void {
    dvui.toast(@src(), .{ .message = message, .timeout = 8_000_000 });
    sdk.host().logLine(.info, "kreate", message);
}

/// Writes the files as `asker`, or says why not.
fn make(found: *const boundary.Found, asker: ?sdk.Host.Acting) ?[]const u8 {
    const host = sdk.host();
    const outer = if (asker) |acting| host.actAgain(acting) else null;
    defer if (outer) |acting| host.endAct(acting);
    const files = found.files.slice();
    if (files.len == 0) {
        return if (found.message.len > 0) found.message.slice() else "There is nothing to change.";
    }
    const outcome = write_all(Fizzy, dvui.io, host.arena(), files);
    const said = switch (outcome) {
        .done => return null,
        .changed => "{s} has changed meanwhile: nothing was written.",
        .failed => "{s} can't be written: the files after it are as they were.",
    };
    const name = std.fs.path.basename(outcome.path());
    var message: std.Io.Writer.Allocating = .init(host.arena());
    var parts = std.mem.splitSequence(u8, said, "{s}");
    message.writer.print("{s}{s}{s}", .{ parts.first(), name, parts.rest() }) catch return said;
    return message.written();
}

/// What `write_all` asks of the editor, which a test has one of its own for.
const Fizzy = struct {
    const text_of = editor.text_of;

    fn write(path: []const u8, text: []const u8, arena: Allocator) bool {
        if (!editor.write(path, text, arena)) return false;
        calls.kreate_service_put(.of(path), .of(text));
        return true;
    }

    fn wrote_to_disk(path: []const u8) void {
        calls.kreate_service_news(.of(path));
    }
};

const Outcome = union(enum) {
    done,
    /// The path of a file that isn't what the service has read.
    changed: []const u8,
    failed: []const u8,

    fn path(outcome: Outcome) []const u8 {
        return switch (outcome) {
            .done => "",
            .changed, .failed => |path_| path_,
        };
    }
};

/// Gives each file its new text, and none if one of them has changed since the service read it.
fn write_all(
    comptime Editor: type,
    io: std.Io,
    arena: Allocator,
    files: []const FileText,
) Outcome {
    assert(files.len > 0);
    for (files) |*file| {
        const path = file.path.slice();
        const text = Editor.text_of(path, arena) orelse
            read(io, path, arena) catch return .{ .changed = path };
        if (boundary.hash_of(text) != file.hash) return .{ .changed = path };
    }
    for (files) |*file| {
        const path = file.path.slice();
        const text = file.text.slice();
        if (Editor.text_of(path, arena) != null) {
            if (!Editor.write(path, text, arena)) return .{ .failed = path };
        } else {
            replace_file(io, path, text) catch return .{ .failed = path };
            Editor.wrote_to_disk(path);
        }
    }
    return .done;
}

fn read(io: std.Io, path: []const u8, arena: Allocator) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(file_bytes_max));
}

/// Writes the file in one step, with the permissions it had.
fn replace_file(io: std.Io, path: []const u8, bytes: []const u8) !void {
    assert(std.fs.path.isAbsolute(path));
    const folder = std.Io.Dir.cwd();
    const stat = try folder.statFile(io, path, .{});
    var atomic = try folder.createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    // Set after the file is made, as the process's mask holds for a new one.
    try atomic.file.setPermissions(io, stat.permissions);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.replace(io);
}

const testing = std.testing;

/// An editor that has one file open.
const Desk = struct {
    var path: []const u8 = "";
    var text: []const u8 = "";
    var written_count: u32 = 0;

    fn text_of(asked: []const u8, _: Allocator) ?[]const u8 {
        return if (std.mem.eql(u8, asked, path)) text else null;
    }

    fn write(asked: []const u8, new: []const u8, _: Allocator) bool {
        assert(std.mem.eql(u8, asked, path));
        text = new;
        return true;
    }

    fn wrote_to_disk(_: []const u8) void {
        written_count += 1;
    }
};

test "an open file is changed in the editor, another one on the disk" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    for ([_][]const u8{ "open.krt", "closed.krt" }) |name| {
        try folder.dir.writeFile(io, .{ .sub_path = name, .data = "var gold = 1\n" });
    }
    const closed = try folder.dir.realPathFileAlloc(io, "closed.krt", arena);
    Desk.path = try folder.dir.realPathFileAlloc(io, "open.krt", arena);
    Desk.text = "var gold = 2\n";
    var files = [_]FileText{
        .{ .path = .of(Desk.path), .text = .of("var coins = 2\n"), .hash = 0 },
        .{ .path = .of(closed), .text = .of("var coins = 1\n"), .hash = 0 },
    };

    // Neither, as one of them isn't what it was.
    files[0].hash = boundary.hash_of(Desk.text);
    try testing.expectEqualStrings(closed, write_all(Desk, io, arena, &files).changed);
    try testing.expectEqualStrings("var gold = 2\n", Desk.text);

    files[1].hash = boundary.hash_of("var gold = 1\n");
    try testing.expectEqual(.done, write_all(Desk, io, arena, &files));
    try testing.expectEqualStrings("var coins = 2\n", Desk.text);
    try testing.expectEqualStrings("var coins = 1\n", try read(io, closed, arena));
    // The open one isn't saved.
    try testing.expectEqualStrings("var gold = 1\n", try read(io, Desk.path, arena));
    try testing.expectEqual(1, Desk.written_count);

    files[0].hash = boundary.hash_of(Desk.text);
    files[1].path = .of(try std.fmt.allocPrint(arena, "{s}.gone", .{closed}));
    try testing.expect(write_all(Desk, io, arena, &files) == .changed);
}
