//! tokenizer.zig's tests: one per token kind and per lexical error, line independence over
//! every sample (goals §1.1: each line lexed alone gives the tokens the whole file gives), and
//! a fuzz target (no crash, and every byte is a token's, a separator or a comment's).

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const tokenizer_module = @import("tokenizer.zig");
const Tokenizer = tokenizer_module.Tokenizer;
const Tag = tokenizer_module.Tag;
const limits = @import("core").limits;

fn expect_tags(source: []const u8, expected: []const Tag) !void {
    var tokenizer: Tokenizer = .init(source);
    for (expected) |tag| {
        const token = tokenizer.next();
        if (token.tag != tag) {
            std.debug.print(
                "in {s}: expected {t}, found {t} at {d}\n",
                .{ source, tag, token.tag, token.start },
            );
            return error.TestUnexpectedToken;
        }
    }
    try testing.expectEqual(Tag.end_of_file, tokenizer.next().tag);
}

test "code tokens" {
    try expect_tags("var coins = 7", &.{ .keyword_var, .identifier, .equal, .integer });
    try expect_tags("market.wren .kitchen .@\"end\" @\"cue\"", &.{
        .identifier, .dot_name, .dot_name, .dot_name, .identifier,
    });
    try expect_tags("@times(booth) 1.5 \"a \\\"b\\\\\"", &.{
        .builtin, .paren_left, .identifier, .paren_right, .float, .string,
    });
    try expect_tags("( ) [ ] , : = == != < <= > >= + - * /", &.{
        .paren_left, .paren_right, .bracket_left,  .bracket_right, .comma,
        .colon,      .equal,       .equal_equal,   .bang_equal,    .less,
        .less_equal, .greater,     .greater_equal, .plus,          .minus,
        .star,       .slash,
    });
    try expect_tags(
        "cue talk end cue",
        &.{ .keyword_cue, .identifier, .keyword_end, .keyword_cue },
    );
    try expect_tags("true", &.{.identifier});
}

test "every keyword" {
    for (@import("core").keywords.keywords) |word| {
        const tag = tokenizer_module.keyword_tag(word).?;
        try testing.expectEqualStrings(word, tag.keyword().?);
        try expect_tags(word, &.{tag});
    }
}

test "line tokens run to the end of their line" {
    try expect_tags("| Hello, {name}. // not a comment # nor a tag\n? Knock\n# mood: dim", &.{
        .prose, .prompt, .tag,
    });
    try expect_tags("do ? Knock\nmara: (stern) | You're late.", &.{
        .keyword_do, .prompt, .identifier, .colon, .paren_left, .identifier, .paren_right, .prose,
    });
    try expect_tags(
        "/// a note\n// a comment\n//// also a comment\nvar",
        &.{ .note, .keyword_var },
    );
    try expect_tags("| line one\r\n| line two\r\n", &.{ .prose, .prose });
}

const InvalidReason = tokenizer_module.InvalidReason;

/// Each source holds one invalid token, with the reason its scan gives.
const invalid_cases = [_]struct { []const u8, InvalidReason }{
    .{ "//! reserved", .reserved_comment },
    .{ "| a\ttab", .control_byte },
    .{ "// a\ttab in a comment", .control_byte },
    .{ "//// \x01 in a long comment", .control_byte },
    .{ "\"a \x01 in a string\"", .control_byte },
    .{ "x = 1\x01", .control_byte },
    .{ "| \t\xff the first problem on the line", .control_byte },
    .{ "\"open string", .unclosed_string },
    .{ "\"open string\r\nvar", .unclosed_string },
    .{ "\"open escape\\", .unclosed_string },
    .{ "\"open escape\\\nvar", .unclosed_string },
    .{ ".@\"open name", .unclosed_string },
    .{ "\"bad \\n escape\"", .bad_string_escape },
    .{ "@\"bad \\q escape\"", .bad_string_escape },
    .{ "var x\r= 1", .stray_carriage_return },
    .{ "\"a\rb\"", .stray_carriage_return },
    .{ "/// a\rb", .stray_carriage_return },
    .{ "| \xff\xfe", .not_utf8 },
    .{ "| \xff\t the first problem on the line", .not_utf8 },
    .{ "// \xc3", .not_utf8 },
    .{ "\"\xed\xa0\x80\"", .not_utf8 },
    .{ "x = \xff", .not_utf8 },
    .{ "1e3", .number_then_letter },
    .{ "1var", .number_then_letter },
    .{ "1_000", .number_then_letter },
    .{ "1.5e3", .number_then_letter },
    .{ "1.5.", .decimal_then_dot },
    .{ "x = 1.5.2", .decimal_then_dot },
    .{ ".5", .dot_then_digit },
    .{ "x = .5", .dot_then_digit },
    .{ "!", .unexpected_byte },
    .{ "$", .unexpected_byte },
    .{ "@5", .unexpected_byte },
    .{ ". x", .unexpected_byte },
    .{ "x = \xc3\xa9", .unexpected_byte },
};

