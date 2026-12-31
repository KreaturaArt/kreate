//! What `kreate voice` writes for an actor (spec §10.6): the takes of one speaker's lines as a
//! CSV file, in the order the lines stand in the story's files.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const compiler = @import("compiler");
const kreate = @import("kreate");

const csv = compiler.csv;
const Row = kreate.voice.Row;
const Unit = compiler.translation_units.Unit;
const Units = compiler.translation_units.Units;

pub const Voice = struct {
    units: *const Units,
    /// Each unit's line of the lock file.
    lines: []const *const compiler.line_lock.Line,
    /// Sorted.
    rows: []const Row,
    /// Whether the takes are in another language than the story is written in.
    has_source: bool,
};

const Column = enum {
    /// The name of the recording's file, without its ending. A row without one is no take.
    take,
    /// The words.
    text,
    tone,
    /// The line as it is written in the story, for the takes of another language.
    source,
    /// What the story says of the line (§10.4).
    about,
    file,
};
const columns_count = std.meta.fieldNames(Column).len;

const about_free = "without a take: it prints a value that no recording has, […]";
const about_too_many = std.fmt.comptimePrint(
    "without a take: it has more than {d}, too many to list",
    .{kreate.voice.takes_per_line_max},
);
const about_glue = "the next line goes on from it, without a break";

/// The rows in the order their lines stand in the files, a line's as they were.
pub fn sorted(
    arena: Allocator,
    units: *const Units,
    rows: []const Row,
) Allocator.Error![]const Row {
    const result = try arena.dupe(Row, rows);
    std.mem.sort(Row, result, units, stands_before);
    assert(result.len == rows.len);
    return result;
}

fn stands_before(units: *const Units, left: Row, right: Row) bool {
    const left_at = units.list[left.unit].at;
    const right_at = units.list[right.unit].at;
    if (left_at.file != right_at.file) return left_at.file < right_at.file;
    if (left_at.line != right_at.line) return left_at.line < right_at.line;
    return left_at.column < right_at.column;
}

/// The file of the takes of `speaker`, a character's record, or `none` for the narration;
/// null when it has none.
pub fn of_speaker(
    arena: Allocator,
    voice: *const Voice,
    speaker: u32,
) Allocator.Error!?[]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    var count: u32 = 0;
    for (voice.rows) |*row| {
        if (voice.units.list[row.unit].speaker != speaker) continue;
        if (count == 0) write_header(voice, &text.writer) catch return error.OutOfMemory;
        try write_take(arena, voice, row, &text.writer);
        count += 1;
    }
    if (count == 0) return null;
    assert(text.written().len > csv.byte_order_mark.len);
    return text.written();
}

fn write_header(voice: *const Voice, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    // Without it, spreadsheets read the bytes as another encoding.
    try writer.writeAll(csv.byte_order_mark);
    var names: std.EnumArray(Column, []const u8) = undefined;
    for (std.enums.values(Column)) |column| names.set(column, @tagName(column));
    try write_cells(voice, &names, writer);
}

fn write_take(
    arena: Allocator,
    voice: *const Voice,
    row: *const Row,
    writer: *std.Io.Writer,
) Allocator.Error!void {
    const unit = &voice.units.list[row.unit];
    const id = voice.lines[row.unit].id.text();
    const take = if (row.kind == .take)
        try std.mem.concat(arena, u8, &.{ id, row.suffix })
    else
        "";
    const place = .{ voice.units.linked.files[unit.at.file].path, unit.at.line };
    const cells: std.EnumArray(Column, []const u8) = .init(.{
        .take = take,
        .text = row.text,
        .tone = unit.tone,
        .source = unit.forms[0],
        .about = try about_of(arena, voice, row),
        .file = try std.fmt.allocPrint(arena, "{s}:{d}", place),
    });
    write_cells(voice, &cells, writer) catch return error.OutOfMemory;
}

fn write_cells(
    voice: *const Voice,
    cells: *const std.EnumArray(Column, []const u8),
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    var shown: [columns_count][]const u8 = undefined;
    var count: u32 = 0;
    for (std.enums.values(Column)) |column| {
        if (column == .source and !voice.has_source) continue;
        shown[count] = cells.get(column);
        count += 1;
    }
    try csv.write_row(shown[0..count], writer);
}

fn about_of(arena: Allocator, voice: *const Voice, row: *const Row) Allocator.Error![]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    switch (row.kind) {
        .take => {},
        .free => try list.append(arena, about_free),
        .too_many => try list.append(arena, about_too_many),
    }
    const unit: *const Unit = &voice.units.list[row.unit];
    try list.appendSlice(arena, try compiler.catalog_comments.of(arena, voice.units, unit, null));
    if (row.glue) try list.append(arena, about_glue);
    return std.mem.join(arena, "\n", list.items);
}
