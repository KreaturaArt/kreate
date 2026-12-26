//! The tokens of a `.krt` file (spec §2, §14.1), as a state machine in the style of Zig's
//! `std.zig.Tokenizer`. Lexing is line-independent (goals §1): every line starts in code mode,
//! no token holds a newline, and an invalid token runs to the end of its line, where lexing
//! resumes. Only the bytes read so far on a line switch the mode: `|`, `?`, `#` and `///`
//! start a line token that runs to the end of the line, `"` a string.
//!
//! A token is its tag and its start; its end is found by lexing again from the start
//! (`token_end`), as Zig's Ast does. `invalid_reason` says why an invalid token is invalid.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;

pub const Tag = enum(u8) {
    /// `| text`, one output line.
    prose,
    /// `? title`, an option's title.
    prompt,
    /// `# tag`.
    tag,
    /// `/// note`, exactly three slashes.
    note,
    string,
    /// `name` or `@"any string"`.
    identifier,
    /// `.name` or `.@"any string"`.
    dot_name,
    /// `@name`.
    builtin,
    integer,
    float,
    paren_left,
    paren_right,
    bracket_left,
    bracket_right,
    comma,
    colon,
    equal,
    equal_equal,
    bang_equal,
    less,
    less_equal,
    greater,
    greater_equal,
    plus,
    minus,
    star,
    slash,
    keyword_actor,
    keyword_again,
    keyword_also,
    keyword_and,
    keyword_area,
    keyword_ask,
    keyword_bark,
    keyword_character,
    keyword_cue,
    keyword_do,
    keyword_else,
    keyword_end,
    keyword_enum,
    keyword_extern,
    keyword_finish,
    keyword_function,
    keyword_go,
    keyword_has,
    keyword_if,
    keyword_lacks,
    keyword_needs,
    keyword_not,
    keyword_on,
    keyword_once,
    keyword_or,
    keyword_routine,
    keyword_say,
    keyword_side,
    keyword_var,
    keyword_wants,
    keyword_with,
    /// Runs to the end of its line; `invalid_reason` says why.
    invalid,
    end_of_file,

    pub fn is_line_token(tag: Tag) bool {
        return tag == .prose or tag == .prompt or tag == .tag or tag == .note;
    }

    /// The keyword's word, or null for any other tag.
    pub fn keyword(tag: Tag) ?[]const u8 {
        const name = @tagName(tag);
        if (!std.mem.startsWith(u8, name, "keyword_")) return null;
        return name["keyword_".len..];
    }
};

pub const Token = struct {
    tag: Tag,
    start: u32,
    end: u32,
};

/// The keyword a word is, if any: the 31 words of §2.5.
pub fn keyword_tag(word: []const u8) ?Tag {
    inline for (@typeInfo(Tag).@"enum".field_names) |name| {
        if (comptime std.mem.startsWith(u8, name, "keyword_")) {
            if (std.mem.eql(u8, word, name["keyword_".len..])) return @field(Tag, name);
        }
    }
    return null;
}

comptime {
    var count: u32 = 0;
    for (@typeInfo(Tag).@"enum".field_names) |name| {
        if (std.mem.startsWith(u8, name, "keyword_")) count += 1;
    }
    if (count != @import("core").keywords.keywords.len) @compileError("keyword tags != §2.5");
}

