//! line_text.zig's tests: the examples of spec §2.3, §6.2 and §9.2, the cases of
//! tree-sitter-kreate's test/corpus/inline.txt, every error once at its column, and a fuzz
//! target.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const line_text = @import("line_text.zig");
const PieceTag = line_text.PieceTag;
const limits = @import("core").limits;

var pieces_buffer: [limits.line_token_bytes_max]line_text.Piece = undefined;

fn scan_line(source: []const u8, kind: line_text.Kind) line_text.Result {
    return line_text.scan(source, 0, @intCast(source.len), kind, &pieces_buffer);
}

/// The pieces as a short string: text `t`, expression head `e`, form head `f`, `/`, `}`
/// and glue `g`.
fn shape(result: line_text.Result) []const u8 {
    const S = struct {
        var buffer: [256]u8 = undefined;
    };
    for (result.pieces, 0..) |piece, index| {
        S.buffer[index] = switch (piece.tag) {
            .text => 't',
            .expression_head => 'e',
            .form_head => 'f',
            .choice_separator => '/',
            .close => '}',
            .glue => 'g',
        };
    }
    return S.buffer[0..result.pieces.len];
}

fn expect_shape(source: []const u8, kind: line_text.Kind, expected: []const u8) !void {
    const result = scan_line(source, kind);
    if (result.@"error") |failure| {
        std.debug.print("{s}: {t} at {d}\n", .{ source, failure.kind, failure.offset });
        return error.TestUnexpectedError;
    }
    try testing.expectEqualStrings(expected, shape(result));
}

test "inline forms" {
    try expect_shape("| You have {coins} coins.", .prose, "te}t");
    try expect_shape(
        "| A clerk{if @times(booth) > 1: , still} sat {if late: late / early}.",
        .prose,
        "tft}tft/t}t",
    );
    try expect_shape(
        "| {@shuffle: lamps / horn / ropes} {@em: tragedy} {@plural(n): coin / coins}",
        .prose,
        "ft/t/t}tft}tft/t}",
    );
    try expect_shape("| Wait{@pause(0.5)} there.", .prose, "te}t");
    try expect_shape("| Visit {@times(booth) + 1}.", .prose, "te}t");
    try expect_shape(
        "| {if c: {name_of(who)} waved / {@once: a / {x}}}",
        .prose,
        "fte}t/tft/te}}}",
    );
    try expect_shape("| {@once: a / / b} {if c:} {@em:}", .prose, "ft/t/t}tf}tf}");
    try expect_shape("| {name == \"}\"}", .prose, "e}");
}

test "escapes, literal specials and slash" {
    try expect_shape(
        "| Braces \\{ and \\} and a backslash \\\\ and a slash \\/ here.",
        .prose,
        "t",
    );
    try expect_shape("| See http://x.org/#a | b ? [c] -> d <- e // not a comment", .prose, "t");
    try expect_shape("| either/or {if c: and/or}", .prose, "tft/t}");
    const result = scan_line("| a \\{b\\} c", .prose);
    var buffer: [64]u8 = undefined;
    const decoded = line_text.decode_text("| a \\{b\\} c", result.pieces[0], &buffer);
    try testing.expectEqualStrings("a {b} c", decoded);
}

test "glue" {
    try expect_shape("| Hello, \\", .prose, "tg");
    try expect_shape("| \\", .prose, "g");
    try expect_shape("? 'No.' \\   ", .say_prompt, "tg");
    const result = scan_line("| Hello, \\  ", .prose);
    try testing.expectEqual(@as(u32, 10), result.text_end);
}

test "every error once, at its column" {
    const cases = [_]struct { []const u8, line_text.Kind, line_text.ErrorKind, u32 }{
        .{ "| a \\q b", .prose, .bad_escape, 4 },
        .{ "| a {x", .prose, .unclosed_inline, 4 },
        .{ "| a {@shuffle: b / c", .prose, .unclosed_inline, 4 },
        .{ "| a {", .prose, .unclosed_inline, 4 },
        .{ "| Hello {name +", .prose, .unclosed_inline, 8 },
        .{ "| {if a: {if b: {if c: {x}}}}", .prose, .too_deep, 23 },
        .{ "# mood: dim \\", .tag, .glue_not_allowed, 12 },
        .{ "? Knock \\", .do_prompt, .glue_not_allowed, 8 },
        .{ "| {a | b}", .prose, .sigil_in_code, 5 },
        .{ "| {a // b}", .prose, .sigil_in_code, 5 },
        .{ "| {a {b}}", .prose, .brace_in_code, 5 },
        .{ "| a } b", .prose, .stray_close, 4 },
        .{ "| a {} b", .prose, .empty_inline, 4 },
        .{ "| {@em}", .prose, .builtin_without_form, 2 },
        .{ "| {a $ b}", .prose, .invalid_code, 5 },
        .{ "| {if a: b \\", .prose, .unclosed_inline, 2 },
    };
    for (cases) |case| {
        const result = scan_line(case[0], case[1]);
        const failure = result.@"error" orelse {
            std.debug.print("{s}: no error\n", .{case[0]});
            return error.TestExpectedError;
        };
        if (failure.kind != case[2] or failure.offset != case[3]) {
            std.debug.print("{s}: {t} at {d}\n", .{ case[0], failure.kind, failure.offset });
            return error.TestUnexpectedError;
        }
    }
}

fn scan_any(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [limits.line_token_bytes_max]u8 = undefined;
    buffer[0] = '|';
    const length = smith.slice(buffer[1..]);
    const source = buffer[0 .. 1 + length];
    // A line token holds no newline.
    for (source[1..]) |*byte| {
        if (byte.* == '\n') byte.* = ' ';
    }
    const result = scan_line(source, .prose);
    var previous: u32 = result.text_start;
    for (result.pieces) |piece| {
        assert(piece.start >= previous and piece.end <= result.text_end);
        assert(piece.end >= piece.start);
        previous = piece.end;
    }
}

test "fuzz: any line text scans or fails, pieces in order" {
    try testing.fuzz({}, scan_any, .{ .corpus = &.{
        "| A clerk{if @times(booth) > 1: , still} sat {if late: late / early}.",
        "| {if c: {name_of(who)} waved / {@once: a / {x}}} \\{ \\",
    } });
}

test "every line token of every sample scans without an error" {
    const tokenizer_module = @import("tokenizer.zig");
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
        var tokenizer: tokenizer_module.Tokenizer = .init(source);
        var token = tokenizer.next();
        while (token.tag != .end_of_file) : (token = tokenizer.next()) {
            // A title's glue depends on `do` or `say`, which the parser knows; allow it here.
            const kind: line_text.Kind = switch (token.tag) {
                .prose => .prose,
                .prompt => .say_prompt,
                .tag => .tag,
                else => continue,
            };
            const result = line_text.scan(source, token.start, token.end, kind, &pieces_buffer);
            if (result.@"error") |failure| {
                std.debug.print(
                    "{s}:{d}: {s}\n",
                    .{ entry.path, failure.offset, failure.kind.message() },
                );
                return error.TestUnexpectedError;
            }
            count += 1;
        }
    }
    assert(count > 0);
}
