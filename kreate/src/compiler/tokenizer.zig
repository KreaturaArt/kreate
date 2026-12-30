//! The tokens of a `.krt` file (spec §2, §14.1). Like Zig's `std.zig.Tokenizer`, it switches
//! on a token's first byte, but each kind of token is then scanned by a function of its own,
//! not by states of one labeled switch, which would outgrow the 70-line limit. Lexing is
//! line-independent (goals §1): every line starts in code mode, no token holds a newline, and
//! an invalid token runs to the end of its line, where lexing resumes. Only the bytes read so
//! far on a line switch the mode: `|`, `?`, `#` and `///` start a line token that runs to the
//! end of the line, `"` a string.
//!
//! A token is its tag and its start; its end is found by lexing again from the start
//! (`token_end`), as Zig's Ast does. The scan that rejects a token records why, and
//! `invalid_reason` lexes the token again to read that reason, so no second set of rules
//! decides it.

const std = @import("std");
const builtin = @import("builtin");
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
        return line_tokens.contains(tag);
    }

    /// The keyword's word, or null for any other tag.
    pub fn keyword(tag: Tag) ?[]const u8 {
        const name = @tagName(tag);
        if (!std.mem.startsWith(u8, name, "keyword_")) return null;
        return name["keyword_".len..];
    }
};

/// A set of tokens; those the parser decides by are in token_sets.zig.
pub const TagSet = std.EnumSet(Tag);

/// The tokens that run to the end of their line.
pub const line_tokens: TagSet = .initMany(&.{ .prose, .prompt, .tag, .note });

pub const Token = struct {
    tag: Tag,
    start: u32,
    end: u32,
};

/// UTF-8's byte order mark, which a file may start with (§2.1.7).
pub const byte_order_mark = "\xef\xbb\xbf";

/// The length of the byte order mark that starts `source`, or 0 if none does.
pub fn byte_order_mark_length(source: []const u8) u32 {
    const length: u32 = if (std.mem.startsWith(u8, source, byte_order_mark)) 3 else 0;
    assert(length <= source.len);
    return length;
}

/// The 31 words of §2.5, from `core.keywords`, each with its tag. A word of that list without
/// a `keyword_` tag doesn't compile.
const keyword_map: std.StaticStringMap(Tag) = .initComptime(pairs: {
    const words = @import("core").keywords.keywords;
    var pairs: [words.len]struct { []const u8, Tag } = undefined;
    for (words, &pairs) |word, *pair| pair.* = .{ word, @field(Tag, "keyword_" ++ word) };
    break :pairs pairs;
});

/// The keyword a word is, if any.
pub fn keyword_tag(word: []const u8) ?Tag {
    const tag = keyword_map.get(word) orelse return null;
    assert(std.mem.eql(u8, tag.keyword().?, word));
    return tag;
}

// Every `keyword_` tag is a word of §2.5, so the list and the tags can't drift apart.
comptime {
    var count: u32 = 0;
    for (@typeInfo(Tag).@"enum".field_names) |name| {
        if (!std.mem.startsWith(u8, name, "keyword_")) continue;
        const word = name["keyword_".len..];
        if (keyword_map.get(word) != @field(Tag, name)) @compileError("not in §2.5: " ++ word);
        count += 1;
    }
    if (count != keyword_map.keys().len) @compileError("keyword tags != §2.5");
}

