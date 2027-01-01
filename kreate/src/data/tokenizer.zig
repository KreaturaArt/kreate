//! The tokens of a Ziggy 0.3.0 document, as stock ziggy reads them: punctuation, `.name`
//! identifiers, `.name(` union cases, strings, `\\` string lines, numbers and the words
//! `true`, `false`, `null`, `nan`, `inf`. `//` comments and whitespace are skipped. A token
//! the grammar can't use is `invalid`; the parser reports it with its place.

const std = @import("std");
const assert = std.debug.assert;

pub const Tag = enum(u8) {
    comma,
    equal,
    colon,
    paren_right,
    /// `.{`, a struct.
    dot_brace_left,
    /// `{`, a map.
    brace_left,
    brace_right,
    bracket_left,
    bracket_right,
    /// `.name`: a struct field's name or an enum literal.
    identifier,
    /// `.name(`: a union case with its payload.
    union_case,
    /// `"…"` without escapes: its bytes are the value.
    string,
    /// `"…"` with escapes, all valid.
    string_escaped,
    /// `\\…` to the end of its line: one line of a multiline string.
    string_line,
    integer,
    float,
    true,
    false,
    null,
    end_of_file,
    invalid,
};

pub const Token = struct {
    tag: Tag,
    /// Byte offsets into the source: `start` included, `end` excluded.
    start: u32,
    end: u32,
};

