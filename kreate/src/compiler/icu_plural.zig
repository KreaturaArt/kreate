//! A plural as one text, in ICU MessageFormat (spec §10.3.1): `{coins, plural, one {# coin}
//! other {# coins}}`. The formats whose entries have no place for a language's forms have it
//! so, and translation tools understand it.
//!
//! A form's text is kreate's, whose code ICU doesn't know. The number itself is `#`, and code
//! that is a name alone (`{offer}`) is an argument of ICU's. Any other code, and any brace or
//! `#` that is just a character, stands in ICU's quotes: `'{wren.trust + 1}'`. A translator who
//! leaves the quotes out is understood too. Reading what was written gives the same text back.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const core = @import("core");

const Category = core.languages.Category;

/// The number's name when what it counts isn't a name: a calculation, or a data field's.
pub const number_name = "n";

/// How far code is looked through for its end; what is longer is quoted a brace at a time.
const code_bytes_max = core.limits.line_token_bytes_max;

pub const Form = struct { category: Category, text: []const u8 };

/// Writes the plural of `forms`. `number` is what the text counts, as its script has it, or "".
pub fn write(number: []const u8, forms: []const Form, writer: *Writer) Writer.Error!void {
    assert(forms.len > 0);
    const has_name = is_name(number);
    try writer.print("{{{s}, plural,", .{if (has_name) number else number_name});
    for (forms) |*form| {
        try writer.print(" {t} {{", .{form.category});
        try write_text(form.text, if (has_name) number else "", writer);
        try writer.writeByte('}');
    }
    try writer.writeByte('}');
}

fn write_text(text: []const u8, name: []const u8, writer: *Writer) Writer.Error!void {
    var is_quoted = false;
    var index: u32 = 0;
    while (index < text.len) {
        const rest = text[index..];
        const argument = argument_of(rest);
        const length: u32 = switch (rest[0]) {
            '{' => if (argument) |found| @intCast(found.len + 2) else code_length(rest),
            else => 1,
        };
        const needs_quotes = switch (rest[0]) {
            '{' => argument == null,
            '}', '#' => true,
            // In quotes and outside of them it is written twice, so it stays where it is.
            '\'' => is_quoted,
            else => false,
        };
        if (needs_quotes != is_quoted) try writer.writeByte('\'');
        is_quoted = needs_quotes;
        if (argument != null and name.len > 0 and std.mem.eql(u8, argument.?, name)) {
            try writer.writeByte('#');
        } else if (rest[0] == '\'') {
            const is_alone = !is_quoted and rest.len > 1 and !is_special(rest[1]);
            try writer.writeAll(if (is_alone) "'" else "''");
        } else for (rest[0..length]) |byte| {
            try writer.writeAll(if (byte == '\'') "''" else &.{byte});
        }
        index += length;
    }
    if (is_quoted) try writer.writeByte('\'');
    assert(index == text.len);
}

/// What makes an apostrophe before it start a quote; `|` does in other messages than plurals.
fn is_special(byte: u8) bool {
    return switch (byte) {
        '{', '}', '#', '|', '\'' => true,
        else => false,
    };
}

/// The name in `{name}`, which `text` starts with, or null.
fn argument_of(text: []const u8) ?[]const u8 {
    if (text[0] != '{') return null;
    const end = std.mem.indexOfScalar(u8, text[0..@min(text.len, code_bytes_max)], '}') orelse
        return null;
    return if (is_name(text[1..end])) text[1..end] else null;
}

fn is_name(text: []const u8) bool {
    if (text.len == 0 or std.ascii.isDigit(text[0])) return false;
    for (text) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    return true;
}

/// How long the code is that `text` starts with, to its `}`; 1 when it doesn't end.
fn code_length(text: []const u8) u32 {
    assert(text[0] == '{');
    var depth: u32 = 0;
    var index: u32 = 0;
    const end = @min(text.len, code_bytes_max);
    while (index < end) : (index += 1) {
        switch (text[index]) {
            '\\' => index += 1,
            '{' => depth += 1,
            '}' => depth -= 1,
            else => {},
        }
        if (depth == 0) return index + 1;
    }
    return 1;
}

/// The forms of a plural, by their category.
pub const Forms = std.EnumArray(Category, ?[]const u8);

pub const Reading = union(enum) {
    /// Another text.
    none,
    plural: Forms,
    /// A plural that kreate can't take, and why.
    fault: []const u8,
};

/// Reads `text`, a plural if it starts as one.
pub fn read(arena: Allocator, text: []const u8) Allocator.Error!Reading {
    assert(text.len <= std.math.maxInt(u32));
    var reader: Reader = .{ .arena = arena, .text = text };
    if (!reader.read_start()) return .none;
    var forms: Forms = .initFill(null);
    const is_good = reader.read_forms(&forms) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.PluralMalformed => false,
    };
    if (is_good) return .{ .plural = forms };
    assert(reader.fault.len > 0);
    return .{ .fault = reader.fault };
}

