//! A language's catalog as an XLIFF 2.0 file (spec §10.3.12), for a translation tool: what
//! `kreate export --format xliff` writes. The command reads one (src/cli/xliff_read.zig).
//!
//! A unit is an entry, with the line ID as its ID. What kreate says of the text, and what the
//! translator does, are its notes. The code of a line stands apart from its words, as XLIFF's
//! inline codes, whose data is the code as written, so what is read is what was written.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const core = @import("core");
const catalog = @import("catalog.zig");
const catalog_plural = @import("catalog_plural.zig");
const inline_codes = @import("inline_codes.zig");
const po = @import("po.zig");

const Entry = po.Entry;
const Language = core.languages.Language;
const Part = inline_codes.Part;

pub const namespace = "urn:oasis:names:tc:xliff:document:2.0";
const size_namespace = "urn:oasis:names:tc:xliff:sizerestriction:2.0";

/// The state of a segment beside XLIFF's own, which has none for a translation whose source
/// changed.
pub const fuzzy_state = "kreate:fuzzy";

/// Starts the ID of a unit whose line ID can't be one in XML, and is its name.
pub const id_prefix = "unit-";

/// What a note is, by its category.
pub const Category = enum {
    /// What the story says of the text (§10.4).
    about,
    /// Its file.
    file,
    /// What a fuzzy translation was made from.
    previous,
    /// The translator's own, as is a note without a category.
    translator,
};

pub const Error = Allocator.Error || Writer.Error;

/// Writes `entries`, the catalog of `target`, of a story in the language `source_code`.
pub fn write(
    arena: Allocator,
    entries: []const Entry,
    source_code: []const u8,
    target: *const catalog.Target,
    writer: *Writer,
) Error!void {
    assert(entries.len > 0 and entries[0].is_header());
    try writer.print(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<xliff xmlns="{s}"
        \\    xmlns:slr="{s}"
        \\    version="2.0"
    , .{ namespace, size_namespace });
    try write_attribute("srcLang", try tag_of(arena, source_code), writer);
    try write_attribute("trgLang", try tag_of(arena, target.code), writer);
    // A line is translated as a whole, and its spaces print.
    try writer.writeAll(
        \\>
        \\  <file id="story" canResegment="no" xml:space="preserve">
        \\    <slr:profiles generalProfile="xliff:codepoints"/>
        \\
    );
    const languages: Languages = .{
        // The link takes only the languages kreate has.
        .source = Language.find(source_code) catch unreachable,
        .target = target.language,
    };
    for (entries[1..], 1..) |*entry, number| {
        try write_unit(arena, entry, @intCast(number), &languages, writer);
    }
    // A file has a unit at least.
    if (entries.len == 1) try writer.writeAll("    <group id=\"none\"/>\n");
    try writer.writeAll("  </file>\n</xliff>\n");
}

const Languages = struct { source: Language, target: Language };

/// The tag of BCP 47 for a language's code: `de-AT` for `de_AT`.
fn tag_of(arena: Allocator, code: []const u8) Allocator.Error![]const u8 {
    assert(code.len > 0);
    return std.mem.replaceOwned(u8, arena, code, "_", "-");
}

fn write_unit(
    arena: Allocator,
    entry: *const Entry,
    number: u32,
    languages: *const Languages,
    writer: *Writer,
) Error!void {
    const details = &entry.details;
    const source = try catalog_plural.source_text(
        arena,
        &entry.source,
        details.number,
        languages.source,
    );
    const target = try catalog_plural.translation_text(arena, entry, languages.target);
    // The codes of a plural stand in ICU's syntax.
    const has_code = details.has_code and entry.source.plural == null;
    var codes: Codes = .{ .arena = arena };
    const source_parts = try codes.parts_of(source, has_code);
    try codes.name_source(source_parts);
    const target_parts = try codes.parts_of(target, has_code);
    try codes.name_target(target_parts);

    const context = entry.source.context.?;
    try writer.writeAll("    <unit");
    if (is_token(context)) {
        try write_attribute("id", context, writer);
    } else {
        try writer.print(" id=\"{s}{d}\"", .{ id_prefix, number });
        try write_attribute("name", context, writer);
    }
    if (details.length_max > 0 and is_measured(entry, source_parts)) {
        try writer.print(" slr:sizeRestriction=\"{d}\"", .{details.length_max});
    }
    try writer.writeAll(">\n");
    try write_notes(arena, entry, languages.source, writer);
    try write_data(codes.data.items, writer);
    const is_translated = entry.is_translated() and !entry.is_fuzzy();
    try writer.print("      <segment state=\"{s}\"", .{
        if (is_translated) "translated" else "initial",
    });
    if (entry.is_fuzzy()) try write_attribute("subState", fuzzy_state, writer);
    try writer.writeAll(">\n        <source>");
    try write_parts(source_parts, codes.source.items, writer);
    try writer.writeAll("</source>\n");
    if (target.len > 0) {
        try writer.writeAll("        <target>");
        try write_parts(target_parts, codes.target.items, writer);
        try writer.writeAll("</target>\n");
    }
    try writer.writeAll("      </segment>\n    </unit>\n");
}