test "lexical errors, and lexing resumes at the next line" {
    for (invalid_cases) |case| {
        const source = case[0];
        var tokenizer: Tokenizer = .init(source);
        var token = tokenizer.next();
        while (token.tag != .invalid and token.tag != .end_of_file) token = tokenizer.next();
        if (token.tag != .invalid) {
            std.debug.print("in {s}: no invalid token\n", .{source});
            return error.TestExpectedInvalidToken;
        }
        const reason = tokenizer_module.invalid_reason(source, token.start);
        if (reason != case[1]) {
            std.debug.print("in {s}: expected {t}, found {t}\n", .{ source, case[1], reason });
            return error.TestUnexpectedReason;
        }
        try testing.expectEqual(reason, tokenizer.invalid_reason.?);
    }
    try expect_tags(
        "var x = $ 1 2\nvar",
        &.{ .keyword_var, .identifier, .equal, .invalid, .keyword_var },
    );
}

test "a line token over 1024 bytes is invalid" {
    var source: [limits.line_token_bytes_max + 2]u8 = undefined;
    source[0] = '|';
    @memset(source[1..], 'a');
    try expect_tags(&source, &.{.invalid});
    try testing.expectEqual(
        tokenizer_module.InvalidReason.line_token_too_long,
        tokenizer_module.invalid_reason(&source, 0),
    );
    try expect_tags(source[0..limits.line_token_bytes_max], &.{.prose});
}

test "every invalid reason has a case" {
    inline for (@typeInfo(InvalidReason).@"enum".field_names) |name| {
        const reason = @field(InvalidReason, name);
        // The 1024-byte case has a test of its own, above.
        var found = reason == .line_token_too_long;
        for (invalid_cases) |case| found = found or case[1] == reason;
        if (!found) {
            std.debug.print("no case for {t}\n", .{reason});
            return error.TestMissingCase;
        }
        try testing.expect(reason.message().len > 0);
    }
}

/// Every line of `source`, lexed alone, gives the tokens of the whole file on that line.
fn expect_line_independent(source: []const u8) !void {
    var whole: Tokenizer = .init(source);
    var token = whole.next();
    var line_start: u32 = 0;
    while (line_start < source.len) {
        const line_end: u32 = @intCast(std.mem.indexOfScalarPos(u8, source, line_start, '\n') orelse
            source.len);
        var alone: Tokenizer = .init(source[0..line_end]);
        alone.index = line_start;
        while (token.tag != .end_of_file and token.start < line_end) : (token = whole.next()) {
            const expected = alone.next();
            try testing.expectEqual(token.tag, expected.tag);
            try testing.expectEqual(token.start, expected.start);
            try testing.expectEqual(token.end, expected.end);
        }
        try testing.expectEqual(Tag.end_of_file, alone.next().tag);
        line_start = line_end + 1;
    }
}