const Reader = struct {
    arena: Allocator,
    text: []const u8,
    index: u32 = 0,
    /// The number's name.
    name: []const u8 = "",
    fault: []const u8 = "",

    fn fail(
        reader: *Reader,
        comptime format: []const u8,
        arguments: anytype,
    ) (Allocator.Error || error{PluralMalformed}) {
        reader.fault = try std.fmt.allocPrint(reader.arena, format, arguments);
        return error.PluralMalformed;
    }

    fn skip_spaces(reader: *Reader) void {
        while (reader.index < reader.text.len and
            std.ascii.isWhitespace(reader.text[reader.index])) reader.index += 1;
    }

    /// Takes `byte`, after spaces; whether it was there.
    fn take(reader: *Reader, byte: u8) bool {
        reader.skip_spaces();
        if (reader.index == reader.text.len or reader.text[reader.index] != byte) return false;
        reader.index += 1;
        return true;
    }

    /// Takes what stands before the next space, comma or brace, after spaces.
    fn take_word(reader: *Reader) []const u8 {
        reader.skip_spaces();
        const start = reader.index;
        while (reader.index < reader.text.len) : (reader.index += 1) {
            const byte = reader.text[reader.index];
            if (std.ascii.isWhitespace(byte) or byte == ',' or byte == '{' or byte == '}') break;
        }
        return reader.text[start..reader.index];
    }

    /// `{coins, plural,`; whether the text starts so.
    fn read_start(reader: *Reader) bool {
        if (!reader.take('{')) return false;
        reader.name = reader.take_word();
        if (!is_name(reader.name) or !reader.take(',')) return false;
        return std.mem.eql(u8, reader.take_word(), "plural") and reader.take(',');
    }

    fn read_forms(
        reader: *Reader,
        forms: *Forms,
    ) (Allocator.Error || error{PluralMalformed})!bool {
        // Each step takes a form, so the text ends them.
        while (!reader.take('}')) {
            const word = reader.take_word();
            if (word.len == 0) {
                const text = "the plural doesn't end: a '}}' is missing";
                return reader.fail(text, .{});
            }
            const category = std.meta.stringToEnum(Category, word) orelse {
                return reader.fail("'{s}' is no form of a plural that kreate has", .{shown(word)});
            };
            if (!reader.take('{')) {
                return reader.fail("no text in '{{…}}' follows '{t}'", .{category});
            }
            if (forms.get(category) != null) {
                return reader.fail("the plural has '{t}' twice", .{category});
            }
            forms.set(category, try reader.read_text(category));
        }
        reader.skip_spaces();
        if (reader.index < reader.text.len) {
            return reader.fail("a text stands after the plural: each form is a whole one", .{});
        }
        if (forms.get(.other) == null) return reader.fail("the plural has no 'other'", .{});
        return true;
    }

    /// A form's text, to the `}` that ends it.
    fn read_text(
        reader: *Reader,
        category: Category,
    ) (Allocator.Error || error{PluralMalformed})![]const u8 {
        var form: std.ArrayList(u8) = .empty;
        var is_quoted = false;
        while (reader.index < reader.text.len) {
            const rest = reader.text[reader.index..];
            const is_pair = std.mem.startsWith(u8, rest, "''");
            var length: u32 = 1;
            if (is_pair) {
                length = 2;
                try form.append(reader.arena, '\'');
            } else if (rest[0] == '\'' and (is_quoted or starts_quote(rest))) {
                is_quoted = !is_quoted;
            } else if (is_quoted) {
                try form.append(reader.arena, rest[0]);
            } else switch (rest[0]) {
                '}' => {
                    reader.index += 1;
                    return form.items;
                },
                '#' => try form.print(reader.arena, "{{{s}}}", .{reader.name}),
                '{' => {
                    length = code_length(rest);
                    try form.appendSlice(reader.arena, rest[0..length]);
                },
                else => try form.append(reader.arena, rest[0]),
            }
            reader.index += length;
        }
        return reader.fail("the text of '{t}' doesn't end: a '}}' is missing", .{category});
    }
};

fn starts_quote(text: []const u8) bool {
    assert(text[0] == '\'');
    if (text.len < 2) return false;
    return switch (text[1]) {
        '{', '}', '#' => true,
        else => false,
    };
}

/// The start of `word`, for a message.
fn shown(word: []const u8) []const u8 {
    const shown_bytes_max = 40;
    if (word.len <= shown_bytes_max) return word;
    var end: u32 = shown_bytes_max;
    while (end > 0 and word[end] & 0xc0 == 0x80) end -= 1;
    return word[0..end];
}