/// Whether a tool that counts a text's characters without its codes counts what kreate does,
/// which is one choice of each.
fn is_measured(entry: *const Entry, parts: []const Part) bool {
    if (entry.source.plural != null) return false;
    for (parts) |part| switch (part) {
        .open => return false,
        .code => if (entry.details.limits_values) return false,
        .text, .close => {},
    };
    return true;
}

fn write_notes(
    arena: Allocator,
    entry: *const Entry,
    language: Language,
    writer: *Writer,
) Error!void {
    var notes: std.EnumArray(Category, []const u8) = .initFill("");
    notes.set(.about, try std.mem.join(arena, "\n", entry.extracted));
    notes.set(.file, try std.mem.join(arena, "\n", entry.references));
    notes.set(.translator, try std.mem.join(arena, "\n", entry.comments));
    if (entry.previous) |*source| {
        const number = entry.details.number;
        notes.set(.previous, try catalog_plural.source_text(arena, source, number, language));
    }
    for (notes.values) |note| {
        if (note.len > 0) break;
    } else return;
    try writer.writeAll("      <notes>\n");
    for (std.enums.values(Category), notes.values) |category, note| {
        if (note.len == 0) continue;
        try writer.print("        <note category=\"{t}\">", .{category});
        try write_escaped(note, .note, writer);
        try writer.writeAll("</note>\n");
    }
    try writer.writeAll("      </notes>\n");
}

fn write_data(data: []const []const u8, writer: *Writer) Writer.Error!void {
    if (data.len == 0) return;
    try writer.writeAll("      <originalData>\n");
    for (data, 1..) |code, number| {
        try writer.print("        <data id=\"d{d}\">", .{number});
        try write_escaped(code, .content, writer);
        try writer.writeAll("</data>\n");
    }
    try writer.writeAll("      </originalData>\n");
}

/// The codes of a unit's two texts.
const Codes = struct {
    arena: Allocator,
    /// The code of each, once, in the order of their numbers from 1.
    data: std.ArrayList([]const u8) = .empty,
    source: std.ArrayList(Code) = .empty,
    target: std.ArrayList(Code) = .empty,

    /// A code of its own, or an open one with its end.
    const Code = struct {
        id: u32,
        data: u32,
        /// 0 for a code of its own.
        data_end: u32 = 0,
    };

    fn parts_of(codes: *Codes, text: []const u8, has_code: bool) Allocator.Error![]const Part {
        if (has_code) if (try inline_codes.parts_of(codes.arena, text)) |parts| return parts;
        return codes.arena.dupe(Part, &.{.{ .text = text }});
    }

    fn name_source(codes: *Codes, parts: []const Part) Allocator.Error!void {
        try codes.collect(parts, &codes.source);
        for (codes.source.items, 1..) |*code, id| code.id = @intCast(id);
    }

    /// A code of the translation has the ID of the source's that it is, or one of its own.
    fn name_target(codes: *Codes, parts: []const Part) Allocator.Error!void {
        try codes.collect(parts, &codes.target);
        const is_taken = try codes.arena.alloc(bool, codes.source.items.len);
        @memset(is_taken, false);
        var id_last: u32 = @intCast(codes.source.items.len);
        for (codes.target.items) |*code| {
            for (codes.source.items, is_taken) |*own, *taken| {
                if (taken.* or own.data != code.data or own.data_end != code.data_end) continue;
                taken.* = true;
                code.id = own.id;
                break;
            } else {
                id_last += 1;
                code.id = id_last;
            }
        }
    }

    /// The codes of `parts`, in the order they start.
    fn collect(
        codes: *Codes,
        parts: []const Part,
        list: *std.ArrayList(Code),
    ) Allocator.Error!void {
        assert(list.items.len == 0);
        var opened: Opened = .{};
        for (parts) |part| switch (part) {
            .text => {},
            .code => |text| try list.append(codes.arena, .{
                .id = 0,
                .data = try codes.data_of(text),
            }),
            .open => |text| {
                opened.push(@intCast(list.items.len)) catch unreachable;
                try list.append(codes.arena, .{ .id = 0, .data = try codes.data_of(text) });
            },
            .close => |text| {
                list.items[opened.pop().?].data_end = try codes.data_of(text);
            },
        };
        assert(opened.is_empty());
    }

    /// The number of `text` among the data.
    fn data_of(codes: *Codes, text: []const u8) Allocator.Error!u32 {
        assert(text.len > 0);
        for (codes.data.items, 1..) |known, number| {
            if (std.mem.eql(u8, known, text)) return @intCast(number);
        }
        try codes.data.append(codes.arena, text);
        return @intCast(codes.data.items.len);
    }
};

