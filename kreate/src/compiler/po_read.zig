//! Reads a gettext PO file (po.zig), as GNU gettext and the translation tools write them: any
//! wrapping, escapes and order of comments, with `\n` or `\r\n`. One that breaks a rule is
//! refused at its line, not read in part. The text is UTF-8: a file in another encoding is
//! refused, by its header or its bytes.
//!
//! The file is read a line at a time: what a line is depends only on its first characters and
//! on the entry it stands in. The entries are allocated from an arena the caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const limits = core.limits;
const po = @import("po.zig");

const Diagnostic = kreate_data.Diagnostic;
const Entry = po.Entry;
const Source = po.Source;

/// A plural has a form for each of CLDR's categories at most.
pub const forms_max = std.meta.fieldNames(core.languages.Category).len;

pub const Error = Allocator.Error || error{
    /// It isn't a PO file, or not one kreate reads: the diagnostic says where and why.
    CatalogInvalid,
};

const byte_order_mark = "\xef\xbb\xbf";

/// Reads `source`, the file at `path`.
pub fn read(
    arena: Allocator,
    path: []const u8,
    source: []const u8,
    diagnostic: *Diagnostic,
) Error![]const Entry {
    assert(path.len > 0);
    var reader: Reader = .{
        .arena = arena,
        .path = path,
        .source = source,
        .diagnostic = diagnostic,
    };
    try check_bytes(path, source, diagnostic);
    if (std.mem.startsWith(u8, source, byte_order_mark)) reader.next = byte_order_mark.len;
    while (reader.next_line()) |line| try reader.read_line(line);
    reader.offset = @intCast(source.len);
    try reader.end_entry();
    return reader.entries.items;
}

/// Whether `source`, a catalog's file in any format, is one kreate reads: not too long, and
/// UTF-8.
pub fn check_bytes(
    path: []const u8,
    source: []const u8,
    diagnostic: *Diagnostic,
) error{CatalogInvalid}!void {
    assert(path.len > 0);
    const bytes_max = limits.catalog_file_bytes_max;
    if (source.len > bytes_max) {
        diagnostic.set(path, source, 0, "a catalog is at most {d} bytes long", .{bytes_max});
        return error.CatalogInvalid;
    }
    if (std.unicode.utf8ValidateSlice(source)) return;
    diagnostic.set(path, source, first_invalid(source), "this isn't UTF-8", .{});
    return error.CatalogInvalid;
}

/// Where the first bytes stand that are no UTF-8.
fn first_invalid(source: []const u8) u32 {
    var offset: u32 = 0;
    while (offset < source.len) {
        const length = std.unicode.utf8ByteSequenceLength(source[offset]) catch return offset;
        const end = offset + length;
        if (end > source.len) return offset;
        if (!std.unicode.utf8ValidateSlice(source[offset..end])) return offset;
        offset = end;
    }
    unreachable;
}

/// The text a string belongs to.
const Field = enum {
    none,
    context,
    text,
    plural,
    form,
    previous_context,
    previous_text,
    previous_plural,
};

/// An entry as far as it was read.
const Open = struct {
    comments: std.ArrayList([]const u8) = .empty,
    extracted: std.ArrayList([]const u8) = .empty,
    references: std.ArrayList([]const u8) = .empty,
    flags: std.ArrayList([]const u8) = .empty,
    previous_context: ?[]const u8 = null,
    previous_text: ?[]const u8 = null,
    previous_plural: ?[]const u8 = null,
    context: ?[]const u8 = null,
    text: ?[]const u8 = null,
    plural: ?[]const u8 = null,
    forms: std.ArrayList([]const u8) = .empty,
    line: u32 = 0,

    /// Whether it has more than comments.
    fn is_started(open: *const Open) bool {
        return open.context != null or open.text != null;
    }
};