test "every sample lexes line by line as it lexes whole" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var directory = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer directory.close(io);
    var walker = try directory.walk(arena);
    defer walker.deinit();
    var count: u32 = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".krt")) continue;
        const limit: std.Io.Limit = .limited(limits.file_bytes_max);
        const source = try directory.readFileAlloc(io, entry.path, arena, limit);
        try expect_line_independent(source);
        var tokenizer: Tokenizer = .init(source);
        var token = tokenizer.next();
        while (token.tag != .end_of_file) : (token = tokenizer.next()) {
            if (token.tag == .invalid) {
                std.debug.print("{s}: invalid token at {d}\n", .{ entry.path, token.start });
                return error.TestUnexpectedInvalidToken;
            }
        }
        count += 1;
    }
    assert(count > 0);
}

/// Any bytes: no crash, tokens in order and within the source, each token lexes again the
/// same from its start, and the bytes between tokens are spaces, newlines or comments.
fn lex_any(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [4096]u8 = undefined;
    const source = buffer[0..smith.slice(&buffer)];
    var tokenizer: Tokenizer = .init(source);
    var previous_end: u32 = 0;
    var steps: u32 = 0;
    while (true) : (steps += 1) {
        assert(steps <= source.len + 1);
        const token = tokenizer.next();
        assert(token.start >= previous_end and token.end <= source.len);
        try check_gap(source[previous_end..token.start]);
        if (token.tag == .end_of_file) break;
        assert(token.end > token.start);
        assert(std.mem.indexOfScalar(u8, source[token.start..token.end], '\n') == null);
        assert(tokenizer_module.token_end(source, token.start, token.tag) == token.end);
        // Lexing the token again records the same reason (and asserts there is one).
        if (token.tag == .invalid) {
            const reason = tokenizer_module.invalid_reason(source, token.start);
            assert(reason == tokenizer.invalid_reason.?);
        }
        previous_end = token.end;
    }
}

/// Between two tokens: whitespace and `//` comments only.
fn check_gap(gap: []const u8) !void {
    var index: usize = 0;
    while (index < gap.len) {
        const byte = gap[index];
        if (byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r') {
            index += 1;
        } else if (byte == '/' and index + 1 < gap.len and gap[index + 1] == '/') {
            while (index < gap.len and gap[index] != '\n') index += 1;
        } else return error.TestUncoveredByte;
    }
}

test "fuzz: any bytes lex, and the tokens cover every byte" {
    try testing.fuzz({}, lex_any, .{ .corpus = &.{
        "var coins = 7\n| Hello {name}\\\ndo ? Knock\n",
        "cue greet once\n    wren: (sharp) | Oskar!\nend cue\n// comment\n/// note\n",
        "\"open\n//!x\r\n1e3 @\"end\" .@\"x\" @times(a) # tag",
        "x = 1.5.2\ny = .5\n\"a\\q\" \"b\rc\" \xc3\xa9 \xff ! @5\n",
    } });
}

test "a byte order mark at the start is skipped, and is text or an error elsewhere" {
    try expect_tags("\xef\xbb\xbfvar x", &.{ .keyword_var, .identifier });
    try expect_tags("\xef\xbb\xbf", &.{});
    try expect_tags("\xef\xbb\xbf\xef\xbb\xbf", &.{.invalid});
    try expect_tags("\xef\xbb\xbf| a\xef\xbb\xbfb", &.{.prose});
    const later = "var x\n\xef\xbb\xbfvar y";
    try expect_tags(later, &.{ .keyword_var, .identifier, .invalid });
    const reason = tokenizer_module.invalid_reason(later, 6);
    try testing.expectEqual(InvalidReason.unexpected_byte, reason);
    // A tokenizer started inside the source doesn't look for one.
    var inside: Tokenizer = .init_at("\xef\xbb\xbfvar", 0);
    try testing.expectEqual(Tag.invalid, inside.next().tag);
}

test "an end_of_file token ends where it starts, an inline head's too" {
    // `{name +}`: the head's run ends in an end_of_file at the `}`, where the full source
    // lexes an invalid token; found by the oracle over the resilience corpus.
    const source = "| Hello {name +} there.";
    try testing.expectEqual(@as(u32, 15), tokenizer_module.token_end(source, 15, .end_of_file));
    try testing.expectEqual(@as(u32, 23), tokenizer_module.token_end(source, 23, .end_of_file));
}
