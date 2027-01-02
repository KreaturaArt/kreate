//! The values of a document's scalar nodes: strings with their escapes and `\\` lines worked
//! out, integers in their four bases, and floats. The tokenizer has already checked their
//! syntax, so these only compute.

const std = @import("std");
const assert = std.debug.assert;
const document_module = @import("document.zig");
const NodeTag = document_module.NodeTag;

/// The string's bytes, written into `buffer`; error.NoSpaceLeft if they don't fit.
pub fn decode_string(tag: NodeTag, span: []const u8, buffer: []u8) error{NoSpaceLeft}![]u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    switch (tag) {
        .string, .string_escaped => {
            assert(span.len >= 2 and span[0] == '"' and span[span.len - 1] == '"');
            write_escaped(&writer, span[1 .. span.len - 1]) catch return error.NoSpaceLeft;
        },
        .string_lines => write_lines(&writer, span) catch return error.NoSpaceLeft,
        else => unreachable,
    }
    return writer.buffered();
}

/// Whether two strings in quotes say the same, however each is written.
pub fn same_string(left: []const u8, right: []const u8) bool {
    assert(left.len >= 2 and left[0] == '"' and left[left.len - 1] == '"');
    assert(right.len >= 2 and right[0] == '"' and right[right.len - 1] == '"');
    const has_escape = std.mem.findScalar(u8, left, '\\') != null or
        std.mem.findScalar(u8, right, '\\') != null;
    if (!has_escape) return std.mem.eql(u8, left, right);
    var left_bytes: StringBytes = .{ .span = left };
    var right_bytes: StringBytes = .{ .span = right };
    // A string says no more bytes than it is written in.
    for (0..left.len) |_| {
        const byte = left_bytes.next();
        if (byte != right_bytes.next()) return false;
        if (byte == null) return true;
    } else unreachable;
}

/// The same for two strings that say the same.
pub fn hash_string(span: []const u8) u64 {
    assert(span.len >= 2 and span[0] == '"' and span[span.len - 1] == '"');
    if (std.mem.findScalar(u8, span, '\\') == null) {
        return std.hash.Wyhash.hash(0, span[1 .. span.len - 1]);
    }
    var hash: std.hash.Wyhash = .init(0);
    var bytes: StringBytes = .{ .span = span };
    for (0..span.len) |_| {
        const byte = bytes.next() orelse return hash.final();
        hash.update(&.{byte});
    } else unreachable;
}

/// The bytes that a string in quotes says, one by one.
const StringBytes = struct {
    span: []const u8,
    at: u32 = 1,
    /// What the last byte or escape says, and how much of it was given.
    buffer: [4]u8 = undefined,
    length: u32 = 0,
    given: u32 = 0,

    fn next(bytes: *StringBytes) ?u8 {
        assert(bytes.given <= bytes.length);
        if (bytes.given == bytes.length) {
            if (bytes.at == bytes.span.len - 1) return null;
            const end = escape_end(bytes.span, bytes.at);
            var writer: std.Io.Writer = .fixed(&bytes.buffer);
            // One byte or one escape decodes into a code point at most.
            write_escaped(&writer, bytes.span[bytes.at..end]) catch unreachable;
            bytes.at = end;
            bytes.length = @intCast(writer.end);
            bytes.given = 0;
            assert(bytes.length > 0);
        }
        defer bytes.given += 1;
        return bytes.buffer[bytes.given];
    }
};

/// The byte of `span` that byte `index` of its decoded text comes from, or the span's end for
/// the text's.
pub fn offset_in(tag: NodeTag, span: []const u8, index: u32) u32 {
    assert(tag == .string or tag == .string_escaped or tag == .string_lines);
    var at: u32 = 0;
    var decoded: u32 = 0;
    if (tag == .string_lines) {
        var is_first = true;
        while (at < span.len) {
            const line_end = std.mem.indexOfScalarPos(u8, span, at, '\n') orelse span.len;
            const line = std.mem.trimStart(u8, span[at..line_end], " \t\r");
            const start: u32 = @intCast(line_end - line.len);
            at = @intCast(line_end + 1);
            if (line.len == 0) continue;
            // The newline before a line is told at the line.
            if (!is_first) decoded += 1;
            is_first = false;
            const length: u32 = @intCast(std.mem.trimEnd(u8, line[2..], "\r").len);
            if (index <= decoded + length) return start + 2 + (index -| decoded);
            decoded += length;
        }
        return @intCast(span.len);
    }
    at = 1;
    while (at < span.len - 1) {
        if (decoded >= index) return at;
        const end = escape_end(span, at);
        var buffer: [4]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // One byte or one escape decodes into a code point at most.
        write_escaped(&writer, span[at..end]) catch unreachable;
        decoded += @intCast(writer.end);
        at = end;
    }
    return at;
}