const Reader = struct {
    arena: Allocator,
    path: []const u8,
    source: []const u8,
    diagnostic: *Diagnostic,
    /// Where the line being read starts, its number, and where the next one starts.
    offset: u32 = 0,
    line: u32 = 0,
    next: u32 = 0,
    entries: std.ArrayList(Entry) = .empty,
    /// The contexts and texts of the entries: two may not have the same.
    keys: std.StringHashMapUnmanaged(void) = .empty,
    open: Open = .{},
    /// The text being read, and which it is.
    field: Field = .none,
    strings: std.ArrayList(u8) = .empty,

    fn fail(
        reader: *Reader,
        comptime format: []const u8,
        arguments: anytype,
    ) error{CatalogInvalid} {
        const source = reader.source;
        reader.diagnostic.set(reader.path, source, reader.offset, format, arguments);
        return error.CatalogInvalid;
    }

    /// The next line, without its end and the spaces around it, or null after the last.
    fn next_line(reader: *Reader) ?[]const u8 {
        if (reader.next >= reader.source.len) return null;
        const rest = reader.source[reader.next..];
        const length = std.mem.indexOfScalar(u8, rest, '\n') orelse rest.len;
        reader.offset = reader.next;
        reader.line += 1;
        reader.next += @intCast(@min(length + 1, rest.len));
        assert(reader.next > reader.offset);
        return std.mem.trim(u8, rest[0..length], " \t\r");
    }

    fn read_line(reader: *Reader, line: []const u8) Error!void {
        if (line.len == 0) return;
        if (line[0] == '#') return reader.read_comment(line);
        return reader.read_message(line, false);
    }

    fn read_comment(reader: *Reader, line: []const u8) Error!void {
        assert(line[0] == '#');
        if (!reader.in_previous()) try reader.end_text();
        // A comment after a translation is the next entry's.
        if (reader.open.forms.items.len > 0) try reader.end_entry();
        if (reader.open.is_started()) {
            return reader.fail("a comment stands before its entry, not in it", .{});
        }
        const mark: u8 = if (line.len == 1) ' ' else line[1];
        const text = after_space(line[@min(2, line.len)..]);
        const open = &reader.open;
        switch (mark) {
            // An entry that is gone, and the comments on it.
            '~' => {
                try reader.end_text();
                open.* = .{};
            },
            '.' => try open.extracted.append(reader.arena, text),
            ':' => try open.references.append(reader.arena, text),
            ',' => {
                var flags = std.mem.tokenizeAny(u8, text, ", \t");
                while (flags.next()) |flag| try open.flags.append(reader.arena, flag);
            },
            '|' => {
                const previous = std.mem.trimStart(u8, text, " \t");
                if (previous.len > 0) try reader.read_message(previous, true);
            },
            else => try open.comments.append(reader.arena, after_space(line[1..])),
        }
    }

    /// A keyword and a string, or a string that goes on with the text before; `is_previous`
    /// after `#|`.
    fn read_message(reader: *Reader, line: []const u8, is_previous: bool) Error!void {
        assert(line.len > 0);
        if (line[0] == '"') {
            if (reader.field == .none or reader.in_previous() != is_previous) {
                return reader.fail("a string that no keyword starts", .{});
            }
            return reader.read_string(line);
        }
        const quote = std.mem.indexOfScalar(u8, line, '"') orelse line.len;
        const keyword = std.mem.trimEnd(u8, line[0..quote], " \t");
        if (is_previous) {
            try reader.start_previous(keyword);
        } else {
            try reader.start_text(keyword);
        }
        if (quote == line.len) return reader.fail("no string follows '{s}'", .{shown(keyword)});
        return reader.read_string(line[quote..]);
    }

    fn in_previous(reader: *const Reader) bool {
        return switch (reader.field) {
            .previous_context, .previous_text, .previous_plural => true,
            else => false,
        };
    }

    fn start_previous(reader: *Reader, keyword: []const u8) Error!void {
        try reader.end_text();
        const open = &reader.open;
        if (std.mem.eql(u8, keyword, "msgctxt") and open.previous_text == null) {
            reader.field = .previous_context;
        } else if (std.mem.eql(u8, keyword, "msgid") and open.previous_text == null) {
            reader.field = .previous_text;
        } else if (std.mem.eql(u8, keyword, "msgid_plural") and open.previous_text != null) {
            reader.field = .previous_plural;
        } else {
            return reader.fail("'{s}' doesn't stand after '#|' here", .{shown(keyword)});
        }
    }

    fn start_text(reader: *Reader, keyword: []const u8) Error!void {
        try reader.end_text();
        const open = &reader.open;
        const has_form = open.forms.items.len > 0;
        if (std.mem.eql(u8, keyword, "msgctxt")) {
            if (has_form) try reader.end_entry();
            if (reader.open.is_started()) return reader.fail_place(keyword);
            reader.field = .context;
        } else if (std.mem.eql(u8, keyword, "msgid")) {
            if (has_form) try reader.end_entry();
            if (reader.open.text != null) return reader.fail_place(keyword);
            reader.open.line = reader.line;
            reader.field = .text;
        } else if (std.mem.eql(u8, keyword, "msgid_plural")) {
            if (open.text == null or open.plural != null or has_form) {
                return reader.fail_place(keyword);
            }
            reader.field = .plural;
        } else if (std.mem.eql(u8, keyword, "msgstr")) {
            if (open.text == null or open.plural != null or has_form) {
                return reader.fail_place(keyword);
            }
            reader.field = .form;
        } else if (std.mem.startsWith(u8, keyword, "msgstr[")) {
            if (open.plural == null) return reader.fail_place(keyword);
            var buffer: [16]u8 = undefined;
            const place = open.forms.items.len;
            const expected = std.fmt.bufPrint(&buffer, "msgstr[{d}]", .{place}) catch unreachable;
            if (place == forms_max or !std.mem.eql(u8, keyword, expected)) {
                return reader.fail("the forms of a plural are msgstr[0], msgstr[1] and so on, " ++
                    "at most {d}", .{forms_max});
            }
            reader.field = .form;
        } else {
            return reader.fail("'{s}' is no keyword of a catalog", .{shown(keyword)});
        }
    }

    fn fail_place(reader: *Reader, keyword: []const u8) error{CatalogInvalid} {
        return reader.fail("'{s}' doesn't stand here: an entry is msgctxt, msgid, " ++
            "msgid_plural, then msgstr", .{shown(keyword)});
    }

    /// Adds the string `line` is, in quotes, to the text being read.
    fn read_string(reader: *Reader, line: []const u8) Error!void {
        assert(line[0] == '"' and reader.field != .none);
        var index: u32 = 1;
        while (index < line.len) {
            const byte = line[index];
            switch (byte) {
                '"' => {
                    if (index + 1 == line.len) return;
                    return reader.fail("a string ends its line", .{});
                },
                '\\' => index += try reader.read_escape(line[index..]),
                else => {
                    try reader.strings.append(reader.arena, byte);
                    index += 1;
                },
            }
        }
        return reader.fail("a string that doesn't end: no '\"' closes it", .{});
    }

    /// Reads the escape `text` starts with, as C has them, and gives its length.
    fn read_escape(reader: *Reader, text: []const u8) Error!u32 {
        assert(text[0] == '\\');
        if (text.len < 2) return reader.fail("a string that doesn't end: no '\"' closes it", .{});
        var length: u32 = 2;
        const byte: u8 = switch (text[1]) {
            '"', '\\', '\'', '?' => text[1],
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            'a' => 0x07,
            'b' => 0x08,
            'f' => 0x0c,
            'v' => 0x0b,
            '0'...'7' => value: {
                while (length < text.len and length < 4 and is_octal(text[length])) length += 1;
                break :value std.fmt.parseInt(u8, text[1..length], 8) catch 0;
            },
            'x' => value: {
                while (length < text.len and length < 4 and std.ascii.isHex(text[length])) {
                    length += 1;
                }
                break :value std.fmt.parseInt(u8, text[2..length], 16) catch 0;
            },
            else => 0,
        };
        // Neither a text's byte nor an escape.
        if (byte == 0) return reader.fail("'{s}' is no escape", .{shown(text[0..length])});
        try reader.strings.append(reader.arena, byte);
        return length;
    }

    /// Puts the text that was being read in its place.
    fn end_text(reader: *Reader) Error!void {
        if (reader.field == .none) {
            assert(reader.strings.items.len == 0);
            return;
        }
        const text = try reader.arena.dupe(u8, reader.strings.items);
        reader.strings.clearRetainingCapacity();
        // The bytes of escapes may not be.
        if (!std.unicode.utf8ValidateSlice(text)) return reader.fail("this isn't UTF-8", .{});
        const open = &reader.open;
        switch (reader.field) {
            .none => unreachable,
            .context => open.context = text,
            .text => open.text = text,
            .plural => open.plural = text,
            .form => try open.forms.append(reader.arena, text),
            .previous_context => open.previous_context = text,
            .previous_text => open.previous_text = text,
            .previous_plural => open.previous_plural = text,
        }
        reader.field = .none;
    }

    /// Ends the entry being read, if there is one: comments alone, at the file's end, are none.
    fn end_entry(reader: *Reader) Error!void {
        try reader.end_text();
        const open = reader.open;
        reader.open = .{};
        if (!open.is_started()) return;
        const text = open.text orelse return reader.fail("an entry without a msgid", .{});
        if (open.forms.items.len == 0) return reader.fail("an entry without a msgstr", .{});
        if (reader.entries.items.len == limits.translation_units_max + 1) {
            return reader.fail("a catalog holds at most {d} entries", .{
                limits.translation_units_max,
            });
        }
        const context = open.context orelse "";
        const has_context = if (open.context == null) "0" else "1";
        const key = try std.mem.concat(reader.arena, u8, &.{ has_context, context, "\x04", text });
        const known = try reader.keys.getOrPut(reader.arena, key);
        if (known.found_existing) {
            return reader.fail("the entry before is there twice: '{s}'", .{
                shown(if (context.len > 0) context else text),
            });
        }
        const entry: Entry = .{
            .comments = open.comments.items,
            .extracted = open.extracted.items,
            .references = open.references.items,
            .flags = open.flags.items,
            .previous = if (open.previous_text) |previous| .{
                .context = open.previous_context,
                .text = previous,
                .plural = open.previous_plural,
            } else null,
            .source = .{ .context = open.context, .text = text, .plural = open.plural },
            .forms = open.forms.items,
            .line = open.line,
        };
        if (entry.is_header()) try reader.check_encoding(entry.forms[0]);
        try reader.entries.append(reader.arena, entry);
    }

    /// `CHARSET` stands in a template that nobody filled in.
    fn check_encoding(reader: *Reader, fields: []const u8) error{CatalogInvalid}!void {
        const content = po.header_field(fields, "Content-Type") orelse return;
        const name = "charset=";
        const start = std.ascii.findIgnoreCase(content, name) orelse return;
        const charset = std.mem.trim(u8, content[start + name.len ..], " \t");
        for ([_][]const u8{ "UTF-8", "UTF8", "US-ASCII", "ASCII", "CHARSET" }) |fine| {
            if (std.ascii.eqlIgnoreCase(charset, fine)) return;
        }
        return reader.fail("the header names the encoding '{s}': kreate reads UTF-8", .{
            shown(charset),
        });
    }
};

/// A comment's text: what follows the one space after its mark, so it keeps its indentation.
fn after_space(text: []const u8) []const u8 {
    return if (text.len > 0 and text[0] == ' ') text[1..] else text;
}

fn is_octal(byte: u8) bool {
    return byte >= '0' and byte <= '7';
}

/// The start of `text`, for a message, cut between two characters.
fn shown(text: []const u8) []const u8 {
    const shown_bytes_max = 40;
    if (text.len <= shown_bytes_max) return text;
    var end: u32 = shown_bytes_max;
    while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;
    return text[0..end];
}