pub const Tokenizer = struct {
    source: []const u8,
    index: u32 = 0,

    pub fn init(source: []const u8) Tokenizer {
        assert(source.len <= std.math.maxInt(u32));
        return .{ .source = source };
    }

    pub fn next(tokenizer: *Tokenizer) Token {
        tokenizer.skip_space_and_comments();
        const start = tokenizer.index;
        assert(start <= tokenizer.source.len);
        if (start == tokenizer.source.len) {
            return .{ .tag = .end_of_file, .start = start, .end = start };
        }
        const tag = tokenizer.scan(tokenizer.source[start]);
        assert(tokenizer.index > start);
        return .{ .tag = tag, .start = start, .end = tokenizer.index };
    }

    fn skip_space_and_comments(tokenizer: *Tokenizer) void {
        const source = tokenizer.source;
        while (tokenizer.index < source.len) {
            const byte = source[tokenizer.index];
            if (byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r') {
                tokenizer.index += 1;
            } else if (byte == '/' and tokenizer.peek_byte(1) == '/') {
                while (tokenizer.index < source.len and source[tokenizer.index] != '\n') {
                    tokenizer.index += 1;
                }
            } else break;
        }
        assert(tokenizer.index <= source.len);
    }

    fn peek_byte(tokenizer: *const Tokenizer, offset: u32) u8 {
        const index = tokenizer.index + offset;
        return if (index < tokenizer.source.len) tokenizer.source[index] else 0;
    }

    fn scan(tokenizer: *Tokenizer, first: u8) Tag {
        tokenizer.index += 1;
        return switch (first) {
            ',' => .comma,
            '=' => .equal,
            ':' => .colon,
            ')' => .paren_right,
            '{' => .brace_left,
            '}' => .brace_right,
            '[' => .bracket_left,
            ']' => .bracket_right,
            '.' => tokenizer.scan_dot(),
            '"' => tokenizer.scan_string(),
            '\\' => tokenizer.scan_string_line(),
            '-' => tokenizer.scan_minus(),
            '0'...'9' => tokenizer.scan_number(),
            'a'...'z', 'A'...'Z', '_' => tokenizer.scan_word(),
            else => .invalid,
        };
    }

    /// After `.`: `.{`, `.name(` or `.name`.
    fn scan_dot(tokenizer: *Tokenizer) Tag {
        const first = tokenizer.peek_byte(0);
        if (first == '{') {
            tokenizer.index += 1;
            return .dot_brace_left;
        }
        if (!is_identifier_start(first)) return .invalid;
        while (is_identifier_byte(tokenizer.peek_byte(0))) tokenizer.index += 1;
        if (tokenizer.peek_byte(0) == '(') {
            tokenizer.index += 1;
            return .union_case;
        }
        return .identifier;
    }

    /// After `"`: to the closing quote on the same line, checking every escape.
    fn scan_string(tokenizer: *Tokenizer) Tag {
        var escaped = false;
        while (true) {
            const byte = tokenizer.peek_byte(0);
            if (byte == '"') {
                tokenizer.index += 1;
                return if (escaped) .string_escaped else .string;
            }
            if (byte == '\n' or is_control(byte) or tokenizer.index >= tokenizer.source.len) {
                return .invalid;
            }
            tokenizer.index += 1;
            if (byte == '\\') {
                if (!tokenizer.scan_escape()) return .invalid;
                escaped = true;
            }
        }
    }

    /// After `\` in a string: `n t r " \ / b f`, `xHH` or `u{H…}` (at most 6 digits, a
    /// Unicode scalar value).
    fn scan_escape(tokenizer: *Tokenizer) bool {
        const byte = tokenizer.peek_byte(0);
        tokenizer.index += 1;
        switch (byte) {
            'n', 't', 'r', '"', '\\', '/', 'b', 'f' => return true,
            'x' => {
                if (!is_hex(tokenizer.peek_byte(0)) or !is_hex(tokenizer.peek_byte(1))) {
                    return false;
                }
                tokenizer.index += 2;
                return true;
            },
            'u' => return tokenizer.scan_unicode_escape(),
            else => return false,
        }
    }

    fn scan_unicode_escape(tokenizer: *Tokenizer) bool {
        if (tokenizer.peek_byte(0) != '{') return false;
        tokenizer.index += 1;
        var value: u32 = 0;
        var digits: u32 = 0;
        while (is_hex(tokenizer.peek_byte(0))) : (digits += 1) {
            if (digits == 6) return false;
            value = value * 16 + hex_value(tokenizer.peek_byte(0));
            tokenizer.index += 1;
        }
        if (digits == 0 or tokenizer.peek_byte(0) != '}') return false;
        tokenizer.index += 1;
        assert(digits <= 6);
        return value <= 0x10ffff and !(value >= 0xd800 and value <= 0xdfff);
    }

    /// After `\`: a second `\` starts a string line that runs to the end of its line.
    fn scan_string_line(tokenizer: *Tokenizer) Tag {
        if (tokenizer.peek_byte(0) != '\\') return .invalid;
        tokenizer.index += 1;
        while (tokenizer.index < tokenizer.source.len) {
            const byte = tokenizer.source[tokenizer.index];
            if (byte == '\n') break;
            if (byte != '\r' and byte != '\t' and is_control(byte)) return .invalid;
            tokenizer.index += 1;
        }
        return .string_line;
    }

    fn scan_minus(tokenizer: *Tokenizer) Tag {
        const first = tokenizer.peek_byte(0);
        if (first >= '0' and first <= '9') {
            tokenizer.index += 1;
            return tokenizer.scan_number();
        }
        if (first == 'i' and tokenizer.peek_byte(1) == 'n' and tokenizer.peek_byte(2) == 'f' and
            !is_identifier_byte(tokenizer.peek_byte(3)))
        {
            tokenizer.index += 3;
            return .float;
        }
        return .invalid;
    }

    /// After the first digit: `0x`, `0o`, `0b`, or decimal with an optional fraction and
    /// exponent. `_` may stand between two digits, but not after a leading zero or in the
    /// exponent.
    fn scan_number(tokenizer: *Tokenizer) Tag {
        const first = tokenizer.source[tokenizer.index - 1];
        assert(first >= '0' and first <= '9');
        const prefix = tokenizer.peek_byte(0);
        if (first == '0' and (prefix == 'x' or prefix == 'o' or prefix == 'b')) {
            tokenizer.index += 1;
            const base: u8 = switch (prefix) {
                'x' => 16,
                'o' => 8,
                'b' => 2,
                else => unreachable,
            };
            if (!tokenizer.scan_digits(base, true)) return .invalid;
            return tokenizer.end_of_number(.integer);
        }
        if (first == '0') {
            // A leading zero stands alone: neither `01` nor `0_1`.
            if (is_digit(prefix, 10) or prefix == '_') {
                _ = tokenizer.scan_digits(10, false);
                return .invalid;
            }
        } else if (!tokenizer.scan_digits(10, false)) return .invalid;
        var tag: Tag = .integer;
        if (tokenizer.peek_byte(0) == '.' and is_digit(tokenizer.peek_byte(1), 10)) {
            tokenizer.index += 1;
            if (!tokenizer.scan_digits(10, true)) return .invalid;
            tag = .float;
        }
        const exponent = tokenizer.peek_byte(0);
        if (exponent == 'e' or exponent == 'E') {
            tokenizer.index += 1;
            const sign = tokenizer.peek_byte(0);
            if (sign == '+' or sign == '-') tokenizer.index += 1;
            if (!is_digit(tokenizer.peek_byte(0), 10)) return .invalid;
            while (is_digit(tokenizer.peek_byte(0), 10)) tokenizer.index += 1;
            tag = .float;
        }
        return tokenizer.end_of_number(tag);
    }

    /// Digits of `base`, with `_` only between two digits. `required`: at least one.
    fn scan_digits(tokenizer: *Tokenizer, base: u8, required: bool) bool {
        assert(base == 2 or base == 8 or base == 10 or base == 16);
        var count: u32 = 0;
        var previous_digit = !required;
        while (true) {
            const byte = tokenizer.peek_byte(0);
            if (is_digit(byte, base)) {
                previous_digit = true;
                count += 1;
            } else if (byte == '_') {
                if (!previous_digit or !is_digit(tokenizer.peek_byte(1), base)) return false;
                previous_digit = false;
            } else break;
            tokenizer.index += 1;
        }
        return !required or count > 0;
    }

    /// A number ends at a byte that can't continue a word.
    fn end_of_number(tokenizer: *Tokenizer, tag: Tag) Tag {
        assert(tag == .integer or tag == .float);
        const byte = tokenizer.peek_byte(0);
        if (is_identifier_byte(byte) or byte == '.') return .invalid;
        return tag;
    }

    fn scan_word(tokenizer: *Tokenizer) Tag {
        const start = tokenizer.index - 1;
        while (is_identifier_byte(tokenizer.peek_byte(0))) tokenizer.index += 1;
        const word = tokenizer.source[start..tokenizer.index];
        assert(word.len > 0);
        const words = [_]struct { []const u8, Tag }{
            .{ "true", .true },
            .{ "false", .false },
            .{ "null", .null },
            .{ "nan", .float },
            .{ "inf", .float },
        };
        for (words) |entry| {
            if (std.mem.eql(u8, word, entry[0])) return entry[1];
        }
        return .invalid;
    }
};

