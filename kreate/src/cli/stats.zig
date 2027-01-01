//! `kreate stats [DIR] [--language CODE]` (spec §11.4.7): the texts, words and characters of a
//! story that a reader can see, by what they are, by who speaks them and by folder, and how
//! many areas, cues and so on there are (compiler/story_stats.zig). With a language, how much of
//! them its catalog translates, and what the translation counts.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const story_texts = @import("story_texts.zig");
const Status = @import("root.zig").Status;

const Error = story_texts.Error;
const Path = compiler.story_state_keys.Path;
const Row = story_stats.Row;
const Stats = story_stats.Stats;
const Units = compiler.translation_units.Units;
const Writer = std.Io.Writer;
const story_stats = compiler.story_stats;

const usage = "usage: kreate stats [DIR] [--language CODE]\n";

pub fn stats(context: *const Context, arguments: []const []const u8) Status {
    var path: ?[]const u8 = null;
    var code: ?[]const u8 = null;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        const more = index + 1 < arguments.len;
        if (std.mem.eql(u8, argument, "--language") and more and code == null) {
            index += 1;
            code = arguments[index];
        } else if (path == null and argument.len > 0 and argument[0] != '-') {
            path = argument;
        } else {
            context.err.writeAll(usage) catch {};
            return .usage;
        }
    }
    write_stats(context, path orelse ".", code) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the story's numbers\n") catch {};
        }
        return .failed;
    };
    return .ok;
}

/// What is told, and how.
const Report = struct {
    units: *const Units,
    rows: []const Row,
    /// The language whose translation is told too, or null.
    code: ?[]const u8,
};

fn write_stats(context: *const Context, path: []const u8, asked: ?[]const u8) Error!void {
    const arena = context.arena;
    if (asked) |code| {
        const texts = try story_texts.open(context, path);
        defer texts.close(context);
        if (!std.mem.eql(u8, code, kreate.languages.source_code(texts.units.linked))) {
            const target = try texts.target(context, code);
            const before = try texts.read_catalog(context, &target);
            const all = texts.catalog_texts();
            const merged = try compiler.catalog.merge(arena, &all, &target, before);
            // After the header.
            const entries = merged.entries[1..];
            return write_report(context, &.{
                .units = &texts.units,
                .rows = try story_stats.measure(arena, &texts.units, entries),
                .code = code,
            });
        }
        return write_source(context, &texts.units);
    }
    const linking = story.read_and_link(context, path) orelse return error.Reported;
    return write_source(context, &try story_texts.units_of(context, &linking));
}

fn write_source(context: *const Context, units: *const Units) Error!void {
    const rows = try story_stats.measure(context.arena, units, null);
    return write_report(context, &.{ .units = units, .rows = rows, .code = null });
}

/// A table's line: a name, and numbers below its head.
const Named = struct { name: []const u8, row: Row };

fn write_report(context: *const Context, report: *const Report) Error!void {
    const arena = context.arena;
    const all = try story_stats.of_folder(arena, report.units, report.rows, "");
    var groups: std.ArrayList(Named) = .empty;
    for (std.enums.values(story_stats.Group)) |group| {
        try groups.append(arena, .{ .name = name_of(group), .row = all.groups.get(group) });
    }
    try groups.append(arena, .{ .name = "in all", .row = all.all });
    var speakers: std.ArrayList(Named) = .empty;
    try speakers.append(arena, .{ .name = "nobody", .row = all.narration });
    const linked = report.units.linked;
    for (linked.tables.characters, all.characters) |character, row| {
        var name: std.Io.Writer.Allocating = .init(arena);
        const path: Path = .of(&linked.tree, character.declaration.to_int());
        path.write(&linked.tree, &name.writer) catch return error.OutOfMemory;
        try speakers.append(arena, .{ .name = name.written(), .row = row });
    }
    var folders: std.ArrayList(Named) = .empty;
    for (try story_stats.folders(arena, report.units, report.rows)) |folder| {
        const name = try std.fmt.allocPrint(arena, "{s}/", .{folder.path});
        try folders.append(arena, .{ .name = name, .row = folder.row });
    }
    const tables = [_]Table{
        .{ .head = "texts", .lines = groups.items },
        .{ .head = "lines spoken by", .lines = speakers.items },
        .{ .head = "folders", .lines = folders.items },
    };
    write_tables(context.out, &tables, report.code) catch {};
    write_declared(context.out, &all.declared) catch {};
}

fn name_of(group: story_stats.Group) []const u8 {
    return switch (group) {
        .lines => "lines",
        .titles => "options' titles",
        .templates => "text templates",
        .data => "texts of data",
        .names => "characters' names",
        .tags => "tags",
    };
}

const Table = struct {
    head: []const u8,
    lines: []const Named,

    fn has_lines(table: *const Table) bool {
        return for (table.lines) |*line| {
            if (line.row.source.texts > 0) break true;
        } else false;
    }
};

const name_gap = 2;

fn write_tables(writer: *Writer, tables: []const Table, code: ?[]const u8) Writer.Error!void {
    var width: u32 = 0;
    for (tables) |*table| {
        width = @max(width, width_of(table.head));
        for (table.lines) |*line| width = @max(width, width_of(line.name));
    }
    for (tables, 0..) |*table, index| {
        if (!table.has_lines() and index > 0) continue;
        try write_name(writer, table.head, width + name_gap);
        try writer.print("{s:>7}{s:>9}{s:>12}", .{ "number", "words", "characters" });
        if (code) |language| {
            try writer.print("   in {s:<5}{s:>10}{s:>12}", .{ language, "words", "characters" });
        }
        try writer.writeByte('\n');
        for (table.lines, 0..) |*line, place| {
            const is_total = index == 0 and place + 1 == table.lines.len;
            if (line.row.source.texts == 0 and !is_total) continue;
            try write_name(writer, line.name, width + name_gap);
            try write_row(writer, &line.row, code != null);
        }
        try writer.writeByte('\n');
    }
}

fn write_row(writer: *Writer, row: *const Row, is_translated: bool) Writer.Error!void {
    const source = &row.source;
    try writer.print("{d:>7}{d:>9}{d:>12}", .{
        source.texts, source.count.words, source.count.characters,
    });
    if (is_translated) try writer.print("{d:>7} %{d:>11}{d:>12}", .{
        row.percent_done(), row.translation.words, row.translation.characters,
    });
    try writer.writeByte('\n');
}

fn width_of(name: []const u8) u32 {
    return @intCast(std.unicode.utf8CountCodepoints(name) catch name.len);
}

fn write_name(writer: *Writer, name: []const u8, width: u32) Writer.Error!void {
    const own = width_of(name);
    assert(own <= width);
    try writer.writeAll(name);
    try writer.splatByteAll(' ', width - own);
}

/// `5 areas, 20 cues, 41 options, 1 function, 0 routines, 12 variables`.
fn write_declared(writer: *Writer, declared: *const story_stats.Declared) Writer.Error!void {
    inline for (comptime std.meta.fieldNames(story_stats.Declared), 0..) |name, index| {
        const count = @field(declared, name);
        // Each name is a plural.
        const word = if (count == 1) name[0 .. name.len - 1] else name;
        try writer.print("{s}{d} {s}", .{ if (index == 0) "" else ", ", count, word });
    }
    try writer.writeByte('\n');
}
