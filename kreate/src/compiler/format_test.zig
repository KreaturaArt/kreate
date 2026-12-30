//! Tests of the formatter (format.zig, spec §2.7). `test/fmt/` holds a pair of files for each
//! rule: `NAME.krt`, and `NAME.formatted.krt` with what the formatter makes of it. The samples
//! are formatted too, whose tokens and comments must stay as they are.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const limits = @import("core").limits;
const ast = @import("ast.zig");
const format_module = @import("format.zig");
const parser_testing = @import("parser_testing.zig");
const sample_testing = @import("sample_testing.zig");
const tokenizer = @import("tokenizer.zig");
const Tokenizer = tokenizer.Tokenizer;
const Tag = tokenizer.Tag;

const corpus_path = "test/fmt";
const cases_max = 64;

/// What the formatter makes of `source`, allocated in `arena`.
fn format(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    var parser = try parser_testing.parser_for(source);
    _ = try parser.parse_file();
    const tree = parser.tree();
    const buffers: format_module.Buffers = .{
        .places = try arena.alloc(@import("format_lines.zig").Place, tree.token_tags.len),
        .first_tokens = try arena.alloc(ast.TokenIndex, tree.node_tags.len),
        .node_depths = try arena.alloc(u8, tree.node_tags.len),
    };
    return format_module.format(&tree, buffers, try arena.alloc(u8, 4 * source.len + 64));
}

test "§2.7: each rule of the layout, by a file and its formatted one" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var directory = try std.Io.Dir.cwd().openDir(io, corpus_path, .{ .iterate = true });
    defer directory.close(io);
    var iterator = directory.iterate();
    var count: u32 = 0;
    const limit: std.Io.Limit = .limited(limits.file_bytes_max);
    while (try iterator.next(io)) |entry| {
        if (std.mem.endsWith(u8, entry.name, ".formatted.krt")) continue;
        assert(count < cases_max);
        count += 1;
        const stem = entry.name[0 .. entry.name.len - ".krt".len];
        const source = try directory.readFileAlloc(io, entry.name, arena, limit);
        const expected_name = try std.fmt.allocPrint(arena, "{s}.formatted.krt", .{stem});
        const expected = try directory.readFileAlloc(io, expected_name, arena, limit);
        errdefer std.debug.print("{s}/{s}\n", .{ corpus_path, entry.name });
        const formatted = try format(arena, source);
        try testing.expectEqualStrings(expected, formatted);
        try expect_same_tokens(source, formatted);
        try testing.expectEqualStrings(expected, try format(arena, expected));
    }
    try testing.expect(count >= 8);
}

/// Checks that `a` and `b` have the same tokens, and the same text in each.
fn expect_same_tokens(a: []const u8, b: []const u8) !void {
    var tokens_a: Tokenizer = .init(a);
    var tokens_b: Tokenizer = .init(b);
    for (0..a.len + 1) |_| {
        const token_a = tokens_a.next();
        const token_b = tokens_b.next();
        try testing.expectEqual(token_a.tag, token_b.tag);
        if (token_a.tag == .end_of_file) return;
        try testing.expectEqualStrings(text_of(a, token_a), text_of(b, token_b));
    }
    return error.TestUnexpectedResult;
}

fn text_of(source: []const u8, token: tokenizer.Token) []const u8 {
    const bytes = source[token.start..token.end];
    if (!token.tag.is_line_token()) return bytes;
    return std.mem.trim(u8, bytes[if (token.tag == .note) 3 else 1..], " ");
}

/// The comments of `source`, a line each, without the spaces around them.
fn comments_of(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    var comments: std.Io.Writer.Allocating = .init(arena);
    var tokens: Tokenizer = .init(source);
    var gap_start: u32 = 0;
    for (0..source.len + 1) |_| {
        const token = tokens.next();
        var lines = std.mem.tokenizeScalar(u8, source[gap_start..token.start], '\n');
        while (lines.next()) |line| {
            const comment = std.mem.trim(u8, line, " \r");
            if (comment.len > 0) try comments.writer.print("{s}\n", .{comment});
        }
        gap_start = token.end;
        if (token.tag == .end_of_file) return comments.written();
    }
    return error.TestUnexpectedResult;
}

test "§2.7: every sample keeps its tokens and comments, and is formatted once" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (try sample_testing.load_samples()) |sample| {
        errdefer std.debug.print("{s}\n", .{sample.path});
        const formatted = try format(arena, sample.text);
        try expect_same_tokens(sample.text, formatted);
        try testing.expectEqualStrings(
            try comments_of(arena, sample.text),
            try comments_of(arena, formatted),
        );
        try testing.expectEqualStrings(formatted, try format(arena, formatted));
        // The layout comes from the tree alone: without its indentation the file is the same.
        var flush: std.Io.Writer.Allocating = .init(arena);
        var lines = std.mem.splitScalar(u8, formatted, '\n');
        while (lines.next()) |line| {
            try flush.writer.print("{s}\n", .{std.mem.trimStart(u8, line, " ")});
        }
        try testing.expectEqualStrings(formatted, try format(arena, flush.written()));
    }
}

/// A sample with a few bytes changed: if it still parses, it formats, keeps its tokens and its
/// comments, and is formatted once.
fn format_mutated(samples: []const sample_testing.Sample, smith: *testing.Smith) !void {
    assert(samples.len > 0);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sample = samples[smith.index(samples.len)].text;
    const buffer = try arena.alloc(u8, sample.len + sample_testing.mutations_max);
    @memcpy(buffer[0..sample.len], sample);
    const source = buffer[0..sample_testing.mutate(smith, buffer, sample.len)];
    const formatted = format(arena, source) catch |failure| switch (failure) {
        error.SyntaxErrors => return,
        else => return failure,
    };
    try expect_same_tokens(source, formatted);
    const comments = try comments_of(arena, source);
    try testing.expectEqualStrings(comments, try comments_of(arena, formatted));
    try testing.expectEqualStrings(formatted, try format(arena, formatted));
}

test "fuzz: a mutated sample that parses keeps its tokens, and is formatted once" {
    const samples = try sample_testing.load_samples();
    const corpus: []const []const u8 = &.{ "", "\x05\x00\x01", "abcdefgh" };
    try testing.fuzz(samples, format_mutated, .{ .corpus = corpus });
}

test "a file with a syntax error isn't formatted, and one without room isn't either" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectError(error.SyntaxErrors, format(arena, "var x =\nvar y = 1\n"));
    var parser = try parser_testing.parser_for("var x=1");
    _ = try parser.parse_file();
    const tree = parser.tree();
    var places: [16]@import("format_lines.zig").Place = undefined;
    var first_tokens: [16]ast.TokenIndex = undefined;
    var node_depths: [16]u8 = undefined;
    const buffers: format_module.Buffers = .{
        .places = &places,
        .first_tokens = &first_tokens,
        .node_depths = &node_depths,
    };
    var output: [10]u8 = undefined;
    try testing.expectError(error.OutputFull, format_module.format(&tree, buffers, output[0..9]));
    const formatted = try format_module.format(&tree, buffers, &output);
    try testing.expectEqualStrings("var x = 1\n", formatted);
}

test "§2.7: an empty file stays empty, and one of blank lines becomes empty" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("", try format(arena, ""));
    try testing.expectEqualStrings("", try format(arena, "\n  \n\r\n"));
    try testing.expectEqualStrings("// a\n", try format(arena, "\xef\xbb\xbf\r\n// a  \r\n\n"));
}
