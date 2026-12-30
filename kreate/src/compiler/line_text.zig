//! The second scanner (spec §2.3, §14.2, goals §2.7): it reads the bytes of one PROSE, PROMPT
//! or TAG token, as Zig decodes string escapes after tokenizing, and never sees more than that
//! token. It splits the text into pieces: literal text (escapes still written), the code head
//! of each inline form, `/` between text choices, the `}` that closes a form, and a final glue.
//! The parser reads each head with the code tokenizer and the expression grammar (M1.4).
//!
//! Inline forms nest only inside text choices, at most `inline_depth_max` braces deep; the
//! open forms are a bounded stack, so nothing recurses. A token's first error stops its scan.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer_module = @import("tokenizer.zig");

pub const inline_depth_max = limits.inline_nesting_max;

/// Where the token stands decides whether a final `\` is glue (§2.3.3).
pub const Kind = enum { prose, say_prompt, do_prompt, tag };

pub const PieceTag = enum(u8) {
    /// Literal text; its escapes are decoded by `decode_text`.
    text,
    /// The code after `{` up to the `}` that closes it: an expression, `{coins}`.
    expression_head,
    /// The code after `{` up to the `:` of a text form: `if c`, `@plural(n)`, `@em`.
    form_head,
    /// A `/` between two text choices.
    choice_separator,
    /// The `}` that closes an inline form.
    close,
    /// A final `\` (§9.3).
    glue,
};

pub const Piece = struct {
    tag: PieceTag,
    start: u32,
    end: u32,
};

pub const ErrorKind = enum {
    bad_escape,
    unclosed_inline,
    too_deep,
    glue_not_allowed,
    sigil_in_code,
    brace_in_code,
    stray_close,
    empty_inline,
    builtin_without_form,
    invalid_code,

    pub fn message(kind: ErrorKind) []const u8 {
        return switch (kind) {
            .bad_escape => "the escapes in text are '\\{', '\\}', '\\\\' and '\\/'",
            .unclosed_inline => "inline logic isn't closed with '}' on its line",
            .too_deep => "inline logic deeper than 3 braces",
            .glue_not_allowed => "glue ('\\' at the end) is for a text line or a 'say' title",
            .sigil_in_code => "'|', '?', '#' and '//' can't stand in inline code",
            .brace_in_code => "'{' opens inline logic only in text, not in code",
            .stray_close => "a '}' that closes nothing: write '\\}'",
            .empty_inline => "empty inline logic: '{}'",
            .builtin_without_form => "a built-in in inline logic takes '( )', ':' or both",
            .invalid_code => "this inline code doesn't read as code tokens",
        };
    }
};

pub const Error = struct {
    kind: ErrorKind,
    /// The byte offset in the source the error is at.
    offset: u32,
};

pub const Result = struct {
    pieces: []const Piece,
    /// The text after the sigil and its spaces, without trailing spaces.
    text_start: u32,
    text_end: u32,
    @"error": ?Error,
};

/// Scans the line token at `start`, whose end is `end`, into `pieces`. A token is at most
/// 1024 bytes, so `limits.line_token_bytes_max` pieces always fit.
pub fn scan(source: []const u8, start: u32, end: u32, kind: Kind, pieces: []Piece) Result {
    assert(start < end and end <= source.len);
    assert(pieces.len >= limits.line_token_bytes_max);
    const sigil = source[start];
    assert(sigil == '|' or sigil == '?' or sigil == '#');
    var text_start = start + 1;
    while (text_start < end and source[text_start] == ' ') text_start += 1;
    var text_end = end;
    while (text_end > text_start and source[text_end - 1] == ' ') text_end -= 1;
    var scanner: Scanner = .{
        .source = source,
        .end = text_end,
        .index = text_start,
        .pieces = pieces,
    };
    const failure = scanner.run(kind);
    return .{
        .pieces = pieces[0..scanner.count],
        .text_start = text_start,
        .text_end = text_end,
        .@"error" = failure,
    };
}