pub const Tokenizer = struct {
    source: []const u8,
    index: u32,
    /// Why the token `next` returned last is invalid; null when it is valid.
    invalid_reason: ?InvalidReason,

    /// A tokenizer at the start of `source`, after its byte order mark if it has one.
    pub fn init(source: []const u8) Tokenizer {
        assert(source.len <= limits.file_bytes_max);
        const start = byte_order_mark_length(source);
        return .{ .source = source, .index = start, .invalid_reason = null };
    }

    /// A tokenizer that starts at `index`, a token's start or a line's.
    pub fn init_at(source: []const u8, index: u32) Tokenizer {
        assert(index <= source.len);
        return .{ .source = source, .index = index, .invalid_reason = null };
    }

    pub fn next(tokenizer: *Tokenizer) Token {
        tokenizer.invalid_reason = null;
        tokenizer.skip_space_and_comments();
        const start = tokenizer.index;
        if (start == tokenizer.source.len) {
            return .{ .tag = .end_of_file, .start = start, .end = start };
        }
        var tag = tokenizer.scan();
        assert(tokenizer.index > start);
        assert((tag == .invalid) == (tokenizer.invalid_reason != null));
        if (tag == .invalid) tokenizer.skip_line();
        if (tag.is_line_token() and tokenizer.index - start > limits.line_token_bytes_max) {
            tag = tokenizer.reject(.line_token_too_long);
        }
        return .{ .tag = tag, .start = start, .end = tokenizer.index };
    }

    /// Ends the scan of an invalid token, recording why it is invalid.
    fn reject(tokenizer: *Tokenizer, reason: InvalidReason) Tag {
        assert(tokenizer.invalid_reason == null);
        assert(tokenizer.index <= tokenizer.source.len);
        tokenizer.invalid_reason = reason;
        return .invalid;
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
        return line_text_problem(tokenizer.source, tokenizer.index + 2) == null;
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
            '!' => tokenizer.scan_bang(),
            else => tokenizer.scan_stray(first),
        };
    }

    /// After `!`: only `!=` is a token (§2.4.5).
    fn scan_bang(tokenizer: *Tokenizer) Tag {
        assert(tokenizer.source[tokenizer.index - 1] == '!');
        if (tokenizer.peek(0) != '=') return tokenizer.reject(.unexpected_byte);
        tokenizer.index += 1;
        return .bang_equal;
    }

    /// A byte that starts no token, and why: a control byte, a stray `\r`, bad UTF-8, or a
    /// byte (a valid UTF-8 character included) that code has no use for.
    fn scan_stray(tokenizer: *Tokenizer, first: u8) Tag {
        assert(tokenizer.source[tokenizer.index - 1] == first);
        // Space and line ends, `\r\n` included, were skipped before the token.
        assert(first != '\n' and !(first == '\r' and tokenizer.peek(0) == '\n'));
        if (first == '\r') return tokenizer.reject(.stray_carriage_return);
        if (is_control(first)) return tokenizer.reject(.control_byte);
        if (first >= 0x80 and !tokenizer.skip_utf8_sequence(first)) {
            return tokenizer.reject(.not_utf8);
        }
        return tokenizer.reject(.unexpected_byte);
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
        const problem = line_text_problem(tokenizer.source, tokenizer.index);
        tokenizer.skip_line();
        return if (problem) |reason| tokenizer.reject(reason) else tag;
    }

    /// After `/`: `///` a note, `//!` reserved, else a lone `/`. Plain comments were skipped.
    fn scan_slash(tokenizer: *Tokenizer) Tag {
        if (tokenizer.peek(0) != '/') return .slash;
        if (tokenizer.peek(1) == '/' and tokenizer.peek(2) != '/') {
            tokenizer.index += 2;
            return tokenizer.scan_line_token(.note);
        }
        if (tokenizer.peek(1) == '!') return tokenizer.reject(.reserved_comment);
        // A comment that wasn't skipped: its text after `//` is invalid.
        const problem = line_text_problem(tokenizer.source, tokenizer.index + 1);
        assert(problem != null);
        return tokenizer.reject(problem.?);
    }

    /// After `"`: to the closing quote on this line; escapes `\"` and `\\` only.
    fn scan_quoted(tokenizer: *Tokenizer, tag: Tag) Tag {
        assert(tag == .string or tag == .identifier);
        while (!tokenizer.at_line_end()) {
            const byte = tokenizer.peek(0);
            if (byte == '\r') return tokenizer.reject(.stray_carriage_return);
            if (is_control(byte)) return tokenizer.reject(.control_byte);
            tokenizer.index += 1;
            if (byte == '"') return tag;
            if (byte == '\\') {
                if (tokenizer.at_line_end()) return tokenizer.reject(.unclosed_string);
                const escaped = tokenizer.peek(0);
                if (escaped != '"' and escaped != '\\') {
                    return tokenizer.reject(.bad_string_escape);
                }
                tokenizer.index += 1;
            } else if (byte >= 0x80) {
                if (!tokenizer.skip_utf8_sequence(byte)) return tokenizer.reject(.not_utf8);
            }
        }
        return tokenizer.reject(.unclosed_string);
    }

    /// At the end of the source, or at a `\n` or `\r\n` line end.
    fn at_line_end(tokenizer: *const Tokenizer) bool {
        if (tokenizer.at_end()) return true;
        const byte = tokenizer.peek(0);
        return byte == '\n' or (byte == '\r' and tokenizer.peek(1) == '\n');
    }

    /// After the first byte of a multi-byte UTF-8 sequence, its continuation bytes.
    fn skip_utf8_sequence(tokenizer: *Tokenizer, first: u8) bool {
        const start = tokenizer.index - 1;
        assert(tokenizer.source[start] == first);
        const length = utf8_sequence_length(tokenizer.source, start) orelse return false;
        tokenizer.index = start + length;
        assert(tokenizer.index <= tokenizer.source.len);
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
        if (!is_identifier_start(first)) return tokenizer.reject(.unexpected_byte);
        tokenizer.skip_identifier();
        return .builtin;
    }

    /// After `.`: `.name` or `.@"…"`. A digit after the `.` starts neither (`.5`).
    fn scan_dot(tokenizer: *Tokenizer) Tag {
        assert(tokenizer.source[tokenizer.index - 1] == '.');
        const first = tokenizer.peek(0);
        if (first == '@' and tokenizer.peek(1) == '"') {
            tokenizer.index += 2;
            // An invalid name has its reason from `scan_quoted`.
            return if (tokenizer.scan_quoted(.identifier) == .identifier) .dot_name else .invalid;
        }
        if (is_digit(first)) return tokenizer.reject(.dot_then_digit);
        if (!is_identifier_start(first)) return tokenizer.reject(.unexpected_byte);
        tokenizer.skip_identifier();
        return .dot_name;
    }

    /// After the first digit: `123` or `1.5`. A letter or `_` right after a number is
    /// invalid, so `1e3` is neither a number nor a name, and so is a `.` after a decimal
    /// (`1.5.2`).
    fn scan_number(tokenizer: *Tokenizer) Tag {
        assert(is_digit(tokenizer.source[tokenizer.index - 1]));
        while (is_digit(tokenizer.peek(0))) tokenizer.index += 1;
        var tag: Tag = .integer;
        if (tokenizer.peek(0) == '.' and is_digit(tokenizer.peek(1))) {
            tokenizer.index += 1;
            while (is_digit(tokenizer.peek(0))) tokenizer.index += 1;
            tag = .float;
        }
        const after = tokenizer.peek(0);
        assert(!is_digit(after));
        if (is_identifier_byte(after)) return tokenizer.reject(.number_then_letter);
        if (after == '.' and tag == .float) return tokenizer.reject(.decimal_then_dot);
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

/// What makes the bytes from `start` to the end of the line invalid line text, or null if
/// they are valid: UTF-8 without tabs, control bytes or a stray `\r` (goals §1.6). The first
/// problem on the line is the one named. A `\r` right before the `\n` ends the line.
fn line_text_problem(source: []const u8, start: u32) ?InvalidReason {
    assert(start <= source.len);
    var index = start;
    while (index < source.len) {
        const byte = source[index];
        if (byte == '\n') return null;
        if (byte == '\r') {
            if (index + 1 < source.len and source[index + 1] == '\n') return null;
            return .stray_carriage_return;
        }
        if (is_control(byte)) return .control_byte;
        const length = utf8_sequence_length(source, index) orelse return .not_utf8;
        assert(length >= 1 and index + length <= source.len);
        index += length;
    }
    return null;
}

/// The length of the valid UTF-8 sequence that starts at `index`, or null if none does.
fn utf8_sequence_length(source: []const u8, index: u32) ?u32 {
    assert(index < source.len);
    const length = std.unicode.utf8ByteSequenceLength(source[index]) catch return null;
    if (length == 1) return 1;
    if (index + length > source.len) return null;
    _ = std.unicode.utf8Decode(source[index..][0..length]) catch return null;
    return length;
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

/// The end of the token with tag `tag` that starts at `start`. An `end_of_file` token holds
/// no bytes: an inline head's starts at the head's end, where the full source goes on (`}`).
/// A line token or an invalid token ends where its line does, which is found without
/// checking its text again (up to 1024 bytes of UTF-8); any other token is lexed again from
/// its start.
pub fn token_end(source: []const u8, start: u32, tag: Tag) u32 {
    assert(start <= source.len);
    if (tag == .end_of_file) return start;
    if (!tag.is_line_token() and tag != .invalid) return token_end_lexed(source, start, tag);
    assert(start < source.len);
    var tokenizer: Tokenizer = .init_at(source, start);
    tokenizer.skip_line();
    assert(tokenizer.index > start);
    if (builtin.mode == .debug) assert(tokenizer.index == token_end_lexed(source, start, tag));
    return tokenizer.index;
}

/// The end of the token that starts at `start`, found by lexing it again.
fn token_end_lexed(source: []const u8, start: u32, tag: Tag) u32 {
    var tokenizer: Tokenizer = .init_at(source, start);
    const token = tokenizer.next();
    assert(token.start == start);
    assert(token.tag == tag);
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
    decimal_then_dot,
    dot_then_digit,
    unexpected_byte,

    pub fn message(reason: InvalidReason) []const u8 {
        return switch (reason) {
            .reserved_comment => "'//!' is reserved: write '//' for a comment",
            .control_byte => "a control byte, or a tab in a line token, string or comment",
            .stray_carriage_return => "a '\\r' that isn't part of a '\\r\\n' line end",
            .not_utf8 => "not valid UTF-8",
            .unclosed_string => "the string isn't closed on its line",
            .bad_string_escape => "a string's only escapes are '\\\"' and '\\\\'",
            .line_token_too_long => "a line token longer than 1024 bytes",
            .number_then_letter => "a number runs into a letter",
            .decimal_then_dot => "a decimal can't be followed by '.'",
            .dot_then_digit => "a '.' then a digit: a dot name starts with a letter, " ++
                "and a decimal has a digit before its '.' (0.5)",
            .unexpected_byte => "this byte starts no token",
        };
    }
};

/// Why the invalid token at `start` is invalid: the reason its scan recorded.
pub fn invalid_reason(source: []const u8, start: u32) InvalidReason {
    var tokenizer: Tokenizer = .init_at(source, start);
    const token = tokenizer.next();
    assert(token.start == start);
    assert(token.tag == .invalid);
    return tokenizer.invalid_reason.?;
}
