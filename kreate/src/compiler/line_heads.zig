//! A text line's inline logic, for the check of a translation (spec §10.1.6): each value,
//! form and marker in it, by its code as written, so that a translation's can be found among
//! the source line's.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const line_text = @import("line_text.zig");
const tokenizer = @import("tokenizer.zig");
const unit_builtins = @import("unit_builtins.zig");

const Piece = line_text.Piece;

/// What stands between two braces, up to a form's `:`.
pub const Head = struct {
    /// `@plural`, `if`, or "" for a value.
    name: []const u8,
    /// The code, with one space where any stand: `@plural(coins)`.
    code: []const u8,
    is_form: bool,
    /// A form's text choices; 0 for a value.
    choices: u32 = 0,
    /// Whether it stands in a choice of an `if` or a plural: the line may show without it.
    is_in_choice: bool,

    /// Whether it is a variation, which counts how often it was printed.
    pub fn is_variation(head: *const Head) bool {
        const class = unit_builtins.classes.get(head.name) orelse return false;
        return class == .variation;
    }

    /// Whether a translation keeps it as it is: a pause, or how words are shown.
    pub fn is_placeholder(head: *const Head) bool {
        for ([_][]const u8{ "@pause", "@em", "@style" }) |name| {
            if (std.mem.eql(u8, head.name, name)) return true;
        }
        return false;
    }

    pub fn is_plural(head: *const Head) bool {
        return head.is_form and std.mem.eql(u8, head.name, "@plural");
    }

    pub fn is_condition(head: *const Head) bool {
        return head.is_form and std.mem.eql(u8, head.name, "if");
    }

    /// `{@em: …}`, for a message.
    pub fn format(head: Head, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{{{s}{s}}}", .{ head.code, if (head.is_form) ": …" else "" });
    }
};

pub const Line = struct {
    /// The text after a sigil, as the scanners take it, and its pieces.
    source: []const u8,
    pieces: []const Piece,
    /// In the order they are written, which is that of a message's slots.
    heads: []const Head,

    /// Whether it ends in glue.
    pub fn is_glued(line: *const Line) bool {
        return line.pieces.len > 0 and line.pieces[line.pieces.len - 1].tag == .glue;
    }

    /// The most code points its text prints, its values left out: each form's longest choice.
    pub fn length(line: *const Line) u32 {
        // Before each open brace, and the longest choice after it so far.
        var before: [line_text.inline_depth_max]u32 = undefined;
        var longest: [line_text.inline_depth_max]u32 = undefined;
        var depth: u32 = 0;
        var count: u32 = 0;
        for (line.pieces, 0..) |piece, position| {
            switch (piece.tag) {
                .text => count += line.piece_length(piece, position, depth > 0),
                .glue => {},
                .expression_head, .form_head => {
                    before[depth] = count;
                    longest[depth] = 0;
                    depth += 1;
                    count = 0;
                },
                .choice_separator => {
                    longest[depth - 1] = @max(longest[depth - 1], count);
                    count = 0;
                },
                .close => {
                    depth -= 1;
                    count = before[depth] + @max(longest[depth], count);
                },
            }
        }
        assert(depth == 0);
        return count;
    }

    fn piece_length(line: *const Line, piece: Piece, position: usize, in_choice: bool) u32 {
        var buffer: [limits.line_token_bytes_max]u8 = undefined;
        var text = line_text.decode_text(line.source, piece, &buffer);
        // The spaces at a choice's ends don't print.
        const pieces = line.pieces;
        if (in_choice and (pieces[position - 1].tag == .form_head or
            pieces[position - 1].tag == .choice_separator)) text = std.mem.trimStart(u8, text, " ");
        if (in_choice and (pieces[position + 1].tag == .close or
            pieces[position + 1].tag == .choice_separator)) text = std.mem.trimEnd(u8, text, " ");
        return @intCast(std.unicode.utf8CountCodepoints(text) catch unreachable);
    }
};

pub const Scanned = union(enum) {
    line: Line,
    /// Why `text` is no line's.
    fault: []const u8,
};

/// Reads `text`, a line's without its sigil, or a tag's value: `kind` says which.
pub fn scan(arena: Allocator, text: []const u8, kind: line_text.Kind) Allocator.Error!Scanned {
    if (std.mem.indexOfScalar(u8, text, '\n') != null) {
        return .{ .fault = "a line break: a line of the story is one line" };
    }
    const words = std.mem.trim(u8, text, " ");
    if (words.len == 0) return .{ .fault = "only spaces" };
    const sigil = if (kind == .tag) "#" else "|";
    const source = try std.mem.concat(arena, u8, &.{ sigil, words });
    var tokens: tokenizer.Tokenizer = .init_at(source, 0);
    const token = tokens.next();
    if (token.tag == .invalid) return .{ .fault = tokens.invalid_reason.?.message() };
    assert(token.tag.is_line_token());
    // A `\r` at the end would end the line.
    if (token.end != source.len) {
        return .{ .fault = tokenizer.InvalidReason.stray_carriage_return.message() };
    }
    var buffer: [limits.line_token_bytes_max]Piece = undefined;
    const result = line_text.scan(source, 0, token.end, kind, &buffer);
    if (result.@"error") |failure| return .{ .fault = failure.kind.message() };
    const pieces = try arena.dupe(Piece, result.pieces);
    return .{ .line = .{
        .source = source,
        .pieces = pieces,
        .heads = try heads_of(arena, source, pieces),
    } };
}

/// The heads of `pieces`, a scanned line's.
pub fn heads_of(
    arena: Allocator,
    source: []const u8,
    pieces: []const Piece,
) Allocator.Error![]const Head {
    var heads: std.ArrayList(Head) = .empty;
    var open: [line_text.inline_depth_max]u32 = undefined;
    var depth: u32 = 0;
    for (pieces) |piece| {
        switch (piece.tag) {
            .text, .glue => {},
            .expression_head, .form_head => {
                const is_in_choice = for (open[0..depth]) |around| {
                    const outer = &heads.items[around];
                    if (outer.is_plural() or outer.is_condition()) break true;
                } else false;
                const is_form = piece.tag == .form_head;
                const code = try code_of(arena, source[piece.start..piece.end]);
                open[depth] = @intCast(heads.items.len);
                depth += 1;
                try heads.append(arena, .{
                    .name = name_of(code, is_form),
                    .code = code,
                    .is_form = is_form,
                    .choices = @intFromBool(is_form),
                    .is_in_choice = is_in_choice,
                });
            },
            .choice_separator => heads.items[open[depth - 1]].choices += 1,
            .close => depth -= 1,
        }
    }
    assert(depth == 0);
    return heads.items;
}

/// `written` without the spaces around it, and with one for any inside.
fn code_of(arena: Allocator, written: []const u8) Allocator.Error![]const u8 {
    var code: std.ArrayList(u8) = .empty;
    var words = std.mem.tokenizeScalar(u8, written, ' ');
    while (words.next()) |word| {
        if (code.items.len > 0) try code.append(arena, ' ');
        try code.appendSlice(arena, word);
    }
    assert(code.items.len > 0);
    return code.items;
}

/// The built-in that a form or a marker starts with, or `if`; "" for a value.
fn name_of(code: []const u8, is_form: bool) []const u8 {
    if (is_form and std.mem.startsWith(u8, code, "if ")) return "if";
    if (code[0] != '@') return "";
    const end = for (code[1..], 1..) |byte, index| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') break index;
    } else code.len;
    const name = code[0..end];
    const class = unit_builtins.classes.get(name) orelse return "";
    // `@min(a, b)` is a value like another.
    return if (is_form or class == .marker) name else "";
}
