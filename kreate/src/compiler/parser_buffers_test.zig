//! The buffer lengths of `BufferLengths` against the densest inputs measured: each needs at
//! most half of every buffer, so the lengths keep their margin of two. The test files and the
//! fuzz targets parse with exactly these lengths too, but their inputs are far less dense.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const BufferLengths = @import("parser.zig").BufferLengths;
const testing_support = @import("parser_testing.zig");

/// Lines that make the most tokens, nodes, `extra_data` words or errors per byte.
const dense_lines = [_][]const u8{
    "x = a+a+a+a+a+a+a+a\n", "x=----a\n",        "x = f(a,a,a,a)\n",     "x=[[[[]]]]\n",
    "x=f(f(f(f())))\n",      "x=[a,[a,[a]]]\n",  "x = [.a,.a,.a,.a]\n",  "x = (((((a)))))\n",
    "x=@a()\n",              "x=a+-a+-a\n",      "x = not not not a\n",  "|{a}{a}{a}{a}{a}{a}\n",
    "|{-a}{-a}{-a}{-a}\n",   "|{[]}{[]}{[]}\n",  "|{f()}{f()}\n",        "|{@a()}{@a()}\n",
    "|{(a)}{(a)}\n",         "|{a.b}{.a}{1}\n",  "|{if a:x|y}{@em:z}\n", "| {}{}{}{}{}\n",
    "|{}\n",                 "# {a}{a}{a}\n",    "| a #t #t #t\n",       "|\n",
    "+\n",                   "(\n",              ")\n",                  "a b c d\n",
    "x\n",                   "f()\n",            "do ?\n",               "say ? |{a}\n",
    "a:(t)|\n",              "a: |\n",           "go a(b = 1, c = 2)\n", "if a: x\n",
    "else: y\n",             "@stopping: | a\n", "with a, b, c\n",       "needs a\n",
    "ask\n",                 "end ask\n",        "/// n\n",              "# t\n",
};

/// Pieces of lines, joined at random below.
const fragments = [_][]const u8{
    "a",    "+",    "-",     "*",   "(",       ")",        "[",          "]",          ",",
    ".a",   "@b",   "1",     "1.5", "\"s\"",   "=",        "<",          "not",        "f(",
    ":",    "| ",   "|{a}",  "{a}", "{",       "}",        "{}",         "# t",        "/// n",
    "do ?", "ask",  "end",   "cue", "area",    "if",       "else:",      "go",         "var",
    "enum", "with", "needs", "on",  "routine", "function", "character",  "\n",         "\n",
    "\n",   "    ", "a+a",   "-a",  "[[a]]",   "f()",      "{if a:x|y}", "@stopping:",
};

const in_a_cue = "area a\ncue c\n";

/// Parses `source` with exactly its buffer lengths; each count must stay within half.
fn expect_half_used(source: []const u8) !void {
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    const lengths = BufferLengths.of(@intCast(source.len));
    assert(parser.node_count >= 1 and parser.token_count >= 1);
    const ok = 2 * parser.token_count <= lengths.tokens and
        2 * parser.node_count <= lengths.nodes and
        2 * parser.extra_count <= lengths.extra and
        2 * parser.error_count <= lengths.errors;
    if (!ok) {
        std.debug.print("more than half used, {d} bytes: {d} tokens, {d} nodes, {d} extra, " ++
            "{d} errors\n{s}\n", .{
            source.len,         parser.token_count, parser.node_count,
            parser.extra_count, parser.error_count, source[0..@min(source.len, 200)],
        });
        return error.TestUnexpectedResult;
    }
}

/// `line` repeated to `length` bytes, after `head`.
fn repeated(buffer: []u8, head: []const u8, line: []const u8, length: usize) []const u8 {
    assert(length <= buffer.len and head.len + line.len <= length);
    @memcpy(buffer[0..head.len], head);
    var used = head.len;
    while (used + line.len <= length) : (used += line.len) {
        @memcpy(buffer[used..][0..line.len], line);
    }
    return buffer[0..used];
}

test "a dense line, alone or repeated, uses at most half of each buffer" {
    var buffer: [testing_support.source_bytes_max]u8 = undefined;
    for (dense_lines) |line| {
        try expect_half_used(line);
        try expect_half_used(repeated(&buffer, in_a_cue, line, in_a_cue.len + line.len));
        try expect_half_used(repeated(&buffer, "", line, buffer.len));
        try expect_half_used(repeated(&buffer, in_a_cue, line, buffer.len));
    }
}

test "random mixes of dense lines and fragments use at most half of each buffer" {
    var prng: std.Random.DefaultPrng = .init(0x6b72_6561_7465);
    const random = prng.random();
    var buffer: [testing_support.source_bytes_max]u8 = undefined;
    const files = 400;
    for (0..files) |file| {
        const length_max = if (file % 4 == 0) 255 else buffer.len;
        const length = random.intRangeAtMost(usize, 0, length_max);
        var used: usize = 0;
        if (random.boolean()) {
            @memcpy(buffer[0..in_a_cue.len], in_a_cue);
            used = in_a_cue.len;
        }
        // Each piece is at least a byte, so the loop ends.
        while (used < length) {
            const piece = if (random.boolean())
                dense_lines[random.uintLessThan(usize, dense_lines.len)]
            else
                fragments[random.uintLessThan(usize, fragments.len)];
            if (used + piece.len > length) break;
            @memcpy(buffer[used..][0..piece.len], piece);
            used += piece.len;
        }
        try expect_half_used(buffer[0..used]);
    }
}
