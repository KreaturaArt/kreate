//! What is wrong with the open stories and what is worth knowing of them, as the language server
//! says it, one list for each file (spec §11.5.5), and the TODOs in their comments, which are
//! the plugin's own (§11.6.4). It is shown as one list of rows.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");
const Clerk = @import("clerk.zig").Clerk;
const files_module = @import("files.zig");
const Sheet = @import("tray.zig").Sheet;
const wire = @import("wire.zig");

const Row = boundary.Row;
const RowKind = boundary.RowKind;
const Rows = Sheet(Row);
const TextStore = lsp_server.TextStore;
const Timestamp = std.Io.Timestamp;
const path_bytes_max = lsp_server.limits.uri_bytes_max;

/// The files that have a list: the errors are of 256 at most (spec §13.1).
const files_max: u32 = 1024;
const lists_bytes_max: u32 = 8 * 1024 * 1024;
const uris_bytes_max: u32 = 256 * 1024;

const no_place: wire.Position = .{ .line = 0, .character = 0 };

/// It must stay where it is.
pub const Board = struct {
    /// Something changed since it was shown.
    is_new: bool,
    is_used: [files_max]bool,
    uris: TextStore(files_max),
    /// The server's message for each.
    lists: TextStore(files_max),
    uris_memory: [uris_bytes_max]u8,
    lists_memory: [lists_bytes_max]u8,

    pub fn init(board: *Board) void {
        board.is_new = false;
        board.is_used = @splat(false);
        board.uris = .init(&board.uris_memory);
        board.lists = .init(&board.lists_memory);
    }

    /// Takes the server's list for a file, `json` as it was sent, or its empty one.
    pub fn put(board: *Board, uri: []const u8, has_some: bool, json: []const u8) void {
        assert(uri.len > 0 and json.len > 0);
        board.is_new = true;
        const slot = board.slot_of(uri) orelse return;
        if (has_some) {
            // Of more than there is room for, the old list stands.
            board.uris.put(slot, uri) catch return;
            board.lists.put(slot, json) catch return;
            board.is_used[slot] = true;
        } else {
            board.uris.remove(slot);
            board.lists.remove(slot);
            board.is_used[slot] = false;
        }
    }

    /// The slot of the file, or a free one.
    fn slot_of(board: *const Board, uri: []const u8) ?u32 {
        for (board.is_used, 0..) |is_used, slot| {
            if (is_used and std.mem.eql(u8, board.uris.get(@intCast(slot)), uri)) {
                return @intCast(slot);
            }
        }
        const free = std.mem.indexOfScalar(bool, &board.is_used, false) orelse return null;
        return @intCast(free);
    }

    /// Lays all of it on the counter.
    pub fn show(board: *Board, clerk: *Clerk, now: Timestamp) void {
        board.is_new = false;
        var rows: Rows = .init(clerk.counter.start_problems());
        for (board.is_used, 0..) |is_used, slot| {
            if (!is_used) continue;
            const before = clerk.arena.end_index;
            defer clerk.arena.end_index = before;
            board.add_list(clerk, &rows, @intCast(slot), now) catch break;
        }
        add_todos(clerk, &rows) catch {};
        std.mem.sort(Row, rows.list(), {}, comes_before);
        clerk.counter.finish_problems(.{
            .rows = .{ .first = rows.list().ptr, .len = rows.count },
        });
        // The fixes were asked for, and changed nothing.
        board.is_new = false;
    }

    pub fn show_nothing(board: *Board, clerk: *Clerk) void {
        assert(!board.is_new);
        _ = clerk.counter.start_problems();
        clerk.counter.finish_problems(.empty);
    }

    fn add_list(
        board: *Board,
        clerk: *Clerk,
        rows: *Rows,
        slot: u32,
        now: Timestamp,
    ) error{NoRoom}!void {
        const arena = clerk.arena.allocator();
        const uri = arena.dupe(u8, board.uris.get(slot)) catch return;
        const head = wire.read_head(arena, board.lists.get(slot)) orelse return;
        const list = wire.read(wire.Published, arena, head.params orelse return) orelse return;
        var buffer: [path_bytes_max]u8 = undefined;
        const path = wire.path_of(uri, &buffer) orelse return;
        const first = rows.count;
        var has_failure = false;
        for (list.diagnostics) |*item| {
            const is_failure = item.severity <= 2;
            has_failure = has_failure or is_failure;
            try rows.add(.{
                .path = try rows.copy_path(path),
                .line = item.range.start.line,
                .column = item.range.start.character,
                .text = try rows.copy(item.message),
                .code = try rows.copy(item.code),
                .kind = if (is_failure) .failure else .information,
            });
        }
        if (has_failure) try add_fixes(clerk, rows, first, uri, now);
    }

    /// Adds the titles of the fixes of an open file's errors to its rows, from `first` on.
    fn add_fixes(
        clerk: *Clerk,
        rows: *Rows,
        first: u32,
        uri: []const u8,
        now: Timestamp,
    ) error{NoRoom}!void {
        const server = &clerk.server;
        const slot = server.documents.find(uri) orelse return;
        const story = server.stories.find(&server.documents, slot) orelse return;
        // It links soon, and there is another list then: asking would link it for every letter.
        if (server.stories.stories[story].changed_at != null) return;
        const all: wire.Range = .{
            .start = no_place,
            .end = .{ .line = std.math.maxInt(i32), .character = 0 },
        };
        clerk.send(wire.write_fixes, .{ clerk.next_id(), uri, all }, now);
        const arena = clerk.arena.allocator();
        const result = clerk.result orelse return;
        const actions = wire.read([]const wire.Action, arena, result) orelse return;
        for (rows.list()[first..]) |*row| {
            if (row.kind != .failure) continue;
            var titles: std.Io.Writer.Allocating = .init(arena);
            for (actions) |*action| {
                if (action.edit == null or !is_of(action, row)) continue;
                titles.writer.print("{s}\n", .{action.title}) catch return;
            }
            row.fixes = try rows.copy(titles.written());
        }
    }
};

