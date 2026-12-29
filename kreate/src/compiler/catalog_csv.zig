//! A language's catalog as a CSV file (spec §10.3.10), for a spreadsheet: what `kreate export
//! --format csv` writes, and what `kreate import` reads of the one that comes back.
//!
//! A row is an entry, and the first row names the columns. A read finds them by their names, so
//! a sheet may have them in another order, with others between them.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const catalog_import = @import("catalog_import.zig");
const catalog_plural = @import("catalog_plural.zig");
const csv = @import("csv.zig");
const po = @import("po.zig");
const po_read = @import("po_read.zig");

const limits = core.limits;
const Entry = po.Entry;
const Language = core.languages.Language;
const Remark = catalog_import.Remark;

const Column = enum {
    /// The line ID.
    id,
    source,
    translation,
    state,
    /// What a fuzzy translation was made from.
    previous,
    /// The translator's own.
    comments,
    /// What the story says of the text (§10.4).
    about,
    file,

    /// Without it, a row can't be read as an entry.
    fn is_needed(column: Column) bool {
        return switch (column) {
            .id, .source, .translation, .state => true,
            .previous, .comments, .about, .file => false,
        };
    }
};
const columns_count = std.meta.fieldNames(Column).len;

const State = enum { new, translated, fuzzy };

/// Writes `entries`, the catalog of `target`, of a story in the language `source_code`.
pub fn write(
    arena: Allocator,
    entries: []const Entry,
    source_code: []const u8,
    target: *const catalog.Target,
    writer: *std.Io.Writer,
) (Allocator.Error || std.Io.Writer.Error)!void {
    assert(entries.len > 0 and entries[0].is_header());
    // The link takes only the languages kreate has.
    const language = Language.find(source_code) catch unreachable;
    // Without it, spreadsheets read the bytes as another encoding.
    try writer.writeAll(csv.byte_order_mark);
    var names: [columns_count][]const u8 = undefined;
    for (&names, std.enums.values(Column)) |*name, column| {
        name.* = switch (column) {
            .source => try std.fmt.allocPrint(arena, "source ({s})", .{source_code}),
            .translation => try std.fmt.allocPrint(arena, "translation ({s})", .{target.code}),
            else => @tagName(column),
        };
    }
    try csv.write_row(&names, writer);
    for (entries[1..]) |*entry| {
        assert(!entry.is_header());
        const cells = try cells_of(arena, entry, language, target.language);
        try csv.write_row(&cells.values, writer);
    }
}

fn cells_of(
    arena: Allocator,
    entry: *const Entry,
    source_language: Language,
    language: Language,
) Allocator.Error!std.EnumArray(Column, []const u8) {
    const state: State = if (entry.is_fuzzy())
        .fuzzy
    else if (entry.is_translated())
        .translated
    else
        .new;
    var previous: []const u8 = "";
    if (entry.previous) |source| {
        // A catalog doesn't say what the number of its plurals was.
        var numbered = source;
        numbered.number = entry.source.number;
        previous = try catalog_plural.source_text(arena, &numbered, source_language);
    }
    return .init(.{
        .id = entry.source.context.?,
        .source = try catalog_plural.source_text(arena, &entry.source, source_language),
        .translation = try catalog_plural.translation_text(arena, entry, language),
        .state = @tagName(state),
        .previous = previous,
        .comments = try std.mem.join(arena, "\n", entry.comments),
        .about = try std.mem.join(arena, "\n", entry.extracted),
        .file = try std.mem.join(arena, "\n", entry.references),
    });
}

/// Reads `source`, the file at `path`, a catalog of `target`.
pub fn read(
    arena: Allocator,
    path: []const u8,
    source: []const u8,
    target: *const catalog.Target,
    diagnostic: *kreate_data.Diagnostic,
) po_read.Error!catalog_import.Returned {
    try po_read.check_bytes(path, source, diagnostic);
    var reader: Reader = .{
        .rows = .init(arena, path, source, diagnostic),
        .target = target,
    };
    const header = try reader.rows.next() orelse csv.Row{ .line = 1, .offset = 0, .cells = &.{} };
    try reader.read_names(&header);
    var entries: std.ArrayList(Entry) = .empty;
    var faults: std.ArrayList(Remark) = .empty;
    // Each row takes bytes of the file.
    while (try reader.rows.next()) |row| {
        const has_id = std.mem.trim(u8, reader.text_at(&row, .id), " ").len > 0;
        // One of a sheet's own, a heading or a note.
        if (!has_id and reader.text_at(&row, .translation).len == 0) continue;
        if (entries.items.len + faults.items.len == limits.translation_units_max) {
            return reader.rows.fail(row.offset, "a catalog holds at most {d} entries", .{
                limits.translation_units_max,
            });
        }
        switch (try reader.read_entry(&row, header.cells.len)) {
            .entry => |entry| try entries.append(arena, entry),
            .fault => |fault| try faults.append(arena, fault),
        }
    }
    return .{
        .entries = entries.items,
        .faults = faults.items,
        .has_comments = reader.places.get(.comments) != null,
    };
}