pub const Tokenizer = struct {
    source: []const u8,
    index: u32,

    pub fn init(source: []const u8) Tokenizer {
        assert(source.len <= limits.file_bytes_max);
        return .{ .source = source, .index = 0 };
    }

    /// A tokenizer that starts at `index`, a token's start or a line's.
    pub fn init_at(source: []const u8, index: u32) Tokenizer {
        assert(index <= source.len);
        return .{ .source = source, .index = index };
    }

    pub fn next(tokenizer: *Tokenizer) Token {
        tokenizer.skip_space_and_comments();
        const start = tokenizer.index;
        if (start == tokenizer.source.len) {
            return .{ .tag = .end_of_file, .start = start, .end = start };
        }
        var tag = tokenizer.scan();
        assert(tokenizer.index > start);
        if (tag == .invalid) tokenizer.skip_line();
        if (tag.is_line_token() and tokenizer.index - start > limits.line_token_bytes_max) {
            tag = .invalid;
        }
        return .{ .tag = tag, .start = start, .end = tokenizer.index };
    }

    fn peek(tokenizer: *const Tokenizer, offset: u32) u8 {
        const index = tokenizer.index + offset;
        return if (index < tokenizer.source.len) tokenizer.source[index] else 0;
    }

    fn at_end(tokenizer: *const Tokenizer) bool {
        return tokenizer.index >= tokenizer.source.len;
    }

    /// Spaces, tabs, newlines (`\r\n` too) and `//` comments, which are skipped unless they
    /// are invalid: `//!`, or a comment holding a control byte. A stray `\r` stops here.
    fn skip_space_and_comments(tokenizer: *Tokenizer) void {
        while (!tokenizer.at_end()) {
            const byte = tokenizer.peek(0);
            if (byte == ' ' or byte == '\t' or byte == '\n') {
                tokenizer.index += 1;
            } else if (byte == '\r' and tokenizer.peek(1) == '\n') {
                tokenizer.index += 2;
            } else if (byte == '/' and tokenizer.peek(1) == '/' and tokenizer.is_plain_comment()) {
                tokenizer.skip_line();
            } else break;
        }
    }

    /// `//` or `////…` with valid text, but not `///` (a note) and not `//!` (reserved).
    fn is_plain_comment(tokenizer: *const Tokenizer) bool {
        assert(tokenizer.peek(0) == '/' and tokenizer.peek(1) == '/');
        const third = tokenizer.peek(2);
        if (third == '!') return false;
        if (third == '/' and tokenizer.peek(3) != '/') return false;
        return line_text_is_valid(tokenizer.source, tokenizer.index + 2);
    }

    /// Moves to the line's `\n` (or `\r\n`), which isn't part of any token.
    fn skip_line(tokenizer: *Tokenizer) void {
        while (!tokenizer.at_end()) : (tokenizer.index += 1) {
            const byte = tokenizer.peek(0);
            if (byte == '\n' or (byte == '\r' and tokenizer.peek(1) == '\n')) return;
        }
    }

    fn scan(tokenizer: *Tokenizer) Tag {
        const first = tokenizer.peek(0);
        tokenizer.index += 1;
        return switch (first) {
            '|' => tokenizer.scan_line_token(.prose),
            '?' => tokenizer.scan_line_token(.prompt),
            '#' => tokenizer.scan_line_token(.tag),
            '/' => tokenizer.scan_slash(),
            '"' => tokenizer.scan_quoted(.string),
            '@' => tokenizer.scan_at(),
            '.' => tokenizer.scan_dot(),
            '0'...'9' => tokenizer.scan_number(),
            'a'...'z', 'A'...'Z', '_' => tokenizer.scan_word(),
            '(' => .paren_left,
            ')' => .paren_right,
            '[' => .bracket_left,
            ']' => .bracket_right,
            ',' => .comma,
            ':' => .colon,
            '+' => .plus,
            '-' => .minus,
            '*' => .star,
            '=' => tokenizer.scan_pair('=', .equal_equal, .equal),
            '<' => tokenizer.scan_pair('=', .less_equal, .less),
            '>' => tokenizer.scan_pair('=', .greater_equal, .greater),
            '!' => tokenizer.scan_pair('=', .bang_equal, .invalid),
            else => .invalid,
        };
    }

    fn scan_pair(tokenizer: *Tokenizer, second: u8, paired: Tag, single: Tag) Tag {
        assert(tokenizer.index > 0);
        if (tokenizer.peek(0) != second) return single;
        tokenizer.index += 1;
        return paired;
    }

    /// After the sigil: the rest of the line, every byte visible (goals §1.6).
    fn scan_line_token(tokenizer: *Tokenizer, tag: Tag) Tag {
        assert(tag.is_line_token());
        const valid = line_text_is_valid(tokenizer.source, tokenizer.index);
        tokenizer.skip_line();
        return if (valid) tag else .invalid;
    }

    /// After `/`: `///` a note, `//!` reserved, else a lone `/`. Plain comments were skipped.
    fn scan_slash(tokenizer: *Tokenizer) Tag {
        if (tokenizer.peek(0) != '/') return .slash;
        if (tokenizer.peek(1) == '/' and tokenizer.peek(2) != '/') {
            tokenizer.index += 2;
            return tokenizer.scan_line_token(.note);
        }
        // `//!`, or a comment with a control byte in it.
        return .invalid;
    }

    /// After `"`: to the closing quote on this line; escapes `\"` and `\\` only.
    fn scan_quoted(tokenizer: *Tokenizer, tag: Tag) Tag {
        assert(tag == .string or tag == .identifier);
        while (!tokenizer.at_end()) {
            const byte = tokenizer.peek(0);
            if (byte == '\n' or is_control(byte)) return .invalid;
            tokenizer.index += 1;
            if (byte == '"') return tag;
            if (byte == '\\') {
                const escaped = tokenizer.peek(0);
                if (escaped != '"' and escaped != '\\') return .invalid;
                tokenizer.index += 1;
            } else if (byte >= 0x80) {
                if (!tokenizer.skip_utf8_sequence(byte)) return .invalid;
            }
        }
        return .invalid;
    }

    /// After the first byte of a multi-byte UTF-8 sequence, its continuation bytes.
    fn skip_utf8_sequence(tokenizer: *Tokenizer, first: u8) bool {
        const length = std.unicode.utf8ByteSequenceLength(first) catch return false;
        const start = tokenizer.index - 1;
        if (start + length > tokenizer.source.len) return false;
        _ = std.unicode.utf8Decode(tokenizer.source[start..][0..length]) catch return false;
        tokenizer.index = start + length;
        return true;
    }

    /// After `@`: `@"…"` an identifier, `@name` a built-in.
    fn scan_at(tokenizer: *Tokenizer) Tag {
        assert(tokenizer.source[tokenizer.index - 1] == '@');
        const first = tokenizer.peek(0);
        if (first == '"') {
            tokenizer.index += 1;
            return tokenizer.scan_quoted(.identifier);
        }
        if (!is_identifier_start(first)) return .invalid;
        tokenizer.skip_identifier();
        return .builtin;
    }

    /// After `.`: `.name` or `.@"…"`.
    fn scan_dot(tokenizer: *Tokenizer) Tag {
        assert(tokenizer.source[tokenizer.index - 1] == '.');
        const first = tokenizer.peek(0);
        if (first == '@' and tokenizer.peek(1) == '"') {
            tokenizer.index += 2;
            return if (tokenizer.scan_quoted(.identifier) == .identifier) .dot_name else .invalid;
        }
        if (!is_identifier_start(first)) return .invalid;
        tokenizer.skip_identifier();
        return .dot_name;
    }

    /// After the first digit: `123` or `1.5`. A letter right after a number is invalid, so
    /// `1e3` is neither a number nor a name.
    fn scan_number(tokenizer: *Tokenizer) Tag {
        while (is_digit(tokenizer.peek(0))) tokenizer.index += 1;
        var tag: Tag = .integer;
        if (tokenizer.peek(0) == '.' and is_digit(tokenizer.peek(1))) {
            tokenizer.index += 1;
            while (is_digit(tokenizer.peek(0))) tokenizer.index += 1;
            tag = .float;
        }
        const after = tokenizer.peek(0);
        if (is_identifier_byte(after) or (after == '.' and tag == .float)) return .invalid;
        return tag;
    }

    fn scan_word(tokenizer: *Tokenizer) Tag {
        const start = tokenizer.index - 1;
        assert(is_identifier_start(tokenizer.source[start]));
        tokenizer.skip_identifier();
        return keyword_tag(tokenizer.source[start..tokenizer.index]) orelse .identifier;
    }

    fn skip_identifier(tokenizer: *Tokenizer) void {
        while (is_identifier_byte(tokenizer.peek(0))) tokenizer.index += 1;
    }
};

