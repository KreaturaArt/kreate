//! Writes `src/core/language_table.zig` and `src/core/language_samples.txt` from the
//! Unicode CLDR: `zig build languages -- DIR`. DIR holds three packages of cldr-json, all of
//! one version, as npm gives them: `cldr-core`, `cldr-misc-full` and `cldr-numbers-full`,
//! each unpacked into a folder of its name.
//!
//! The table has the languages CLDR gives both plural rules and locale data for, and those
//! of their scripts and regions that differ: `es_MX` writes `1.5` where `es` writes `1,5`,
//! and `es_CL`, which writes as `es`, has no row. The samples are CLDR's own numbers for each
//! set of plural rules, which the tests of `languages.zig` read.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const ObjectMap = std.json.ObjectMap;
const Writer = std.Io.Writer;

const table_path = "src/core/language_table.zig";
const samples_path = "src/core/language_samples.txt";
const file_bytes_max = 16 * 1024 * 1024;

/// CLDR's plural categories, in its order (spec §10.1.2).
const categories = [_][]const u8{ "zero", "one", "two", "few", "many", "other" };

/// What the table starts with, the CLDR's version left out.
const table_head =
    \\//! The languages' data, from the Unicode CLDR {s}. Written by tools/languages.zig
    \\//! (`zig build languages -- DIR`); never edit it.
    \\//!
    \\//! CLDR's licence, for this file and language_samples.txt:
    \\
    \\// UNICODE LICENSE V3
    \\//
    \\// COPYRIGHT AND PERMISSION NOTICE
    \\//
    \\// Copyright © 2001–2026 Unicode, Inc.
    \\//
    \\// NOTICE TO USER: Carefully read the following legal agreement. BY
    \\// DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
    \\// SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
    \\// TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
    \\// DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.
    \\//
    \\// Permission is hereby granted, free of charge, to any person obtaining a
    \\// copy of data files and any associated documentation (the "Data Files") or
    \\// software and any associated documentation (the "Software") to deal in the
    \\// Data Files or Software without restriction, including without limitation
    \\// the rights to use, copy, modify, merge, publish, distribute, and/or sell
    \\// copies of the Data Files or Software, and to permit persons to whom the
    \\// Data Files or Software are furnished to do so, provided that either (a)
    \\// this copyright and permission notice appear with all copies of the Data
    \\// Files or Software, or (b) this copyright and permission notice appear in
    \\// associated Documentation.
    \\//
    \\// THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
    \\// KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
    \\// MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
    \\// THIRD PARTY RIGHTS.
    \\//
    \\// IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
    \\// BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
    \\// OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
    \\// WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
    \\// ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
    \\// FILES OR SOFTWARE.
    \\//
    \\// Except as contained in this notice, the name of a copyright holder shall
    \\// not be used in advertising or otherwise to promote the sale, use or other
    \\// dealings in these Data Files or Software without prior written
    \\// authorization of the copyright holder.
    \\//
    \\// SPDX-License-Identifier: Unicode-3.0
    \\
    \\const languages = @import("languages.zig");
    \\const Plurals = languages.Plurals;
    \\const Row = languages.Row;
    \\const row = languages.row;
    \\
    \\
;

/// What a language's row holds; `plurals` by its place among the distinct sets.
const Row = struct {
    code: []const u8,
    plurals: u32,
    decimal_sign: []const u8,
    list_separator: []const u8,
    right_to_left: bool,

    fn same(a: *const Row, b: *const Row) bool {
        return a.plurals == b.plurals and a.right_to_left == b.right_to_left and
            std.mem.eql(u8, a.decimal_sign, b.decimal_sign) and
            std.mem.eql(u8, a.list_separator, b.list_separator);
    }
};

