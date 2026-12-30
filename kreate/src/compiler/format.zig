//! The formatter (spec §2.7): writes a file in kreate's one layout, as `zig fmt` does for Zig.
//! format_lines.zig says which tokens start a line and how deep; this file writes the tokens,
//! the spaces between them and the comments, which the tokenizer skips and which are found again
//! in the gaps between two tokens. The tokens' bytes and the comments' are copied, never made
//! anew.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const ast = @import("ast.zig");
const format_lines = @import("format_lines.zig");
const parser = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");
const Tag = tokenizer.Tag;

pub const Buffers = format_lines.Buffers;

pub const Error = error{
    /// The tree has syntax errors: what a bad line means isn't known, so nothing is moved.
    SyntaxErrors,
    /// The formatted file is longer than `output`.
    OutputFull,
};

/// What a line is indented by for each block it is in.
pub const indent = "    ";

/// The file of `tree` in the layout of §2.7, in `output`. One as long as a file may be
/// (`limits.file_bytes_max`) is enough for every file that kreate would read again.
pub fn format(tree: *const ast.Ast, buffers: Buffers, output: []u8) Error![]const u8 {
    assert(tree.source.len <= limits.file_bytes_max);
    if (tree.errors.len > 0) return error.SyntaxErrors;
    const places = format_lines.place_tokens(tree, buffers);
    var writer: Writer = .{ .source = tree.source, .output = output };
    for (places, tree.token_tags[0..places.len], tree.token_starts[0..places.len]) |
        place,
        tag,
        start,
    | {
        assert(tag != .invalid and tag != .end_of_file);
        const token: Token = .{ .place = place, .tag = tag };
        try writer.write_gap(start, token);
        try writer.write_token(start, token);
    }
    assert(tree.token_tags[places.len] == .end_of_file);
    try writer.write_gap(@intCast(tree.source.len), null);
    if (writer.used > 0) try writer.append("\n");
    return output[0..writer.used];
}

const Token = struct {
    place: format_lines.Place,
    tag: Tag,
};

