//! The numbers of the story that plays (spec §11.4.7), as `kreate stats` has them: counted anew
//! for each link and each change of the languages' files, as long as fizzy shows them. They are in
//! the language that the story is played in too, if its texts have their line IDs.

const std = @import("std");
const assert = std.debug.assert;
const cli = @import("kreate_cli");
const boundary = @import("../boundary.zig");
const Link = @import("stage.zig").Link;
const Sheet = @import("tray.zig").Sheet;

const Arena = std.heap.ArenaAllocator;
const Numbers = cli.story_numbers.Numbers;
const Rows = Sheet(boundary.NumberRow);
const Tables = cli.story_numbers.Tables;

/// The longest code of a language.
const code_bytes_max = 64;

/// It must stay where it is.
pub const Census = struct {
    io: std.Io,
    /// Whether fizzy shows them.
    is_wanted: bool,
    /// Something changed since they were counted.
    is_stale: bool,
    /// Of the link that they were counted on.
    link_number: u64,
    code_memory: [code_bytes_max]u8,
    code_len: u32,
    /// The folder whose numbers are shown, empty for the whole story.
    folder_memory: [boundary.words_bytes_max]u8,
    folder_len: u32,

    pub fn init(census: *Census, io: std.Io) void {
        census.io = io;
        census.is_wanted = false;
        census.is_stale = true;
        census.link_number = 0;
        census.code_len = 0;
        census.folder_len = 0;
    }

    pub fn obey(census: *Census, play: *const boundary.Play) void {
        assert(play.order == .count);
        const folder = play.words.slice();
        @memcpy(census.folder_memory[0..folder.len], folder);
        census.folder_len = @intCast(folder.len);
        census.is_wanted = play.number != 0;
        census.is_stale = true;
    }

    /// A file of the story's may have changed on the disk.
    pub fn hear(census: *Census) void {
        census.is_stale = true;
    }

    /// Whether there is something to count: `link` is the story as it is written, or null while
    /// it doesn't link or isn't linked yet, and `code` the language it is played in.
    pub fn is_due(census: *const Census, link: ?*const Link, code: []const u8) bool {
        if (!census.is_wanted) return false;
        const newest = link orelse return false;
        return census.is_stale or census.link_number != newest.number or
            !std.mem.eql(u8, census.code_memory[0..census.code_len], code);
    }

    /// Counts the story at `path`, and puts what it finds in `memory`.
    pub fn count(
        census: *Census,
        path: []const u8,
        link: *const Link,
        code: []const u8,
        memory: []align(8) u8,
    ) boundary.Numbers {
        assert(census.is_due(link, code));
        census.is_stale = false;
        census.link_number = link.number;
        census.code_len = @intCast(@min(code.len, code_bytes_max));
        @memcpy(census.code_memory[0..census.code_len], code[0..census.code_len]);
        var rows: Rows = .init(memory);
        return census.count_into(path, link, code, &rows) catch .{
            .message = .of("There is no memory to count the story."),
        };
    }

    fn count_into(
        census: *const Census,
        path: []const u8,
        link: *const Link,
        code: []const u8,
        rows: *Rows,
    ) !boundary.Numbers {
        var arena_state: Arena = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var said: std.Io.Writer.Allocating = .init(arena);
        const context: cli.Context = .{
            .io = census.io,
            .arena = arena,
            .gpa = std.heap.smp_allocator,
            .cwd = .cwd(),
            .out = &said.writer,
            .err = &said.writer,
        };
        const run = cli.story_numbers.count;
        const asked: ?[]const u8 = if (code.len == 0) null else code;
        const numbers = run(&context, path, &link.linking, asked) catch |failure| numbers: {
            if (failure == error.OutOfMemory or asked == null) return error.OutOfMemory;
            // The story's own can be counted, whatever is wrong with the language.
            break :numbers try run(&context, path, &link.linking, null);
        };
        const folder = census.folder_memory[0..census.folder_len];
        const tables = try cli.story_numbers.tables_of(arena, &numbers, folder);
        try add_tables(rows, &tables, &numbers, arena);
        var declared: std.Io.Writer.Allocating = .init(arena);
        try cli.story_numbers.write_declared(&declared.writer, &tables.declared);
        const list = rows.list();
        return .{
            .first = list.ptr,
            .len = list.len,
            .declared = try rows.copy(declared.written()),
            .language = try rows.copy(numbers.code orelse ""),
            .folder = try rows.copy(folder),
            .message = try rows.copy(first_line(said.written())),
        };
    }
};

fn add_tables(
    rows: *Rows,
    tables: *const Tables,
    numbers: *const Numbers,
    arena: std.mem.Allocator,
) !void {
    const kinds = [_]boundary.NumberKind{ .group, .speaker, .folder };
    for (&tables.list, kinds) |*table, kind| {
        // The folders begin with the story's own.
        if (kind == .folder) {
            const whole = try cli.story_numbers.tables_of(arena, numbers, "");
            const lines = whole.list[0].lines;
            try rows.add(try row_of(rows, .folder, "", &lines[lines.len - 1].row));
        }
        for (table.lines, 1..) |*line, number| {
            const is_total = kind == .group and number == table.lines.len;
            const own: boundary.NumberKind = if (is_total) .total else kind;
            try rows.add(try row_of(rows, own, line.name, &line.row));
        }
    }
}

fn row_of(
    rows: *Rows,
    kind: boundary.NumberKind,
    name: []const u8,
    row: anytype,
) !boundary.NumberRow {
    return .{
        .name = try rows.copy(name),
        .texts = row.source.texts,
        .words = row.source.count.words,
        .characters = row.source.count.characters,
        .percent_translated = row.percent_done(),
        .words_translated = row.translation.words,
        .characters_translated = row.translation.characters,
        .kind = kind,
    };
}

/// Without the command's name before it.
fn first_line(said: []const u8) []const u8 {
    const end = std.mem.indexOfScalar(u8, said, '\n') orelse said.len;
    const line = said[0..end];
    return std.mem.cutPrefix(u8, line, "kreate: ") orelse line;
}
