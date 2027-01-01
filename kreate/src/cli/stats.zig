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

fn write_stats(context: *const Context, path: []const u8, code: ?[]const u8) Error!void {
    const linking = story.read_and_link(context, path) orelse return error.Reported;
    const numbers = try count(context, path, &linking, code);
    const tables = try tables_of(context.arena, &numbers, "");
    write_tables(context.out, &tables.list, numbers.code) catch {};
    write_declared(context.out, &tables.declared) catch {};
    context.out.writeByte('\n') catch {};
}

/// A story, counted.
pub const Numbers = struct {
    units: Units,
    /// What each unit counts.
    rows: []const Row,
    /// The language whose translation was counted too, or null.
    code: ?[]const u8,
};

/// Counts the story at `path`, as `linking` has it, which worked, and what the catalog of the
/// language `asked` translates of it.
pub fn count(
    context: *const Context,
    path: []const u8,
    linking: *const kreate.Linking,
    asked: ?[]const u8,
) Error!Numbers {
    const arena = context.arena;
    const source_code = kreate.languages.source_code(linking.linked.?);
    const code = asked orelse source_code;
    if (std.mem.eql(u8, code, source_code)) {
        const units = try story_texts.units_of(context, linking);
        const rows = try story_stats.measure(arena, &units, null);
        return .{ .units = units, .rows = rows, .code = null };
    }
    const texts = try story_texts.open_linked(context, path, linking);
    defer texts.close(context);
    const target = try texts.target(context, code);
    const before = try texts.read_catalog(context, &target);
    const all = texts.catalog_texts();
    const merged = try compiler.catalog.merge(arena, &all, &target, before);
    // After the header.
    const rows = try story_stats.measure(arena, &texts.units, merged.entries[1..]);
    return .{ .units = texts.units, .rows = rows, .code = code };
}

/// A table's line: a name, and numbers below its head.
pub const Named = struct { name: []const u8, row: Row };

pub const Table = struct {
    head: []const u8,
    lines: []const Named,
};

pub const Tables = struct {
    /// By what the texts are, the last line all of them; by who speaks; and by folder.
    list: [3]Table,
    declared: story_stats.Declared,
};

/// The numbers of the files in `folder`, "" for the whole story. A line that counts nothing is
/// left out, but for the sum. The folders are the whole story's.
pub fn tables_of(
    arena: std.mem.Allocator,
    numbers: *const Numbers,
    folder: []const u8,
) std.mem.Allocator.Error!Tables {
    const units = &numbers.units;
    const all = try story_stats.of_folder(arena, units, numbers.rows, folder);
    var groups: std.ArrayList(Named) = .empty;
    for (std.enums.values(story_stats.Group)) |group| {
        try add_line(arena, &groups, name_of(group), &all.groups.get(group));
    }
    try groups.append(arena, .{ .name = "in all", .row = all.all });
    var speakers: std.ArrayList(Named) = .empty;
    try add_line(arena, &speakers, "nobody", &all.narration);
    const linked = units.linked;
    for (linked.tables.characters, all.characters) |character, *row| {
        if (row.source.texts == 0) continue;
        var name: std.Io.Writer.Allocating = .init(arena);
        const path: Path = .of(&linked.tree, character.declaration.to_int());
        path.write(&linked.tree, &name.writer) catch return error.OutOfMemory;
        try add_line(arena, &speakers, name.written(), row);
    }
    var folders: std.ArrayList(Named) = .empty;
    for (try story_stats.folders(arena, units, numbers.rows)) |*found| {
        const name = try std.fmt.allocPrint(arena, "{s}/", .{found.path});
        try add_line(arena, &folders, name, &found.row);
    }
    return .{ .declared = all.declared, .list = .{
        .{ .head = "texts", .lines = groups.items },
        .{ .head = "lines spoken by", .lines = speakers.items },
        .{ .head = "folders", .lines = folders.items },
    } };
}

fn add_line(
    arena: std.mem.Allocator,
    lines: *std.ArrayList(Named),
    name: []const u8,
    row: *const Row,
) std.mem.Allocator.Error!void {
    assert(name.len > 0);
    if (row.source.texts > 0) try lines.append(arena, .{ .name = name, .row = row.* });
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

const name_gap = 2;

fn write_tables(writer: *Writer, tables: []const Table, code: ?[]const u8) Writer.Error!void {
    var width: u32 = 0;
    for (tables) |*table| {
        width = @max(width, width_of(table.head));
        for (table.lines) |*line| width = @max(width, width_of(line.name));
    }
    for (tables) |*table| {
        if (table.lines.len == 0) continue;
        try write_name(writer, table.head, width + name_gap);
        try writer.print("{s:>7}{s:>9}{s:>12}", .{ "number", "words", "characters" });
        if (code) |language| {
            try writer.print("   in {s:<5}{s:>10}{s:>12}", .{ language, "words", "characters" });
        }
        try writer.writeByte('\n');
        for (table.lines) |*line| {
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
pub fn write_declared(writer: *Writer, declared: *const story_stats.Declared) Writer.Error!void {
    inline for (comptime std.meta.fieldNames(story_stats.Declared), 0..) |name, index| {
        const number = @field(declared, name);
        // Each name is a plural.
        const word = if (number == 1) name[0 .. name.len - 1] else name;
        try writer.print("{s}{d} {s}", .{ if (index == 0) "" else ", ", number, word });
    }
}