const Writer = struct {
    source: []const u8,
    output: []u8,
    used: u32 = 0,
    /// Where the token before ends in the source.
    gap_start: u32 = 0,
    /// The token before, or null at the start.
    before: ?Tag = null,
    /// Whether that token is a `-` without a left side.
    before_negates: bool = false,
    /// The depth of the last line that started, not one that goes on after a break.
    depth: u8 = 0,

    fn append(writer: *Writer, bytes: []const u8) Error!void {
        assert(writer.used <= writer.output.len);
        if (bytes.len > writer.output.len - writer.used) return error.OutputFull;
        @memcpy(writer.output[writer.used..][0..bytes.len], bytes);
        writer.used += @intCast(bytes.len);
    }

    /// Ends the line, if there is one, and starts the next.
    fn break_line(writer: *Writer, depth: u8, blank: bool) Error!void {
        assert(depth <= format_lines.depth_max + 1);
        if (writer.used > 0) try writer.append(if (blank) "\n\n" else "\n");
        for (0..depth) |_| try writer.append(indent);
    }

    /// Writes the comments between the token before and `next`, which starts at `gap_end` (null
    /// for the file's end), and the break or the space before `next`.
    fn write_gap(writer: *Writer, gap_end: u32, next: ?Token) Error!void {
        assert(writer.gap_start <= gap_end);
        var gap: Gap = .{ .source = writer.source[0..gap_end], .index = writer.gap_start };
        if (writer.gap_start == 0) gap.index = tokenizer.byte_order_mark_length(writer.source);
        var has_comment = false;
        var newlines = gap.skip_space();
        while (gap.next_comment()) |comment| {
            if (newlines == 0 and writer.used > 0) {
                try writer.append(" ");
            } else {
                const depth = writer.comment_depth(next);
                try writer.break_line(depth, newlines >= 2 and depth <= writer.depth);
                // One inside a line of code leaves the depth of that line as it is.
                if (next == null or next.?.place.starts_line()) writer.depth = depth;
            }
            try writer.append(comment);
            has_comment = true;
            newlines = gap.skip_space();
        }
        const token = next orelse return;
        if (token.place.starts_line()) {
            const depth = token.place.depth;
            const blank = newlines >= 2 and depth <= writer.depth and token.tag != .keyword_end;
            try writer.break_line(depth, blank);
            writer.depth = depth;
        } else if (has_comment or (newlines > 0 and writer.keeps_break(token.tag))) {
            try writer.break_line(writer.depth + 1, false);
        } else if (writer.has_space_before(token.tag)) {
            try writer.append(" ");
        }
    }

    /// The depth of a comment on a line of its own: that of the line after it, and in front of an
    /// `end` that of the block's lines.
    fn comment_depth(writer: *const Writer, next: ?Token) u8 {
        const token = next orelse return 0;
        if (!token.place.starts_line()) return writer.depth + 1;
        const depth: u8 = token.place.depth;
        assert(depth <= format_lines.depth_max);
        return if (token.tag == .keyword_end) depth + 1 else depth;
    }

    /// Whether a break of the writer's before `next` stays: after a comma, a colon or a binary
    /// operator, but a line token stands on the line of its code.
    fn keeps_break(writer: *const Writer, next: Tag) bool {
        const before = writer.before.?;
        assert(!before.is_line_token());
        if (next.is_line_token() or writer.before_negates) return false;
        return before == .comma or before == .colon or is_binary(before);
    }

    fn has_space_before(writer: *const Writer, next: Tag) bool {
        const before = writer.before.?;
        assert(!before.is_line_token());
        if (writer.before_negates) return false;
        if (before == .paren_left or before == .bracket_left) return false;
        return switch (next) {
            .comma, .colon, .paren_right, .bracket_right => false,
            // A call's or a header's `(`, not one after an operator or a word.
            .paren_left => before != .identifier and before != .dot_name and before != .builtin,
            // A path's next step.
            .dot_name => before != .identifier and before != .dot_name,
            else => true,
        };
    }

    fn write_token(writer: *Writer, start: u32, token: Token) Error!void {
        assert(start >= writer.gap_start);
        const end = tokenizer.token_end(writer.source, start, token.tag);
        const bytes = writer.source[start..end];
        if (token.tag.is_line_token()) {
            try writer.write_line_token(token.tag, bytes);
        } else {
            try writer.append(bytes);
        }
        const starts = token.place.starts_line();
        const has_left_side = !starts and writer.before != null and ends_operand(writer.before.?);
        writer.before_negates = token.tag == .minus and !has_left_side;
        writer.before = token.tag;
        writer.gap_start = end;
    }

    /// The sigil, one space and the text, without the spaces at its end (§2.2.1).
    fn write_line_token(writer: *Writer, tag: Tag, bytes: []const u8) Error!void {
        const sigil_length: u32 = if (tag == .note) 3 else 1;
        assert(bytes.len >= sigil_length);
        const text = std.mem.trim(u8, bytes[sigil_length..], " ");
        try writer.append(bytes[0..sigil_length]);
        // A text as long as a line token may be has no room for the space.
        const fits = sigil_length + 1 + text.len <= limits.line_token_bytes_max;
        if (text.len > 0 and fits) try writer.append(" ");
        try writer.append(text);
    }
};

/// Reads what stands between two tokens: spaces, newlines and comments.
const Gap = struct {
    /// The source up to the token after the gap.
    source: []const u8,
    index: u32,

    /// Moves past spaces and line ends, and gives how many lines ended.
    fn skip_space(gap: *Gap) u32 {
        assert(gap.index <= gap.source.len);
        var newlines: u32 = 0;
        while (gap.index < gap.source.len) : (gap.index += 1) {
            switch (gap.source[gap.index]) {
                '\n' => newlines += 1,
                ' ', '\t', '\r' => {},
                else => break,
            }
        }
        return newlines;
    }

    /// The comment that the gap stands at, without the spaces at its end, or null at its end.
    fn next_comment(gap: *Gap) ?[]const u8 {
        if (gap.index == gap.source.len) return null;
        const rest = gap.source[gap.index..];
        assert(std.mem.startsWith(u8, rest, "//"));
        const line = std.mem.sliceTo(rest, '\n');
        gap.index += @intCast(line.len);
        return std.mem.trimEnd(u8, line, " \r");
    }
};

/// Whether `tag` may end the left side of a binary operator.
fn ends_operand(tag: Tag) bool {
    return switch (tag) {
        .identifier, .dot_name, .integer, .float, .string, .paren_right, .bracket_right => true,
        else => false,
    };
}

/// A binary operator, a word among them, or the `=` of a declaration, an effect or a setting.
fn is_binary(tag: Tag) bool {
    return switch (tag) {
        .plus, .minus, .star, .slash, .equal => true,
        .equal_equal, .bang_equal, .less, .less_equal, .greater, .greater_equal => true,
        .keyword_and, .keyword_or, .keyword_has, .keyword_lacks => true,
        else => false,
    };
}