const Scanner = struct {
    source: []const u8,
    end: u32,
    index: u32,
    pieces: []Piece,
    count: u32 = 0,
    /// The open inline forms, by where each `{` stands.
    stack: core.BoundedStack(u32, inline_depth_max) = .{},
    /// Inside an open form's text choices (after its `:`), so `/` separates.
    text_start: u32 = 0,

    fn run(scanner: *Scanner, kind: Kind) ?Error {
        scanner.text_start = scanner.index;
        while (scanner.index < scanner.end) {
            const byte = scanner.source[scanner.index];
            switch (byte) {
                '\\' => if (scanner.escape(kind)) |failure| return failure,
                '{' => if (scanner.open()) |failure| return failure,
                '}' => {
                    const opened = scanner.stack.pop() orelse
                        return .{ .kind = .stray_close, .offset = scanner.index };
                    _ = opened;
                    scanner.flush_text();
                    scanner.add(.close, scanner.index, scanner.index + 1);
                    scanner.index += 1;
                    scanner.text_start = scanner.index;
                },
                '/' => if (!scanner.stack.is_empty()) {
                    scanner.flush_text();
                    scanner.add(.choice_separator, scanner.index, scanner.index + 1);
                    scanner.index += 1;
                    scanner.text_start = scanner.index;
                } else {
                    scanner.index += 1;
                },
                else => scanner.index += 1,
            }
        }
        if (scanner.stack.top()) |opened| return .{ .kind = .unclosed_inline, .offset = opened.* };
        scanner.flush_text();
        return null;
    }

    /// At `\`: an escape, or glue as the text's last byte.
    fn escape(scanner: *Scanner, kind: Kind) ?Error {
        assert(scanner.source[scanner.index] == '\\');
        if (scanner.index + 1 == scanner.end) {
            if (kind == .tag or kind == .do_prompt) {
                return .{ .kind = .glue_not_allowed, .offset = scanner.index };
            }
            if (!scanner.stack.is_empty()) {
                return .{ .kind = .unclosed_inline, .offset = scanner.stack.top().?.* };
            }
            scanner.flush_text();
            scanner.add(.glue, scanner.index, scanner.index + 1);
            scanner.index += 1;
            scanner.text_start = scanner.index;
            return null;
        }
        const escaped = scanner.source[scanner.index + 1];
        if (escaped != '{' and escaped != '}' and escaped != '\\' and escaped != '/') {
            return .{ .kind = .bad_escape, .offset = scanner.index };
        }
        scanner.index += 2;
        return null;
    }

    /// At `{`: the form's code head, up to its `}` (an expression) or `:` (a text form).
    fn open(scanner: *Scanner) ?Error {
        const brace = scanner.index;
        assert(scanner.source[brace] == '{');
        scanner.flush_text();
        scanner.stack.push(brace) catch return .{ .kind = .too_deep, .offset = brace };
        const head_start = brace + 1;
        const head = scan_code(scanner.source, head_start, scanner.end);
        if (head.failure) |failure| return failure;
        const trimmed_end = trim_end(scanner.source, head_start, head.end);
        if (head.stop == .close) {
            if (trimmed_end == skip_spaces(scanner.source, head_start, head.end)) {
                return .{ .kind = .empty_inline, .offset = brace };
            }
            if (head.single_builtin) return .{ .kind = .builtin_without_form, .offset = brace };
            scanner.add(.expression_head, head_start, head.end);
            scanner.index = head.end;
            scanner.text_start = head.end;
            return null;
        }
        assert(head.stop == .colon);
        scanner.add(.form_head, head_start, head.end);
        scanner.index = head.end + 1;
        scanner.text_start = scanner.index;
        return null;
    }

    /// Ends the literal text that runs up to the current byte.
    fn flush_text(scanner: *Scanner) void {
        assert(scanner.text_start <= scanner.index);
        if (scanner.index > scanner.text_start) scanner.add(
            .text,
            scanner.text_start,
            scanner.index,
        );
        scanner.text_start = scanner.index;
    }

    fn add(scanner: *Scanner, tag: PieceTag, start: u32, end: u32) void {
        // Each piece holds at least one byte or ends at one, and a token is at most 1024 bytes.
        assert(scanner.count < scanner.pieces.len);
        scanner.pieces[scanner.count] = .{ .tag = tag, .start = start, .end = end };
        scanner.count += 1;
    }
};