/// The open codes of a line, by their place among its codes.
const Opened = core.BoundedStack(u32, core.limits.inline_nesting_max);

fn write_parts(
    parts: []const Part,
    codes: []const Codes.Code,
    writer: *Writer,
) Writer.Error!void {
    var next: u32 = 0;
    for (parts) |part| switch (part) {
        .text => |text| try write_escaped(text, .content, writer),
        .code => |text| {
            const code = codes[next];
            next += 1;
            try writer.print("<ph id=\"{d}\" dataRef=\"d{d}\"", .{ code.id, code.data });
            try write_attribute("disp", text, writer);
            try writer.writeAll("/>");
        },
        .open => |text| {
            const code = codes[next];
            next += 1;
            assert(code.data_end > 0);
            try writer.print("<pc id=\"{d}\" dataRefStart=\"d{d}\" dataRefEnd=\"d{d}\"", .{
                code.id, code.data, code.data_end,
            });
            try write_attribute("dispStart", text, writer);
            try writer.writeAll(" dispEnd=\"}\">");
        },
        .close => try writer.writeAll("</pc>"),
    };
    assert(next == codes.len);
}

fn write_attribute(name: []const u8, value: []const u8, writer: *Writer) Writer.Error!void {
    try writer.print(" {s}=\"", .{name});
    try write_escaped(value, .attribute, writer);
    try writer.writeByte('"');
}

const Place = enum { content, note, attribute };

/// Writes `text` in XML. A character that XML can't have is an element of XLIFF's in a text or
/// its data; nothing else has a place for it.
fn write_escaped(text: []const u8, place: Place, writer: *Writer) Writer.Error!void {
    var view = (std.unicode.Utf8View.init(text) catch unreachable).iterator();
    while (view.nextCodepointSlice()) |character| {
        const code_point = std.unicode.utf8Decode(character) catch unreachable;
        switch (code_point) {
            '<' => try writer.writeAll("&lt;"),
            '>' => try writer.writeAll("&gt;"),
            '&' => try writer.writeAll("&amp;"),
            '"' => try writer.writeAll(if (place == .attribute) "&quot;" else "\""),
            // A read would make it a line break.
            '\r' => try writer.writeAll("&#13;"),
            '\n', '\t' => if (place == .attribute)
                try writer.print("&#{d};", .{code_point})
            else
                try writer.writeAll(character),
            0...0x08, 0x0b, 0x0c, 0x0e...0x1f, 0xfffe, 0xffff => if (place == .content)
                try writer.print("<cp hex=\"{X:0>4}\"/>", .{code_point})
            else
                try writer.writeAll("\u{fffd}"),
            else => try writer.writeAll(character),
        }
    }
}

/// Whether `text` can be an ID in XML, as a line ID and most items' paths can.
fn is_token(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |byte| switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '.', '-', '_', ':' => {},
        else => return false,
    };
    return true;
}
