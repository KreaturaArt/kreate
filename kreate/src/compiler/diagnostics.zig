//! A tree's syntax errors for people: one `path:line:column: message` line each, the line
//! and column counted from 1, the column in code points. An error in a line token's text is
//! placed at its byte (line_text.scan reads the token again), an invalid token says why it
//! is invalid, a keyword as a tone names its escape, and a missing `end` stands at its
//! block's opener and names where the block ends.

const std = @import("std");
const assert = std.debug.assert;
const ast = @import("ast.zig");
const tokenizer = @import("tokenizer.zig");
const line_text = @import("line_text.zig");
const parser = @import("parser.zig");
const limits = @import("core").limits;
const source_place = @import("core").source_place;

pub const Place = source_place.Place;
pub const place_of = source_place.place_of;

/// The byte an error stands at: its token's start, or inside a line token the byte that
/// line_text.scan finds wrong.
pub fn offset_of(tree: *const ast.Ast, failure: ast.Error) u32 {
    assert(failure.token < tree.token_tags.len);
    const start = tree.token_starts[failure.token];
    // Only an error in the token's text has a byte of its own; any other at a line token
    // (an `expected_…` at a misplaced tag line) stands at the token.
    if (!failure.tag.is_line_text()) return start;
    const tag = tree.token_tags[failure.token];
    assert(tag.is_line_token() and tag != .note);
    const kind: line_text.Kind = switch (tag) {
        .prose => .prose,
        .tag => .tag,
        else => title_kind(tree, failure.token),
    };
    var pieces: [limits.line_token_bytes_max]line_text.Piece = undefined;
    const end = tokenizer.token_end(tree.source, start, tag);
    const result = line_text.scan(tree.source, start, end, kind, &pieces);
    const found = result.@"error" orelse return start;
    return found.offset;
}

/// A title is scanned as its option's: `do [NAME] [once | again] ?` or `say …`. The keyword
/// stands at most three tokens before the PROMPT.
fn title_kind(tree: *const ast.Ast, prompt: ast.TokenIndex) line_text.Kind {
    assert(tree.token_tags[prompt] == .prompt);
    var back: u32 = 1;
    while (back <= 3 and back <= prompt) : (back += 1) {
        switch (tree.token_tags[prompt - back]) {
            .keyword_do => return .do_prompt,
            .keyword_say => return .say_prompt,
            else => {},
        }
    }
    // A title the parser read stands after `do` or `say`.
    unreachable;
}

/// Writes one line per error, in source order, at most `error_lines_max`.
pub fn write_errors(
    writer: *std.Io.Writer,
    tree: *const ast.Ast,
    path: []const u8,
) std.Io.Writer.Error!void {
    // Errors are recorded in source order, except a missing `end`, which names its opener
    // when its block closes: a bounded insertion sort puts them in order of their bytes.
    var order: [error_lines_max]u32 = undefined;
    var offsets: [error_lines_max]u32 = undefined;
    const count: u32 = @intCast(@min(tree.errors.len, error_lines_max));
    for (0..count) |index| {
        order[index] = @intCast(index);
        offsets[index] = offset_of(tree, tree.errors[index]);
    }
    // Stable: errors at one byte keep the order they were recorded in.
    for (0..count) |position| {
        var cursor = position;
        while (cursor > 0 and offsets[order[cursor]] < offsets[order[cursor - 1]]) : (cursor -= 1) {
            std.mem.swap(u32, &order[cursor], &order[cursor - 1]);
        }
    }
    for (order[0..count]) |index| {
        try write_error(writer, tree, path, tree.errors[index], offsets[index]);
    }
}

/// A parse that a full buffer stopped (parser.zig's `BufferLengths`): one `path: message`
/// line, since no place in the file is to blame. The tree is incomplete, so its own errors
/// aren't written.
pub fn write_buffer_full(
    writer: *std.Io.Writer,
    path: []const u8,
    failure: parser.ParseError,
) std.Io.Writer.Error!void {
    assert(failure != error.SyntaxError);
    assert(path.len > 0);
    const what = switch (failure) {
        error.SyntaxError => unreachable,
        error.TokenBufferFull => "tokens",
        error.NodeBufferFull => "syntax nodes",
        error.ExtraBufferFull => "lists",
        error.ErrorBufferFull => "errors",
    };
    try writer.print("{s}: too dense to read: it has more {s} than a file of its size may\n", .{
        path,
        what,
    });
}

/// At most this many errors are written; a file with more stops there.
pub const error_lines_max: u32 = 256;

fn write_error(
    writer: *std.Io.Writer,
    tree: *const ast.Ast,
    path: []const u8,
    failure: ast.Error,
    offset: u32,
) std.Io.Writer.Error!void {
    assert(offset <= tree.source.len);
    const place = place_of(tree.source, offset);
    try writer.print("{s}:{d}:{d}: ", .{ path, place.line, place.column });
    const start = tree.token_starts[failure.token];
    switch (failure.tag) {
        .invalid_token => {
            const reason = tokenizer.invalid_reason(tree.source, start);
            try writer.writeAll(reason.message());
        },
        .tone_is_keyword => {
            const word = tree.token_tags[failure.token].keyword().?;
            const hint = "a tone can't be a keyword: write (@\"{s}\") or another word";
            try writer.print(hint, .{word});
        },
        else => try writer.writeAll(failure.tag.message()),
    }
    if (failure.closer != ast.none) {
        // A missing `end`: the place names the opener, the message where the block ends.
        const end = place_of(tree.source, tree.token_starts[failure.closer]);
        try writer.print("; it ends at {d}:{d}", .{ end.line, end.column });
    }
    try writer.writeByte('\n');
}