const CodeStop = enum { close, colon };

const Code = struct {
    /// Where the head stops: the `}` or the `:`.
    end: u32,
    stop: CodeStop,
    /// The head is one built-in token and nothing else: `{@em}`.
    single_builtin: bool,
    failure: ?Error,
};

/// The code from `start`: code tokens up to a `}` or a `:`, before `end`.
fn scan_code(source: []const u8, start: u32, end: u32) Code {
    var index = start;
    var tokens: u32 = 0;
    var first_is_builtin = false;
    while (true) : (tokens += 1) {
        index = skip_spaces(source, index, end);
        if (index >= end) {
            return .{ .end = end, .stop = .close, .single_builtin = false, .failure = .{
                .kind = .unclosed_inline,
                .offset = start - 1,
            } };
        }
        const byte = source[index];
        const stop: ?CodeStop = switch (byte) {
            '}' => .close,
            ':' => .colon,
            else => null,
        };
        if (stop) |found| return .{
            .end = index,
            .stop = found,
            .single_builtin = tokens == 1 and first_is_builtin and found == .close,
            .failure = null,
        };
        if (code_error(source, index, end)) |kind| {
            return .{ .end = index, .stop = .close, .single_builtin = false, .failure = .{
                .kind = kind,
                .offset = index,
            } };
        }
        var tokenizer: tokenizer_module.Tokenizer = .init_at(source[0..end], index);
        const token = tokenizer.next();
        if (token.tag == .invalid or token.tag == .end_of_file) {
            return .{ .end = index, .stop = .close, .single_builtin = false, .failure = .{
                .kind = .invalid_code,
                .offset = index,
            } };
        }
        if (tokens == 0) first_is_builtin = token.tag == .builtin;
        index = token.end;
    }
}

/// A byte that can't start a code token inside inline logic.
fn code_error(source: []const u8, index: u32, end: u32) ?ErrorKind {
    assert(index < end);
    return switch (source[index]) {
        '|', '?', '#' => .sigil_in_code,
        '/' => if (index + 1 < end and source[index + 1] == '/') .sigil_in_code else null,
        '{' => .brace_in_code,
        else => null,
    };
}

fn skip_spaces(source: []const u8, start: u32, end: u32) u32 {
    var index = start;
    while (index < end and source[index] == ' ') index += 1;
    return index;
}

fn trim_end(source: []const u8, start: u32, end: u32) u32 {
    var index = end;
    while (index > start and source[index - 1] == ' ') index -= 1;
    return index;
}

/// A text piece's bytes with its escapes decoded into `buffer`, which holds a line token.
pub fn decode_text(source: []const u8, piece: Piece, buffer: []u8) []const u8 {
    assert(piece.tag == .text);
    assert(buffer.len >= piece.end - piece.start);
    var length: u32 = 0;
    var index = piece.start;
    while (index < piece.end) : (index += 1) {
        var byte = source[index];
        if (byte == '\\') {
            index += 1;
            byte = source[index];
        }
        buffer[length] = byte;
        length += 1;
    }
    return buffer[0..length];
}

/// A text piece of a choice, trimmed where the choice starts or ends: after its form's head
/// or a `/`, before a `/` or the form's `}`.
pub fn trim_choice(pieces: []const Piece, position: usize, text: []const u8) []const u8 {
    assert(position < pieces.len and pieces[position].tag == .text);
    var trimmed = text;
    const before = if (position == 0) null else pieces[position - 1].tag;
    if (before == .form_head or before == .choice_separator) {
        trimmed = std.mem.trimStart(u8, trimmed, " ");
    }
    const after = if (position + 1 == pieces.len) null else pieces[position + 1].tag;
    if (after == .choice_separator or after == .close) {
        trimmed = std.mem.trimEnd(u8, trimmed, " ");
    }
    return trimmed;
}
