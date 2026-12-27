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
const unit_module = @import("unit.zig");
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

/// Writes one line per error, in source order, at most `error_lines_max`, then how many
/// more there are.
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
    var message_buffer: [unit_module.message_bytes_max]u8 = undefined;
    for (order[0..count]) |index| {
        const message = message_of(tree, tree.errors[index], &message_buffer);
        const place = place_of(tree.source, offsets[index]);
        try write_line(writer, path, place, message);
    }
    try write_dropped(writer, path, @intCast(tree.errors.len - count));
}

/// A unit's diagnostics (unit.zig), as `write_errors` writes a tree's: the same lines for
/// the same file.
pub fn write_unit(writer: *std.Io.Writer, unit: *const unit_module.Unit) std.Io.Writer.Error!void {
    const path = unit.path_text();
    assert(unit.diagnostics.len <= error_lines_max);
    for (unit.diagnostics) |diagnostic| {
        const message = unit.strings.get(diagnostic.message);
        const place: ?Place = if (diagnostic.position.is_none()) null else place: {
            const position = unit.position(diagnostic.position);
            break :place .{ .line = position.line, .column = position.column };
        };
        try write_line(writer, path, place, message);
    }
    try write_dropped(writer, path, unit.diagnostics_dropped);
}

/// One diagnostic: `path:line:column: message`, or `path: message` for the whole file.
pub fn write_line(
    writer: *std.Io.Writer,
    path: []const u8,
    place: ?Place,
    message: []const u8,
) std.Io.Writer.Error!void {
    assert(path.len > 0 and message.len > 0);
    if (place) |at| {
        assert(at.line >= 1 and at.column >= 1);
        try writer.print("{s}:{d}:{d}: {s}\n", .{ path, at.line, at.column, message });
    } else {
        try writer.print("{s}: {s}\n", .{ path, message });
    }
}

/// The line past the cap: how many diagnostics weren't written. Nothing when none.
pub fn write_dropped(
    writer: *std.Io.Writer,
    path: []const u8,
    dropped: u32,
) std.Io.Writer.Error!void {
    assert(path.len > 0);
    if (dropped == 0) return;
    const noun = if (dropped == 1) "error" else "errors";
    try writer.print("{s}: and {d} more {s}\n", .{ path, dropped, noun });
}

/// A parse that a full buffer stopped (parser.zig's `BufferLengths`): one `path: message`
/// line, since no place in the file is to blame. The tree is incomplete, so its own errors
/// aren't written.
pub fn write_buffer_full(
    writer: *std.Io.Writer,
    path: []const u8,
    failure: parser.ParseError,
) std.Io.Writer.Error!void {
    try write_line(writer, path, null, buffer_full_message(failure));
}

pub fn buffer_full_message(failure: parser.ParseError) []const u8 {
    assert(failure != error.SyntaxError);
    const prefix = "too dense to read: it has more ";
    const suffix = " than a file of its size may";
    return switch (failure) {
        error.SyntaxError => unreachable,
        error.TokenBufferFull => prefix ++ "tokens" ++ suffix,
        error.NodeBufferFull => prefix ++ "syntax nodes" ++ suffix,
        error.ExtraBufferFull => prefix ++ "lists" ++ suffix,
        error.ErrorBufferFull => prefix ++ "errors" ++ suffix,
    };
}

/// At most this many errors are written; past it they are counted.
pub const error_lines_max: u32 = unit_module.diagnostics_max;

/// A syntax error's message, without its place, written into `buffer`: every message fits
/// (`message_bytes_max`; a test checks the longest).
pub fn message_of(tree: *const ast.Ast, failure: ast.Error, buffer: []u8) []const u8 {
    assert(buffer.len >= unit_module.message_bytes_max);
    var writer: std.Io.Writer = .fixed(buffer);
    write_message(&writer, tree, failure) catch {
        // A message that doesn't fit is cut where it is full; none does today.
        assert(writer.buffered().len == buffer.len);
    };
    const message = writer.buffered();
    assert(message.len > 0);
    return message;
}

fn write_message(
    writer: *std.Io.Writer,
    tree: *const ast.Ast,
    failure: ast.Error,
) std.Io.Writer.Error!void {
    assert(failure.token < tree.token_tags.len);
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
}