const Generator = struct {
    arena: Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    /// Each language's plural rules, `plurals-type-cardinal`.
    cardinal: ObjectMap,
    /// The distinct sets of rules.
    plurals: std.ArrayList(ObjectMap) = .empty,
    /// Every locale's row, its code as CLDR writes it: `pt-PT`.
    rows: std.StringArrayHashMapUnmanaged(Row) = .empty,

    fn read_json(generator: *const Generator, path: []const u8) !Value {
        return read_file(generator.arena, generator.io, generator.directory, path);
    }

    /// The rules of `locale`, else of what is left of it without its last part.
    fn rules_of(generator: *const Generator, locale: []const u8) ?ObjectMap {
        var name = locale;
        for (0..4) |_| {
            if (generator.cardinal.get(name)) |rules| return rules.object;
            name = parent_of(name) orelse return null;
        }
        unreachable;
    }

    /// The place of `rules` among the distinct sets, a new one's too.
    fn place_of(generator: *Generator, rules: ObjectMap) !u32 {
        for (generator.plurals.items, 0..) |known, place| {
            for (categories) |category| {
                const a = rule_of(known, category) orelse "";
                const b = rule_of(rules, category) orelse "";
                if (!std.mem.eql(u8, a, b)) break;
            } else return @intCast(place);
        }
        try generator.plurals.append(generator.arena, rules);
        return @intCast(generator.plurals.items.len - 1);
    }

    fn add_locale(generator: *Generator, locale: []const u8) !void {
        const rules = generator.rules_of(locale) orelse return;
        const arena = generator.arena;
        const misc = "cldr-misc-full/package/main/{s}/{s}.json";
        const layout = try generator.read_json(
            try std.fmt.allocPrint(arena, misc, .{ locale, "layout" }),
        );
        const lists = try generator.read_json(
            try std.fmt.allocPrint(arena, misc, .{ locale, "listPatterns" }),
        );
        const numbers = try generator.read_json(
            try std.fmt.allocPrint(arena, "cldr-numbers-full/package/main/{s}/numbers.json", .{
                locale,
            }),
        );
        const order = text_at(layout, &.{
            "main", locale, "layout", "orientation", "characterOrder",
        });
        const middle = text_at(lists, &.{
            "main", locale, "listPatterns", "listPattern-type-standard", "middle",
        });
        // Every language's middle pattern is the two items around a separator.
        if (!std.mem.startsWith(u8, middle, "{0}")) return error.ListPattern;
        if (!std.mem.endsWith(u8, middle, "{1}")) return error.ListPattern;
        // Values print in ASCII digits (spec §9.5), so with the signs CLDR gives for those.
        const decimal_sign = text_at(numbers, &.{
            "main", locale, "numbers", "symbols-numberSystem-latn", "decimal",
        });
        const code = try arena.dupe(u8, locale);
        std.mem.replaceScalar(u8, code, '-', '_');
        try generator.rows.put(arena, locale, .{
            .code = code,
            .plurals = try generator.place_of(rules),
            .decimal_sign = decimal_sign,
            .list_separator = middle[3 .. middle.len - 3],
            .right_to_left = std.mem.eql(u8, order, "right-to-left"),
        });
    }

    /// Whether `locale` is a language, or a script or region that differs from the row a
    /// lookup without it finds.
    fn is_kept(generator: *const Generator, locale: []const u8) bool {
        const row = generator.rows.getPtr(locale).?;
        var name = parent_of(locale) orelse return true;
        for (0..4) |_| {
            if (generator.rows.getPtr(name)) |fallback| return !row.same(fallback);
            // A language CLDR has only with a script: a lookup ends at the language.
            name = parent_of(name) orelse return false;
        }
        unreachable;
    }

    fn write_table(generator: *const Generator, writer: *Writer, version: []const u8) !void {
        try writer.print(table_head, .{version});
        try writer.writeAll("/// Each distinct set of plural rules, as CLDR writes them; the " ++
            "category `other` has none.\npub const plurals = [_]Plurals{\n");
        for (generator.plurals.items, 0..) |rules, place| {
            try writer.print("    // {d}\n    .{{", .{place});
            var ruled: u32 = 0;
            for (categories[0 .. categories.len - 1]) |category| {
                const rule = rule_of(rules, category) orelse continue;
                if (ruled == 0) try writer.writeByte('\n');
                ruled += 1;
                try writer.print("        .{s} = ", .{category});
                try write_rule(writer, rule);
                try writer.writeAll(",\n");
            }
            try writer.writeAll(if (ruled == 0) "},\n" else "    },\n");
        }
        try writer.writeAll("};\n\n/// Every language, sorted by its code's bytes.\n" ++
            "pub const rows = [_]Row{\n");
        for (generator.rows.keys(), generator.rows.values()) |locale, *row| {
            if (!generator.is_kept(locale)) continue;
            try writer.print("    row(\"{s}\", {d}, ", .{ row.code, row.plurals });
            try write_literal(writer, row.decimal_sign);
            try writer.writeAll(", ");
            try write_literal(writer, row.list_separator);
            const direction = if (row.right_to_left) "right_to_left" else "left_to_right";
            try writer.print(", .{s}),\n", .{direction});
        }
        try writer.writeAll("};\n");
    }

    fn write_samples(generator: *const Generator, writer: *Writer, version: []const u8) !void {
        try writer.print("# CLDR {s}: numbers of each category of each set of plural rules in\n" ++
            "# language_table.zig. Written by tools/languages.zig; its licence is there.\n", .{
            version,
        });
        for (generator.plurals.items, 0..) |rules, place| {
            for (categories) |category| {
                const text = category_text(rules, category) orelse continue;
                const at = std.mem.indexOfScalar(u8, text, '@') orelse continue;
                try writer.print("{d} {s}", .{ place, category });
                var parts = std.mem.tokenizeAny(u8, text[at..], " ,");
                while (parts.next()) |part| {
                    if (part[0] == '@' or std.mem.eql(u8, part, "\u{2026}")) continue;
                    try writer.print(" {s}", .{part});
                }
                try writer.writeByte('\n');
            }
        }
    }
};