/// Where the byte or the escape at `at` of a string ends.
fn escape_end(span: []const u8, at: u32) u32 {
    if (span[at] != '\\') return at + 1;
    return switch (span[at + 1]) {
        'x' => at + 4,
        'u' => at + read_unicode_escape(span[at..]).?.length,
        else => at + 2,
    };
}

/// `\\` lines joined by newlines, each without its `\\`.
fn write_lines(writer: *std.Io.Writer, span: []const u8) std.Io.Writer.Error!void {
    var lines = std.mem.splitScalar(u8, span, '\n');
    var first = true;
    while (lines.next()) |raw| {
        const line = std.mem.trimStart(u8, raw, " \t\r");
        if (line.len == 0) continue;
        assert(std.mem.startsWith(u8, line, "\\\\"));
        if (!first) try writer.writeByte('\n');
        try writer.writeAll(std.mem.trimEnd(u8, line[2..], "\r"));
        first = false;
    }
}

fn write_escaped(writer: *std.Io.Writer, body: []const u8) std.Io.Writer.Error!void {
    var index: usize = 0;
    while (index < body.len) {
        const byte = body[index];
        index += 1;
        if (byte != '\\') {
            try writer.writeByte(byte);
            continue;
        }
        const escape = body[index];
        index += 1;
        switch (escape) {
            'n' => try writer.writeByte('\n'),
            't' => try writer.writeByte('\t'),
            'r' => try writer.writeByte('\r'),
            'b' => try writer.writeByte(0x08),
            'f' => try writer.writeByte(0x0c),
            '"', '\\', '/' => try writer.writeByte(escape),
            'x' => {
                try writer.writeByte(
                    std.fmt.parseInt(u8, body[index..][0..2], 16) catch unreachable,
                );
                index += 2;
            },
            'u' => {
                const found = read_unicode_escape(body[index - 2 ..]).?;
                var bytes: [4]u8 = undefined;
                const length = std.unicode.utf8Encode(found.code_point, &bytes) catch unreachable;
                try writer.writeAll(bytes[0..length]);
                index = index - 2 + found.length;
            },
            else => unreachable,
        }
    }
}

pub const UnicodeEscape = struct {
    /// Never a surrogate: half a pair reads as U+FFFD, as in Ziggy.
    code_point: u21,
    /// The bytes it is written in: 6, or 12 for a pair.
    length: u32,
};

/// The `\uHHHH` at the start of `text`, or the pair `\uD83D\uDE00` of a character above U+FFFF,
/// as in JSON. Null if it isn't one.
pub fn read_unicode_escape(text: []const u8) ?UnicodeEscape {
    const first = read_hex_digits(text) orelse return null;
    const half: UnicodeEscape = .{ .code_point = std.unicode.replacement_character, .length = 6 };
    if (std.unicode.utf16IsLowSurrogate(first)) return half;
    if (!std.unicode.utf16IsHighSurrogate(first)) return .{ .code_point = first, .length = 6 };
    const second = read_hex_digits(text[6..]) orelse return half;
    const code_point = std.unicode.utf16DecodeSurrogatePair(&.{ first, second }) catch return half;
    assert(code_point > 0xffff);
    return .{ .code_point = code_point, .length = 12 };
}

fn read_hex_digits(text: []const u8) ?u16 {
    if (text.len < 6 or text[0] != '\\' or text[1] != 'u') return null;
    var value: u16 = 0;
    for (text[2..6]) |byte| {
        const digit = std.fmt.charToDigit(byte, 16) catch return null;
        value = value * 16 + digit;
    }
    return value;
}

/// Writes `text`, which is UTF-8, as a string in quotes.
pub fn write_string(text: []const u8, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(std.unicode.utf8ValidateSlice(text));
    try writer.writeByte('"');
    for (text) |byte| {
        switch (byte) {
            '"', '\\' => try writer.print("\\{c}", .{byte}),
            '\n' => try writer.writeAll("\\n"),
            0...'\n' - 1, '\n' + 1...0x1f, 0x7f => try writer.print("\\x{x:0>2}", .{byte}),
            else => try writer.writeByte(byte),
        }
    }
    try writer.writeByte('"');
}

/// An integer's value, or null if it doesn't fit an i64. `_` and the `0x`, `0o`, `0b`
/// prefixes are read as Zig reads them.
pub fn parse_integer(span: []const u8) ?i64 {
    assert(span.len > 0);
    return std.fmt.parseInt(i64, span, 0) catch null;
}

