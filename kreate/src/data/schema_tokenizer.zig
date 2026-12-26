//! The tokens of a Ziggy 0.3.0 schema: `$`, punctuation, the type sigils `[]` and `{:}`, a
//! `?` that must touch the type after it, keywords, identifiers and `///` doc comment lines.
//! A plain `//` comment is not Ziggy schema syntax, so it is `invalid`, as in stock ziggy.

const std = @import("std");
const assert = std.debug.assert;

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
            else => return .invalid,
        }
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
        while (tokenizer.index < tokenizer.source.len and
            tokenizer.source[tokenizer.index] != '\n') : (tokenizer.index += 1)
        {}
        return .doc_comment;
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
