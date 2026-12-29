//! The inline code of a line, apart from its words (spec §2.3): for a format that keeps codes
//! by themselves, so a translation tool shows them and a translator can't break one. All parts
//! together, as they stand, are the line.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const line_text = @import("line_text.zig");

const Piece = line_text.Piece;

pub const Part = union(enum) {
    /// Words, their escapes as written. A `/` between two choices is among them: a language
    /// may have other forms than the source.
    text: []const u8,
    /// Code by itself: `{coins}`, and a line's glue.
    code: []const u8,
    /// Code with words after it, up to its `close`: `{@em: `.
    open: []const u8,
    close: []const u8,
};

/// The parts of `text`, a line without its sigil; null for one that doesn't read as a line, as
/// a translation may not.
pub fn parts_of(arena: Allocator, text: []const u8) Allocator.Error!?[]const Part {
    if (text.len + 1 > limits.line_token_bytes_max) return null;
    const source = try std.mem.concat(arena, u8, &.{ "|", text });
    var buffer: [limits.line_token_bytes_max]Piece = undefined;
    const scanned = line_text.scan(source, 0, @intCast(source.len), .prose, &buffer);
    if (scanned.@"error" != null) return null;
    var splitter: Splitter = .{ .arena = arena, .source = source };
    for (scanned.pieces, 0..) |piece, index| {
        const is_last = index + 1 == scanned.pieces.len;
        try splitter.add(piece, if (is_last) null else scanned.pieces[index + 1].tag);
    }
    // The spaces at the end, which the scan leaves out.
    try splitter.end_words(@intCast(source.len));
    assert(splitter.start == source.len);
    return splitter.parts.items;
}

const Splitter = struct {
    arena: Allocator,
    source: []const u8,
    parts: std.ArrayList(Part) = .empty,
    /// Where what is in no part yet starts, after the sigil at first.
    start: u32 = 1,

    fn add(splitter: *Splitter, piece: Piece, next: ?line_text.PieceTag) Allocator.Error!void {
        switch (piece.tag) {
            .text, .choice_separator => {},
            .expression_head => {
                assert(next.? == .close);
                try splitter.end_words(piece.start - 1);
                try splitter.add_code(.code, piece.end + 1);
            },
            .form_head => {
                try splitter.end_words(piece.start - 1);
                var end = piece.end + 1;
                assert(splitter.source[piece.end] == ':');
                while (splitter.source[end] == ' ') end += 1;
                try splitter.add_code(.open, end);
            },
            // An expression's, which has it already.
            .close => if (piece.end > splitter.start) {
                try splitter.end_words(piece.start);
                try splitter.add_code(.close, piece.end);
            },
            .glue => {
                try splitter.end_words(piece.start);
                try splitter.add_code(.code, piece.end);
            },
        }
    }

    /// Makes what stands before `end` a part, if anything does.
    fn end_words(splitter: *Splitter, end: u32) Allocator.Error!void {
        assert(end >= splitter.start);
        if (end == splitter.start) return;
        const words = splitter.source[splitter.start..end];
        try splitter.parts.append(splitter.arena, .{ .text = words });
        splitter.start = end;
    }

    fn add_code(
        splitter: *Splitter,
        comptime tag: std.meta.Tag(Part),
        end: u32,
    ) Allocator.Error!void {
        assert(end > splitter.start);
        const code = splitter.source[splitter.start..end];
        try splitter.parts.append(splitter.arena, @unionInit(Part, @tagName(tag), code));
        splitter.start = end;
    }
};

fn expect_parts(text: []const u8, expected: []const u8) !void {
    const testing = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parts = try parts_of(arena, text) orelse return testing.expectEqualStrings(expected, "-");
    var shown: std.Io.Writer.Allocating = .init(arena);
    var whole: std.ArrayList(u8) = .empty;
    for (parts) |part| switch (part) {
        inline else => |own| {
            try shown.writer.print("{t}[{s}]", .{ part, own });
            try whole.appendSlice(arena, own);
        },
    };
    try testing.expectEqualStrings(expected, shown.written());
    try testing.expectEqualStrings(text, whole.items);
}

test "a line's words and its code" {
    try expect_parts("Rain.", "text[Rain.]");
    try expect_parts("", "");
    try expect_parts(" {coins} left \\", "text[ ]code[{coins}]text[ left ]code[\\]");
    try expect_parts("{@em: Now}{@pause(1)}!  ", "open[{@em: ]text[Now]close[}]code[{@pause(1)}]" ++
        "text[!  ]");
    try expect_parts("{if a: {b} / \\}", "-");
    try expect_parts("{if a:{b} / {@em: \\{c\\}}}", "open[{if a:]code[{b}]text[ / ]open[{@em: ]" ++
        "text[\\{c\\}]close[}]close[}]");
    try expect_parts("}", "-");
}
