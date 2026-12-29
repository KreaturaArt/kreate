//! Comma-separated values (RFC 4180), as spreadsheets write and read them: rows of cells, one
//! with a comma, a quote or a line break in quotes.
//!
//! A spreadsheet runs a cell that starts with `=`, `+`, `-` or `@` as a formula, so such a cell
//! is written with a `'` before it, and a read takes that off again. One that has the `'` of
//! its own gets another.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const kreate_data = @import("kreate_data");

const Diagnostic = kreate_data.Diagnostic;

pub const byte_order_mark = "\xef\xbb\xbf";
const row_end = "\r\n";

/// What a row has at most, a translator's own columns among them.
pub const cells_max = 256;

/// The separators of the spreadsheets: a comma, and where that is the decimal sign another.
const separators = ",;\t";

pub fn write_row(cells: []const []const u8, writer: *Writer) Writer.Error!void {
    assert(cells.len > 0 and cells.len <= cells_max);
    for (cells, 0..) |cell, index| {
        if (index > 0) try writer.writeByte(',');
        try write_cell(cell, writer);
    }
    try writer.writeAll(row_end);
}

fn write_cell(cell: []const u8, writer: *Writer) Writer.Error!void {
    const guard = if (is_formula(cell)) "'" else "";
    // Some readers cut the spaces around a cell.
    const is_spaced = std.mem.trim(u8, cell, " ").len < cell.len;
    if (!is_spaced and std.mem.indexOfAny(u8, cell, separators ++ "\"\r\n") == null) {
        return writer.print("{s}{s}", .{ guard, cell });
    }
    try writer.print("\"{s}", .{guard});
    for (cell) |byte| try writer.writeAll(if (byte == '"') "\"\"" else &.{byte});
    try writer.writeByte('"');
}

/// Whether a spreadsheet runs `cell`, or would without the `'` before it.
fn is_formula(cell: []const u8) bool {
    const text = std.mem.trimStart(u8, cell, "'");
    if (text.len == 0) return false;
    return switch (text[0]) {
        '=', '+', '-', '@' => true,
        else => false,
    };
}

pub const Row = struct {
    /// Where it starts in the file, from 1. A cell may have several lines.
    line: u32,
    offset: u32,
    cells: []const []const u8,
};

pub const Error = Allocator.Error || error{
    /// It isn't CSV: the diagnostic says where and why.
    CatalogInvalid,
};

/// Reads rows of cells, which it allocates from an arena its caller frees.
pub const Reader = struct {
    arena: Allocator,
    path: []const u8,
    /// UTF-8.
    source: []const u8,
    diagnostic: *Diagnostic,
    separator: u8,
    index: u32,
    line: u32 = 1,

    pub fn init(
        arena: Allocator,
        path: []const u8,
        source: []const u8,
        diagnostic: *Diagnostic,
    ) Reader {
        assert(path.len > 0 and source.len <= std.math.maxInt(u32));
        const has_mark = std.mem.startsWith(u8, source, byte_order_mark);
        return .{
            .arena = arena,
            .path = path,
            .source = source,
            .diagnostic = diagnostic,
            .separator = separator_of(source),
            .index = if (has_mark) byte_order_mark.len else 0,
        };
    }

    pub fn fail(
        reader: *Reader,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{CatalogInvalid} {
        reader.diagnostic.set(reader.path, reader.source, offset, format, arguments);
        return error.CatalogInvalid;
    }

    /// The next row, or null after the last. An empty line is a row of one empty cell.
    pub fn next(reader: *Reader) Error!?Row {
        if (reader.index == reader.source.len) return null;
        const line = reader.line;
        const offset = reader.index;
        var cells: std.ArrayList([]const u8) = .empty;
        for (0..cells_max) |_| {
            try cells.append(reader.arena, unguarded(try reader.read_cell()));
            const rest = reader.source[reader.index..];
            if (rest.len > 0 and rest[0] == reader.separator) {
                reader.index += 1;
                continue;
            }
            const end: u32 = if (rest.len == 0) 0 else if (rest[0] == '\n') 1 else row_end.len;
            assert(std.mem.startsWith(u8, rest, row_end) or end < row_end.len);
            reader.index += end;
            reader.line += @intFromBool(end > 0);
            return .{ .line = line, .offset = offset, .cells = cells.items };
        }
        return reader.fail(offset, "a row has at most {d} cells", .{cells_max});
    }

    /// The cell at the index, which then stands at what ends it.
    fn read_cell(reader: *Reader) Error![]const u8 {
        const start = reader.index;
        const rest = reader.source[start..];
        if (rest.len > 0 and rest[0] == '"') return reader.read_quoted();
        for (rest) |byte| {
            if (byte == '"') {
                const text = "a '\"' in a cell that doesn't start with one";
                return reader.fail(reader.index, text, .{});
            }
            if (reader.is_end()) break;
            reader.index += 1;
        }
        assert(reader.is_end());
        return reader.source[start..reader.index];
    }

    fn read_quoted(reader: *Reader) Error![]const u8 {
        const start = reader.index;
        assert(reader.source[start] == '"');
        reader.index += 1;
        var cell: std.ArrayList(u8) = .empty;
        while (reader.index < reader.source.len) {
            const rest = reader.source[reader.index..];
            const end = std.mem.indexOfScalar(u8, rest, '"') orelse break;
            // A tool may write a break in a cell as it ends its rows.
            var lines = std.mem.splitSequence(u8, rest[0..end], row_end);
            try cell.appendSlice(reader.arena, lines.first());
            while (lines.next()) |line| {
                try cell.append(reader.arena, '\n');
                try cell.appendSlice(reader.arena, line);
            }
            reader.line += @intCast(std.mem.count(u8, rest[0..end], "\n"));
            reader.index += @intCast(end + 1);
            if (reader.is_end()) return cell.items;
            if (reader.source[reader.index] != '"') {
                return reader.fail(reader.index, "a cell goes on after the '\"' that ends it", .{});
            }
            try cell.append(reader.arena, '"');
            reader.index += 1;
        }
        return reader.fail(start, "a cell that doesn't end: no '\"' closes it", .{});
    }

    /// Whether a cell ends at the index.
    fn is_end(reader: *const Reader) bool {
        const rest = reader.source[reader.index..];
        if (rest.len == 0 or rest[0] == reader.separator or rest[0] == '\n') return true;
        return std.mem.startsWith(u8, rest, row_end);
    }
};

/// What separates the cells of `source`: the first separator of its first row, outside quotes.
fn separator_of(source: []const u8) u8 {
    var is_quoted = false;
    for (source) |byte| {
        if (byte == '"') is_quoted = !is_quoted;
        if (is_quoted) continue;
        if (byte == '\n') break;
        if (std.mem.indexOfScalar(u8, separators, byte) != null) return byte;
    }
    return separators[0];
}

fn unguarded(cell: []const u8) []const u8 {
    return if (cell.len > 0 and cell[0] == '\'' and is_formula(cell)) cell[1..] else cell;
}