fn is_identifier_start(byte: u8) bool {
    return (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or byte == '_';
}

fn is_identifier_byte(byte: u8) bool {
    return is_identifier_start(byte) or (byte >= '0' and byte <= '9');
}

fn is_control(byte: u8) bool {
    return byte < 0x20 or byte == 0x7f;
}

fn is_hex(byte: u8) bool {
    return is_digit(byte, 16);
}

fn is_digit(byte: u8, base: u8) bool {
    return switch (base) {
        2 => byte == '0' or byte == '1',
        8 => byte >= '0' and byte <= '7',
        10 => byte >= '0' and byte <= '9',
        16 => (byte >= '0' and byte <= '9') or (byte >= 'a' and byte <= 'f') or
            (byte >= 'A' and byte <= 'F'),
        else => unreachable,
    };
}

fn hex_value(byte: u8) u32 {
    assert(is_hex(byte));
    return switch (byte) {
        '0'...'9' => byte - '0',
        'a'...'f' => byte - 'a' + 10,
        'A'...'F' => byte - 'A' + 10,
        else => unreachable,
    };
}

fn expect_tags(source: []const u8, expected: []const Tag) !void {
    var tokenizer: Tokenizer = .init(source);
    for (expected) |tag| try std.testing.expectEqual(tag, tokenizer.next().tag);
    try std.testing.expectEqual(Tag.end_of_file, tokenizer.next().tag);
}

test "punctuation, identifiers and union cases" {
    try expect_tags(".{ .a = .b, .c = .d(1) } // comment\n{ \"k\": [ ] }", &.{
        .dot_brace_left, .identifier,  .equal,      .identifier, .comma,
        .identifier,     .equal,       .union_case, .integer,    .paren_right,
        .brace_right,    .brace_left,  .string,     .colon,      .bracket_left,
        .bracket_right,  .brace_right,
    });
}

test "numbers and words" {
    const source = "0 -12 1_000 0x1F 0o17 0b1_0 1.5 2e10 -3.0e-2 nan inf -inf true false null";
    try expect_tags(source, &.{
        .integer, .integer, .integer, .integer, .integer, .integer, .float,
        .float,   .float,   .float,   .float,   .float,   .true,    .false,
        .null,
    });
    try expect_tags("01", &.{.invalid});
    try expect_tags("0_1", &.{.invalid});
    try expect_tags("-0_1", &.{.invalid});
    try expect_tags("0 -0 0.5 0e5 1e+10 1_0.0_1", &.{
        .integer, .integer, .float, .float, .float, .float,
    });
    try expect_tags("1e4_00", &.{ .invalid, .invalid });
    try expect_tags("1e", &.{.invalid});
    try expect_tags("1e-", &.{.invalid});
    try expect_tags("1__0", &.{ .invalid, .invalid });
    try expect_tags("1_", &.{ .invalid, .invalid });
    try expect_tags("12ab", &.{ .invalid, .invalid });
    try expect_tags("nil", &.{.invalid});
}

test "strings, escapes and string lines" {
    try expect_tags("\"plain\" \"a\\n\\u{1F600}\\x41\"", &.{ .string, .string_escaped });
    try expect_tags("\"\\q\"", &.{ .invalid, .invalid });
    try expect_tags("\"\\u{d800}\"", &.{ .invalid, .invalid });
    try expect_tags("\"open", &.{.invalid});
    try expect_tags("\\\\ one\n\\\\ two\n", &.{ .string_line, .string_line });
}
