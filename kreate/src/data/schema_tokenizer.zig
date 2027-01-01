//! The tokens of a Ziggy 0.3.0 schema: `$`, punctuation, the type sigils `[]` and `{:}`, a
//! `?` that must touch the type after it, keywords, identifiers and `///` doc comment lines.
//! A plain `//` comment is not Ziggy schema syntax, so it is `invalid`, as in stock ziggy. A
//! doc comment is UTF-8 without control bytes, as a document's comments are (spec §3.6.1):
//! translators read it as a note.

const std = @import("std");
const assert = std.debug.assert;
const file_bytes = @import("file_bytes.zig");

pub const Tag = enum(u8) {
    root,
    equal,
    colon,
    comma,
    brace_left,
    brace_right,
    /// `[]`
    slice,
    /// `{:}`
    map,
    /// `?`, touching the type after it.
    question,
    keyword_struct,
    keyword_union,
    keyword_bytes,
    keyword_int,
    keyword_float,
    keyword_bool,
    keyword_any,
    identifier,
    /// `///` to the end of its line.
    doc_comment,
    end_of_file,
    invalid,
};

pub const Token = struct {
    tag: Tag,
    start: u32,
    end: u32,
};

pub const Tokenizer = struct {
    source: []const u8,
    index: u32 = 0,
    /// The first byte so far that no file may hold, and why.
    fault: ?file_bytes.Fault = null,

    pub fn init(source: []const u8) Tokenizer {
        assert(source.len <= std.math.maxInt(u32));
        return .{ .source = source };
    }

    pub fn next(tokenizer: *Tokenizer) Token {
        const source = tokenizer.source;
        while (tokenizer.index < source.len) : (tokenizer.index += 1) {
            const byte = source[tokenizer.index];
            if (byte != ' ' and byte != '\t' and byte != '\n' and byte != '\r') break;
        }
        const start = tokenizer.index;
        if (start == source.len) return .{ .tag = .end_of_file, .start = start, .end = start };
        const tag = tokenizer.scan();
        assert(tokenizer.index > start);
        return .{ .tag = tag, .start = start, .end = tokenizer.index };
    }

    fn peek_byte(tokenizer: *const Tokenizer, offset: u32) u8 {
        const index = tokenizer.index + offset;
        return if (index < tokenizer.source.len) tokenizer.source[index] else 0;
    }

    fn scan(tokenizer: *Tokenizer) Tag {
        const first = tokenizer.peek_byte(0);
        tokenizer.index += 1;
        switch (first) {
            '$' => return .root,
            '=' => return .equal,
            ':' => return .colon,
            ',' => return .comma,
            '}' => return .brace_right,
            '?' => return .question,
            '{' => return tokenizer.scan_after(":}", .map, .brace_left),
            '[' => return tokenizer.scan_after("]", .slice, .invalid),
            '/' => return tokenizer.scan_doc_comment(),
            'a'...'z', 'A'...'Z', '_' => return tokenizer.scan_word(),
            else => {
                if (file_bytes.is_control(first)) {
                    tokenizer.record(.{ .start = tokenizer.index - 1, .kind = .control_byte });
                }
                return .invalid;
            },
        }
    }

    fn record(tokenizer: *Tokenizer, fault: file_bytes.Fault) void {
        assert(fault.start < tokenizer.source.len);
        if (tokenizer.fault == null) tokenizer.fault = fault;
    }

    /// `matched` if the bytes after the first one are `rest`, else `otherwise`.
    fn scan_after(tokenizer: *Tokenizer, rest: []const u8, matched: Tag, otherwise: Tag) Tag {
        assert(rest.len > 0);
        const remaining = tokenizer.source[tokenizer.index..];
        if (!std.mem.startsWith(u8, remaining, rest)) return otherwise;
        tokenizer.index += @intCast(rest.len);
        return matched;
    }

    fn scan_doc_comment(tokenizer: *Tokenizer) Tag {
        if (tokenizer.peek_byte(0) != '/' or tokenizer.peek_byte(1) != '/') return .invalid;
        const start = tokenizer.index;
        const source = tokenizer.source;
        const newline = std.mem.findScalarPos(u8, source, start, '\n');
        tokenizer.index = @intCast(newline orelse source.len);
        const fault = file_bytes.find_fault(source, start, tokenizer.index) orelse
            return .doc_comment;
        tokenizer.record(fault);
        return .invalid;
    }

    fn scan_word(tokenizer: *Tokenizer) Tag {
        const start = tokenizer.index - 1;
        while (true) : (tokenizer.index += 1) {
            const byte = tokenizer.peek_byte(0);
            const continues = (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or
                (byte >= '0' and byte <= '9') or byte == '_';
            if (!continues) break;
        }
        const word = tokenizer.source[start..tokenizer.index];
        const keywords = [_]struct { []const u8, Tag }{
            .{ "struct", .keyword_struct },
            .{ "union", .keyword_union },
            .{ "bytes", .keyword_bytes },
            .{ "int", .keyword_int },
            .{ "float", .keyword_float },
            .{ "bool", .keyword_bool },
            .{ "any", .keyword_any },
        };
        for (keywords) |keyword| {
            if (std.mem.eql(u8, word, keyword[0])) return keyword[1];
        }
        return .identifier;
    }
};

test "schema tokens" {
    const source = "/// doc\n$ = {:}Card struct Card { a: ?[]bytes, } // no";
    const expected = [_]Tag{
        .doc_comment,    .root,       .equal,         .map,        .identifier,
        .keyword_struct, .identifier, .brace_left,    .identifier, .colon,
        .question,       .slice,      .keyword_bytes, .comma,      .brace_right,
        .invalid,        .invalid,    .identifier,
    };
    var tokenizer: Tokenizer = .init(source);
    for (expected) |tag| try std.testing.expectEqual(tag, tokenizer.next().tag);
    try std.testing.expectEqual(Tag.end_of_file, tokenizer.next().tag);
}

test "bytes no doc comment may hold" {
    const cases = [_]struct { []const u8, ?file_bytes.Fault }{
        .{ "/// a\tb \xc3\xa9\r\n", null },
        .{ "/// a\x00\n", .{ .start = 5, .kind = .control_byte } },
        .{ "/// a\rb\n", .{ .start = 5, .kind = .control_byte } },
        .{ "/// \xc3\n", .{ .start = 4, .kind = .not_utf8 } },
        .{ "\x00", .{ .start = 0, .kind = .control_byte } },
    };
    for (cases) |case| {
        var tokenizer: Tokenizer = .init(case[0]);
        const expected: Tag = if (case[1] == null) .doc_comment else .invalid;
        try std.testing.expectEqual(expected, tokenizer.next().tag);
        try std.testing.expectEqual(case[1], tokenizer.fault);
        try std.testing.expectEqual(Tag.end_of_file, tokenizer.next().tag);
    }
}