/// A float's value: decimal digits with a fraction or exponent, an integer, `nan`, `inf` or
/// `-inf`.
pub fn parse_float(span: []const u8) f64 {
    assert(span.len > 0);
    if (std.mem.eql(u8, span, "nan")) return std.math.nan(f64);
    if (std.mem.eql(u8, span, "inf")) return std.math.inf(f64);
    if (std.mem.eql(u8, span, "-inf")) return -std.math.inf(f64);
    if (parse_integer(span)) |integer| return @floatFromInt(integer);
    return std.fmt.parseFloat(f64, span) catch unreachable;
}

test "strings decode their escapes and lines" {
    var buffer: [64]u8 = undefined;
    const escaped = "\"a\\n\\x41\\u00e9\\uD83D\\ude00\\\"\"";
    try std.testing.expectEqualStrings(
        "a\nAé😀\"",
        try decode_string(.string_escaped, escaped, &buffer),
    );
    const halves = "\"\\ud83da\\ude00\\ud83d\\u0041\"";
    try std.testing.expectEqualStrings(
        "\u{fffd}a\u{fffd}\u{fffd}A",
        try decode_string(.string_escaped, halves, &buffer),
    );
    const lines = "\\\\one\n    \\\\two";
    try std.testing.expectEqualStrings(
        "one\ntwo",
        try decode_string(.string_lines, lines, &buffer),
    );
    var small: [2]u8 = undefined;
    try std.testing.expectError(error.NoSpaceLeft, decode_string(.string, "\"abc\"", &small));
}

test "strings that say the same, however they are written" {
    const same = [_][2][]const u8{
        .{ "\"\"", "\"\"" },
        .{ "\"ab\"", "\"\\x61b\"" },
        .{ "\"\\u0061\\n\"", "\"a\\x0a\"" },
        .{ "\"é\"", "\"\\u00e9\"" },
        .{ "\"\\xc3\\xa9\"", "\"\\u00e9\"" },
        .{ "\"😀/\"", "\"\\ud83d\\ude00\\/\"" },
    };
    for (same) |strings| {
        try std.testing.expect(same_string(strings[0], strings[1]));
        try std.testing.expect(same_string(strings[1], strings[0]));
        try std.testing.expectEqual(hash_string(strings[0]), hash_string(strings[1]));
    }
    // Longer than what a hash takes at once.
    const letters: [100]u8 = @splat('x');
    try std.testing.expectEqual(
        hash_string("\"" ++ letters ++ "a\""),
        hash_string("\"" ++ letters ++ "\\x61\""),
    );
    const different = [_][2][]const u8{
        .{ "\"\"", "\"\\x61\"" },
        .{ "\"ab\"", "\"\\x61\"" },
        .{ "\"\\\\x61\"", "\"a\"" },
        .{ "\"\\\\x61\"", "\"\\x61\"" },
        .{ "\"a\"", "\"b\"" },
    };
    for (different) |strings| {
        try std.testing.expect(!same_string(strings[0], strings[1]));
        try std.testing.expect(!same_string(strings[1], strings[0]));
    }
}

test "a decoded byte's place in the string as written" {
    const escaped = "\"a\\n\\x41\\u00e9b\"";
    // `a`, `\n`, `A`, two bytes of `é`, `b` and the end.
    for ([_]u32{ 1, 2, 4, 8, 14, 14, 15 }, 0..) |expected, index| {
        try std.testing.expectEqual(expected, offset_in(.string_escaped, escaped, @intCast(index)));
    }
    const lines = "\\\\one\n    \\\\two";
    try std.testing.expectEqual(2, offset_in(.string_lines, lines, 0));
    try std.testing.expectEqual(5, offset_in(.string_lines, lines, 3));
    try std.testing.expectEqual(12, offset_in(.string_lines, lines, 4));
    try std.testing.expectEqual(lines.len, offset_in(.string_lines, lines, 7));
}

test "numbers in every base" {
    try std.testing.expectEqual(@as(?i64, 1000), parse_integer("1_000"));
    try std.testing.expectEqual(@as(?i64, -31), parse_integer("-0x1F"));
    try std.testing.expectEqual(@as(?i64, 5), parse_integer("0b101"));
    try std.testing.expectEqual(@as(?i64, null), parse_integer("99999999999999999999"));
    try std.testing.expectEqual(@as(f64, -0.03), parse_float("-3.0e-2"));
    try std.testing.expect(std.math.isNan(parse_float("nan")));
    try std.testing.expectEqual(@as(f64, 2), parse_float("2"));
}