/// Whether `action` is a fix of the problem in `row`.
pub fn is_of(action: *const wire.Action, row: *const Row) bool {
    for (action.diagnostics) |*item| {
        const start = item.range.start;
        if (start.line != row.line or start.character != row.column) continue;
        if (std.mem.eql(u8, item.message, row.text.slice())) return true;
    }
    return false;
}

/// Adds the comments that begin with `TODO`.
fn add_todos(clerk: *Clerk, rows: *Rows) error{NoRoom}!void {
    var files: files_module.Files = .{ .server = &clerk.server };
    var buffer: [path_bytes_max]u8 = undefined;
    while (files.next()) |file| {
        if (std.mem.indexOf(u8, file.text, "TODO") == null) continue;
        const path = join(&buffer, file.root, file.path) orelse continue;
        var lines = std.mem.splitScalar(u8, file.text, '\n');
        var number: u32 = 0;
        while (lines.next()) |line| : (number += 1) {
            const start = todo_in(line) orelse continue;
            try rows.add(.{
                .path = try rows.copy_path(path),
                .line = number,
                .column = start,
                .text = try rows.copy(std.mem.trimEnd(u8, line[start..], " \r")),
                .kind = .todo,
            });
        }
    }
}

/// The path of a story's file as fizzy writes it.
pub fn join(buffer: []u8, root: []const u8, path: []const u8) ?[]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    const separator = if (std.mem.endsWith(u8, root, "/")) "" else "/";
    writer.print("{s}{s}{s}", .{ root, separator, path }) catch return null;
    const joined = writer.buffered();
    if (@import("builtin").os.tag == .windows) std.mem.replaceScalar(u8, joined, '/', '\\');
    return joined;
}

/// Where the comment of `line` says `TODO`, if that is its first word.
fn todo_in(line: []const u8) ?u32 {
    var from: usize = 0;
    // Each turn goes on after a `//`.
    while (std.mem.indexOfPos(u8, line, from, "//")) |slashes| {
        const is_comment = slashes == 0 or line[slashes - 1] == ' ' or line[slashes - 1] == '\t';
        var start = slashes + 2;
        from = start;
        while (start < line.len and (line[start] == '/' or line[start] == '!')) start += 1;
        while (start < line.len and line[start] == ' ') start += 1;
        if (!is_comment or !std.mem.startsWith(u8, line[start..], "TODO")) continue;
        const end = start + "TODO".len;
        if (end < line.len and std.ascii.isAlphanumeric(line[end])) continue;
        return @intCast(start);
    }
    return null;
}

/// Errors, then what is worth knowing, then the TODOs, each by its place.
fn comes_before(_: void, a: Row, b: Row) bool {
    if (a.kind != b.kind) return @backingInt(a.kind) < @backingInt(b.kind);
    const order = std.mem.order(u8, a.path.slice(), b.path.slice());
    if (order != .eq) return order == .lt;
    if (a.line != b.line) return a.line < b.line;
    return a.column < b.column;
}

const testing = std.testing;

test "a comment that begins with TODO" {
    const cases = [_]struct { []const u8, ?u32 }{
        .{ "// TODO: the storm", 3 },
        .{ "    //TODO the storm", 6 },
        .{ "/// TODO", 4 },
        .{ "    set day += 1 // TODO: why?", 20 },
        .{ "    set url = \"http://a\" // TODO", 28 },
        .{ "// Is it a TODO?", null },
        .{ "// TODOS", null },
        .{ "| TODO", null },
        .{ "", null },
        .{ "//", null },
    };
    for (cases) |case| try testing.expectEqual(case[1], todo_in(case[0]));
}