const Reader = struct {
    rows: csv.Reader,
    target: *const catalog.Target,
    /// Where a row has each column, if it does.
    places: std.EnumArray(Column, ?u32) = .initFill(null),

    fn read_names(reader: *Reader, header: *const csv.Row) po_read.Error!void {
        for (header.cells, 0..) |cell, index| {
            const named = std.mem.trim(u8, cell, " ");
            const name_end = std.mem.indexOf(u8, named, " (") orelse named.len;
            const column = column_of(named[0..name_end]) orelse continue;
            if (reader.places.get(column) != null) {
                return reader.rows.fail(header.offset, "two columns are named '{t}'", .{column});
            }
            reader.places.set(column, @intCast(index));
            if (column != .translation or name_end == named.len) continue;
            const code = std.mem.trim(u8, named[name_end..], " ()");
            if (catalog_import.is_same_language(code, reader.target.code)) continue;
            return reader.rows.fail(header.offset, "a catalog of '{s}', not of '{s}'", .{
                code, reader.target.code,
            });
        }
        for (std.enums.values(Column)) |column| {
            if (!column.is_needed() or reader.places.get(column) != null) continue;
            return reader.rows.fail(header.offset, "no column of the first row is named " ++
                "'{t}'", .{column});
        }
    }

    const Found = union(enum) { entry: Entry, fault: Remark };

    /// The entry of `row`, in a file whose rows have `cells_count` cells.
    fn read_entry(
        reader: *Reader,
        row: *const csv.Row,
        cells_count: usize,
    ) po_read.Error!Found {
        for (row.cells, 0..) |cell, index| {
            if (index < cells_count or cell.len == 0) continue;
            return reader.rows.fail(row.offset, "a row of {d} cells, where the first has {d}: " ++
                "a '{c}' of a text needs quotes around the cell", .{
                row.cells.len, cells_count, reader.rows.separator,
            });
        }
        assert(cells_count > 0);
        const arena = reader.rows.arena;
        const state = std.mem.trim(u8, reader.text_at(row, .state), " ");
        const id = std.mem.trim(u8, reader.text_at(row, .id), " ");
        const given: catalog_plural.Given = .{
            .context = id,
            .source = reader.text_at(row, .source),
            .translation = reader.text_at(row, .translation),
        };
        var fault: []const u8 = undefined;
        const language = reader.target.language;
        if (id.len == 0) {
            fault = "no line ID";
        } else if (is_state(state)) switch (try catalog_plural.read(arena, &given, language)) {
            .good => |good| return .{ .entry = .{
                .comments = try lines_of(arena, reader.text_at(row, .comments)),
                .extracted = try lines_of(arena, reader.text_at(row, .about)),
                .flags = if (std.ascii.eqlIgnoreCase(state, po.fuzzy)) &.{po.fuzzy} else &.{},
                .source = good.source,
                .forms = good.forms,
                .line = row.line,
            } },
            .fault => |found| fault = found,
        } else {
            fault = "its state is none of 'new', 'translated' and 'fuzzy'";
        }
        return .{ .fault = .{ .line = row.line, .context = id, .message = fault } };
    }

    fn text_at(reader: *const Reader, row: *const csv.Row, column: Column) []const u8 {
        const place = reader.places.get(column) orelse return "";
        // A tool may leave out the empty cells at a row's end.
        return if (place < row.cells.len) row.cells[place] else "";
    }
};

fn column_of(name: []const u8) ?Column {
    for (std.enums.values(Column)) |column| {
        if (std.ascii.eqlIgnoreCase(name, @tagName(column))) return column;
    }
    return null;
}

/// A translator may fill in a text and leave its state, or empty it.
fn is_state(text: []const u8) bool {
    if (text.len == 0) return true;
    for (std.meta.fieldNames(State)) |name| if (std.ascii.eqlIgnoreCase(text, name)) return true;
    return false;
}

fn lines_of(arena: Allocator, cell: []const u8) Allocator.Error![]const []const u8 {
    if (cell.len == 0) return &.{};
    var lines: std.ArrayList([]const u8) = .empty;
    var parts = std.mem.splitScalar(u8, cell, '\n');
    while (parts.next()) |part| try lines.append(arena, std.mem.trimEnd(u8, part, " \t\r"));
    assert(lines.items.len > 0);
    return lines.items;
}
