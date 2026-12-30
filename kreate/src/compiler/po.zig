//! A gettext PO file (spec §10.3): its entries, and how kreate writes them. po_read.zig reads
//! one.
//!
//! What GNU gettext reads and writes is kept, but for obsolete entries (`#~`), which a read
//! drops: the line IDs know better what is gone. A file is written one way whoever wrote it
//! before: its texts aren't wrapped, and one with line breaks has a string for each line, so
//! what was written once is written the same again.

const std = @import("std");
const assert = std.debug.assert;
const Writer = std.Io.Writer;

/// The flag of a translation that was made from another text than its entry's.
pub const fuzzy = "fuzzy";

/// What names an entry: its context, and the text to translate.
pub const Source = struct {
    /// kreate's is the line ID (§10.2).
    context: ?[]const u8 = null,
    text: []const u8,
    plural: ?[]const u8 = null,
};

/// What the story says of an entry's text and other formats have places for. A PO file has none
/// but its comments, so an entry read from one doesn't say.
pub const Details = struct {
    /// What picks a plural's form, as the story writes it: `coins`. "" when it isn't said.
    number: []const u8 = "",
    /// In code points; 0 for no limit.
    length_max: u32 = 0,
    /// Whether the text has kreate's inline code, `{coins}`; else its braces are characters.
    has_code: bool = false,
    /// Whether the limit counts what a `{value}` prints, as a text template's does.
    limits_values: bool = false,
};

pub const Entry = struct {
    /// The translator's own, a line each: `# `.
    comments: []const []const u8 = &.{},
    /// What the tool that wrote the entry says of it, a line each: `#. `.
    extracted: []const []const u8 = &.{},
    /// Where the text stands, a line each: `#: `.
    references: []const []const u8 = &.{},
    flags: []const []const u8 = &.{},
    /// What a fuzzy entry was translated from, as far as it says: `#| `.
    previous: ?Source = null,
    source: Source,
    /// The translation: one text, or for a plural each form, in the order of the header's
    /// `Plural-Forms`. An empty one isn't translated.
    forms: []const []const u8,
    details: Details = .{},
    /// Where a read found its text to translate, from 1; 0 for one that wasn't read.
    line: u32 = 0,

    /// Whether it is the file's header, whose translation is its fields.
    pub fn is_header(entry: *const Entry) bool {
        return entry.source.context == null and entry.source.text.len == 0;
    }

    pub fn is_fuzzy(entry: *const Entry) bool {
        for (entry.flags) |flag| if (std.mem.eql(u8, flag, fuzzy)) return true;
        return false;
    }

    /// Whether every form has a text.
    pub fn is_translated(entry: *const Entry) bool {
        assert(entry.forms.len > 0);
        for (entry.forms) |form| if (form.len == 0) return false;
        return true;
    }
};

/// The value of `name` in a header's fields, or null.
pub fn header_field(fields: []const u8, name: []const u8) ?[]const u8 {
    assert(name.len > 0);
    var lines = std.mem.splitScalar(u8, fields, '\n');
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        if (!std.ascii.eqlIgnoreCase(line[0..colon], name)) continue;
        return std.mem.trim(u8, line[colon + 1 ..], " \t");
    }
    return null;
}

/// Writes `entries` as a file, an empty line between two.
pub fn write(entries: []const Entry, writer: *Writer) Writer.Error!void {
    for (entries, 0..) |*entry, index| {
        if (index > 0) try writer.writeByte('\n');
        try write_entry(entry, writer);
    }
}

fn write_entry(entry: *const Entry, writer: *Writer) Writer.Error!void {
    assert(entry.forms.len > 0);
    assert(entry.source.plural != null or entry.forms.len == 1);
    try write_comments("#", entry.comments, writer);
    try write_comments("#.", entry.extracted, writer);
    try write_comments("#:", entry.references, writer);
    for (entry.flags, 0..) |flag, index| {
        try writer.print("{s} {s}", .{ if (index == 0) "#," else ",", flag });
    }
    if (entry.flags.len > 0) try writer.writeByte('\n');
    if (entry.previous) |*previous| try write_source("#| ", previous, writer);
    try write_source("", &entry.source, writer);
    if (entry.source.plural == null) return write_text("", "msgstr", entry.forms[0], writer);
    for (entry.forms, 0..) |form, index| {
        var buffer: [16]u8 = undefined;
        const keyword = std.fmt.bufPrint(&buffer, "msgstr[{d}]", .{index}) catch unreachable;
        try write_text("", keyword, form, writer);
    }
}

fn write_comments(
    mark: []const u8,
    comments: []const []const u8,
    writer: *Writer,
) Writer.Error!void {
    for (comments) |comment| {
        assert(std.mem.indexOfScalar(u8, comment, '\n') == null);
        try writer.print("{s}{s}{s}\n", .{ mark, if (comment.len == 0) "" else " ", comment });
    }
}

fn write_source(prefix: []const u8, source: *const Source, writer: *Writer) Writer.Error!void {
    if (source.context) |context| try write_text(prefix, "msgctxt", context, writer);
    try write_text(prefix, "msgid", source.text, writer);
    if (source.plural) |plural| try write_text(prefix, "msgid_plural", plural, writer);
}

/// `msgid "text"`; a text with a line break before its end starts with an empty string, then
/// has one for each of its lines.
fn write_text(
    prefix: []const u8,
    keyword: []const u8,
    text: []const u8,
    writer: *Writer,
) Writer.Error!void {
    assert(keyword.len > 0);
    try writer.print("{s}{s} ", .{ prefix, keyword });
    const first_break = std.mem.indexOfScalar(u8, text, '\n') orelse text.len;
    if (first_break + 1 >= text.len) return write_string(text, writer);
    try writer.writeAll("\"\"\n");
    var rest = text;
    while (rest.len > 0) {
        const end = std.mem.indexOfScalar(u8, rest, '\n');
        const line = rest[0..if (end) |found| found + 1 else rest.len];
        try writer.writeAll(prefix);
        try write_string(line, writer);
        rest = rest[line.len..];
    }
}

/// `text` in quotes, and the line's end.
fn write_string(text: []const u8, writer: *Writer) Writer.Error!void {
    assert(std.unicode.utf8ValidateSlice(text));
    try writer.writeByte('"');
    for (text) |byte| {
        switch (byte) {
            '"', '\\' => try writer.print("\\{c}", .{byte}),
            '\n' => try writer.writeAll("\\n"),
            '\t' => try writer.writeAll("\\t"),
            '\r' => try writer.writeAll("\\r"),
            0...'\t' - 1, 0x0b, 0x0c, 0x0e...0x1f, 0x7f => try writer.print("\\{o:0>3}", .{byte}),
            else => try writer.writeByte(byte),
        }
    }
    try writer.writeAll("\"\n");
}