fn read_file(arena: Allocator, io: std.Io, directory: std.Io.Dir, path: []const u8) !Value {
    const bytes = try directory.readFileAlloc(io, path, arena, .limited(file_bytes_max));
    return std.json.parseFromSliceLeaky(Value, arena, bytes, .{});
}

/// `zh-Hant-HK`, `zh-Hant`, `zh`, null.
fn parent_of(locale: []const u8) ?[]const u8 {
    const dash = std.mem.lastIndexOfScalar(u8, locale, '-') orelse return null;
    return locale[0..dash];
}

fn value_at(root: Value, names: []const []const u8) Value {
    var value = root;
    for (names) |name| value = value.object.get(name).?;
    return value;
}

fn text_at(root: Value, names: []const []const u8) []const u8 {
    return value_at(root, names).string;
}

/// A category's rule and samples: `i = 1 and v = 0 @integer 1`.
fn category_text(rules: ObjectMap, category: []const u8) ?[]const u8 {
    var buffer: [64]u8 = undefined;
    const name = std.fmt.bufPrint(&buffer, "pluralRule-count-{s}", .{category}) catch unreachable;
    const text = rules.get(name) orelse return null;
    return text.string;
}

fn rule_of(rules: ObjectMap, category: []const u8) ?[]const u8 {
    const text = category_text(rules, category) orelse return null;
    const end = std.mem.indexOfScalar(u8, text, '@') orelse text.len;
    return std.mem.trim(u8, text[0..end], " ");
}

/// A rule as a string, cut after an `or` where a line would be too long.
fn write_rule(writer: *Writer, rule: []const u8) !void {
    const piece_bytes_max = 78;
    assert(rule.len > 0);
    var rest = rule;
    while (rest.len > piece_bytes_max) {
        const cut = std.mem.lastIndexOf(u8, rest[0..piece_bytes_max], " or ") orelse
            return error.RuleTooLong;
        const next = cut + " or ".len;
        try write_literal(writer, rest[0..next]);
        try writer.writeAll(" ++\n            ");
        rest = rest[next..];
    }
    try write_literal(writer, rest);
}

/// `text` as a Zig string, everything but printable ASCII escaped, so that a mark of a
/// right-to-left script can't turn the line around.
fn write_literal(writer: *Writer, text: []const u8) !void {
    try writer.writeByte('"');
    var points = (try std.unicode.Utf8View.init(text)).iterator();
    while (points.nextCodepoint()) |point| switch (point) {
        '"', '\\' => return error.UnexpectedCharacter,
        ' ', '!', '#'...'[', ']'...'~' => try writer.writeByte(@intCast(point)),
        else => try writer.print("\\u{{{x}}}", .{point}),
    };
    try writer.writeByte('"');
}

fn text_less_than(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 2) return error.UsageIsLanguagesDirectory;
    var directory = try std.Io.Dir.cwd().openDir(io, arguments[1], .{});
    defer directory.close(io);
    const package = try read_file(arena, io, directory, "cldr-core/package/package.json");
    const rules = try read_file(
        arena,
        io,
        directory,
        "cldr-core/package/supplemental/plurals.json",
    );
    var generator: Generator = .{
        .arena = arena,
        .io = io,
        .directory = directory,
        .cardinal = value_at(rules, &.{ "supplemental", "plurals-type-cardinal" }).object,
    };
    const version = text_at(package, &.{"version"});
    for ([_][]const u8{ "cldr-misc-full", "cldr-numbers-full" }) |name| {
        const path = try std.fmt.allocPrint(arena, "{s}/package/package.json", .{name});
        const other = try read_file(arena, io, directory, path);
        if (!std.mem.eql(u8, text_at(other, &.{"version"}), version)) return error.VersionsDiffer;
    }

    var locales: std.ArrayList([]const u8) = .empty;
    var main_folder = try directory.openDir(io, "cldr-misc-full/package/main", .{
        .iterate = true,
    });
    defer main_folder.close(io);
    var iterator = main_folder.iterate();
    while (try iterator.next(io)) |entry| {
        try locales.append(arena, try arena.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, locales.items, {}, text_less_than);
    for (locales.items) |locale| {
        // `und`, CLDR's root, is no language.
        if (!std.mem.eql(u8, locale, "und")) try generator.add_locale(locale);
    }

    var table: Writer.Allocating = .init(arena);
    try generator.write_table(&table.writer, version);
    var samples: Writer.Allocating = .init(arena);
    try generator.write_samples(&samples.writer, version);
    const cwd = std.Io.Dir.cwd();
    try cwd.writeFile(io, .{ .sub_path = table_path, .data = table.written() });
    try cwd.writeFile(io, .{ .sub_path = samples_path, .data = samples.written() });
}