/// The bytes from `start` to the end of the line are valid line text: UTF-8 without tabs,
/// control bytes or a stray `\r` (goals §1.6). A `\r` right before the `\n` ends the line.
fn line_text_is_valid(source: []const u8, start: u32) bool {
    assert(start <= source.len);
    var index = start;
    while (index < source.len) : (index += 1) {
        const byte = source[index];
        if (byte == '\n') break;
        if (byte == '\r') {
            if (index + 1 < source.len and source[index + 1] == '\n') break;
            return false;
        }
        if (is_control(byte)) return false;
    }
    return std.unicode.utf8ValidateSlice(source[start..index]);
}

fn is_control(byte: u8) bool {
    return byte < 0x20 or byte == 0x7f;
}

fn is_digit(byte: u8) bool {
    return byte >= '0' and byte <= '9';
}

fn is_identifier_start(byte: u8) bool {
    return (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or byte == '_';
}

fn is_identifier_byte(byte: u8) bool {
    return is_identifier_start(byte) or is_digit(byte);
}

/// A file's tokens as struct-of-arrays (goals §5.2): each token's tag and start, the last
/// one `end_of_file`.
pub const TokenList = struct {
    tags: []const Tag,
    starts: []const u32,

    pub fn count(tokens: *const TokenList) u32 {
        assert(tokens.tags.len == tokens.starts.len);
        return @intCast(tokens.tags.len);
    }
};

/// Lexes `source` into the caller's buffers.
pub fn tokenize(source: []const u8, tags: []Tag, starts: []u32) error{TokenBufferFull}!TokenList {
    assert(tags.len == starts.len);
    var tokenizer: Tokenizer = .init(source);
    var count: u32 = 0;
    while (true) {
        if (count == tags.len) return error.TokenBufferFull;
        const token = tokenizer.next();
        tags[count] = token.tag;
        starts[count] = token.start;
        count += 1;
        if (token.tag == .end_of_file) break;
    }
    assert(count >= 1);
    return .{ .tags = tags[0..count], .starts = starts[0..count] };
}

/// The end of the token that starts at `start`.
pub fn token_end(source: []const u8, start: u32) u32 {
    var tokenizer: Tokenizer = .init_at(source, start);
    const token = tokenizer.next();
    assert(token.start == start);
    return token.end;
}

pub const InvalidReason = enum {
    reserved_comment,
    control_byte,
    stray_carriage_return,
    not_utf8,
    unclosed_string,
    bad_string_escape,
    line_token_too_long,
    number_then_letter,
    unexpected_byte,

    pub fn message(reason: InvalidReason) []const u8 {
        return switch (reason) {
            .reserved_comment => "'//!' is reserved: write '//' for a comment",
            .control_byte => "a tab or control byte in a line token, string or comment",
            .stray_carriage_return => "a '\\r' that isn't part of a '\\r\\n' line end",
            .not_utf8 => "not valid UTF-8",
            .unclosed_string => "the string isn't closed on its line",
            .bad_string_escape => "a string's only escapes are '\\\"' and '\\\\'",
            .line_token_too_long => "a line token longer than 1024 bytes",
            .number_then_letter => "a number runs into a letter",
            .unexpected_byte => "this byte starts no token",
        };
    }
};

/// Why the invalid token at `start` is invalid.
pub fn invalid_reason(source: []const u8, start: u32) InvalidReason {
    const end = token_end(source, start);
    const text = source[start..end];
    assert(text.len > 0);
    if (std.mem.startsWith(u8, text, "//!")) return .reserved_comment;
    if (std.mem.indexOfScalar(u8, text, '\r') != null) return .stray_carriage_return;
    const line_token = text[0] == '|' or text[0] == '?' or text[0] == '#' or text[0] == '/';
    if (line_token and text.len > limits.line_token_bytes_max) return .line_token_too_long;
    for (text) |byte| {
        if (is_control(byte)) return .control_byte;
    }
    if (!std.unicode.utf8ValidateSlice(text)) return .not_utf8;
    if (line_token) return .unexpected_byte;
    const quoted = text[0] == '"' or std.mem.startsWith(u8, text, "@\"") or
        std.mem.startsWith(u8, text, ".@\"");
    if (quoted) {
        const body = text[std.mem.indexOfScalar(u8, text, '"').? + 1 ..];
        var index: usize = 0;
        while (index < body.len) : (index += 1) {
            if (body[index] == '"') return .unexpected_byte;
            if (body[index] == '\\') {
                if (index + 1 >= body.len) return .unclosed_string;
                if (body[index + 1] != '"' and body[index + 1] != '\\') return .bad_string_escape;
                index += 1;
            }
        }
        return .unclosed_string;
    }
    if (is_digit(text[0])) return .number_then_letter;
    return .unexpected_byte;
}
