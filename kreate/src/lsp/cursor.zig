//! What an editor's cursor stands at in a script (completions.zig): the word being typed, the
//! path or the sign before it, and whether it is in code. A line says that by itself, as no
//! token goes on over its end (goals §2).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const Span = @import("ranges.zig").Span;

const line_text = compiler.line_text;
const tokenizer_module = compiler.tokenizer;
const Tokenizer = tokenizer_module.Tokenizer;

pub const Cursor = struct {
    /// The word at the cursor, which a completion takes the place of; a built-in's with its `@`.
    word: Span,
    /// The part of it before the cursor.
    typed: []const u8,
    /// Where the path or the built-in starts whose last name the word is, or else the word: up
    /// to here the script says what may stand.
    start: u32,
    is_builtin: bool = false,
    /// The path before the word, without its last `.`: `fair`, `.moth`, or nothing for an
    /// item's first name. Null where the word starts a path.
    path: ?[]const u8 = null,
    /// Where the code of the inline form starts that it is in, after its `{`.
    head: ?u32 = null,
};

/// The cursor at byte `offset` of the script `text`, or null in a comment, in a string, in the
/// words of a line, in a number and anywhere else that no name or keyword stands.
pub fn find(text: []const u8, offset: u32) ?Cursor {
    assert(offset <= text.len);
    var cursor: Cursor = .{
        .word = .{ .start = offset, .end = offset },
        .typed = undefined,
        .start = undefined,
    };
    const word = &cursor.word;
    while (word.start > 0 and is_name_byte(text[word.start - 1])) word.start -= 1;
    while (word.end < text.len and is_name_byte(text[word.end])) word.end += 1;
    if (word.start < word.end and std.ascii.isDigit(text[word.start])) return null;
    if (word.start > 0 and text[word.start - 1] == '@') {
        word.start -= 1;
        cursor.is_builtin = true;
    }
    cursor.start = word.start;
    cursor.typed = text[word.start..offset];
    if (word.start > 0 and text[word.start - 1] == '.') {
        if (cursor.is_builtin) return null;
        const dot = word.start - 1;
        cursor.start = path_start(text, dot) orelse return null;
        cursor.path = text[cursor.start..dot];
    }
    switch (find_part(text, cursor.start)) {
        .code => return cursor,
        .head => |start| {
            cursor.head = start;
            return cursor;
        },
        .words => return null,
    }
}

/// The cursor in the text of a tag, `# KEY: VALUE`.
pub const TagCursor = struct {
    /// The key or the value at the cursor, which a completion takes the place of.
    word: Span,
    /// The part of it before the cursor.
    typed: []const u8,
    /// The key, where the cursor stands after its `:`.
    key: ?[]const u8,
};

/// The cursor at byte `offset` of the script `text`, or null where no tag's key and no name as
/// its value stands.
pub fn find_in_tag(text: []const u8, offset: u32) ?TagCursor {
    assert(offset <= text.len);
    const before = std.mem.findScalarLast(u8, text[0..offset], '\n');
    const line_start: u32 = if (before) |at|
        @intCast(at + 1)
    else
        @min(offset, tokenizer_module.byte_order_mark_length(text));
    // Nothing but spaces stands before a tag.
    const line = text[line_start..offset];
    const indent = line.len - std.mem.trimStart(u8, line, " \t").len;
    if (indent == line.len or line[indent] != '#') return null;
    const tag_start: u32 = @intCast(line_start + indent + 1);
    const written = text[tag_start..offset];
    const colon = std.mem.findScalar(u8, written, ':');
    const part = if (colon) |at| written[at + 1 ..] else written;
    const typed = std.mem.trimStart(u8, part, " ");
    for (typed) |byte| if (!is_name_byte(byte)) return null;
    var word: Span = .{ .start = @intCast(offset - typed.len), .end = offset };
    while (word.end < text.len and is_name_byte(text[word.end])) word.end += 1;
    const key = if (colon) |at| std.mem.trim(u8, written[0..at], " ") else null;
    return .{ .word = word, .typed = typed, .key = key };
}

fn is_name_byte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

/// Where the path starts that goes on with the `.` at `dot`, which is `dot` for an item. Null
/// after what is no path, such as a number.
fn path_start(text: []const u8, dot: u32) ?u32 {
    assert(text[dot] == '.');
    var step = dot;
    for (0..dot + 1) |_| {
        var start = step;
        if (start > 0 and text[start - 1] == '"') {
            // `@"end"`: a name that a script can't write bare.
            start = @intCast(std.mem.findLast(u8, text[0 .. start - 1], "@\"") orelse return null);
        } else {
            while (start > 0 and is_name_byte(text[start - 1])) start -= 1;
        }
        // No name stands before an item's.
        if (start == step) return step;
        if (std.ascii.isDigit(text[start])) return null;
        if (start == 0 or text[start - 1] != '.') return start;
        step = start - 1;
    }
    unreachable;
}

/// The part of a script that a place is in.
const Part = union(enum) {
    code,
    /// An inline form's code, which starts there.
    head: u32,
    /// The words of a line, a note, a comment or a string, or what no token reads.
    words,
};

/// What byte `place` of `text` is in, where a token could start.
fn find_part(text: []const u8, place: u32) Part {
    assert(place <= text.len);
    const before = std.mem.findScalarLast(u8, text[0..place], '\n');
    const line_start: u32 = if (before) |at|
        @intCast(at + 1)
    else
        tokenizer_module.byte_order_mark_length(text);
    if (place <= line_start) return .code;
    const line_end = std.mem.findScalarPos(u8, text, place, '\n') orelse text.len;
    var tokens: Tokenizer = .init_at(text[0..line_end], line_start);
    var end = line_start;
    for (0..line_end - line_start + 1) |_| {
        const token = tokens.next();
        if (token.tag == .end_of_file or token.start >= place) {
            const between = std.mem.trimStart(u8, text[end..place], " \t\r");
            return if (std.mem.startsWith(u8, between, "//")) .words else .code;
        }
        if (token.tag == .note) return .words;
        if (token.tag.is_line_token()) return part_of_line(text, token.start, place);
        if (token.end > place or token.tag == .invalid) return .words;
        end = token.end;
    }
    unreachable;
}

/// What `place` is in, within the text of the line token that starts at `start`.
fn part_of_line(text: []const u8, start: u32, place: u32) Part {
    return if (head_start(text, start, place)) |head| .{ .head = head } else .words;
}

/// Where the code of the inline form starts that `place` is in, within the text of the line
/// token that starts at `start`, or null in its words.
pub fn head_start(text: []const u8, start: u32, place: u32) ?u32 {
    assert(start < place);
    var pieces: [core.limits.line_token_bytes_max]line_text.Piece = undefined;
    // The line ends at the cursor, so only what is open there isn't closed.
    const scanned = line_text.scan(text, start, place, .say_prompt, &pieces);
    const failure = scanned.@"error" orelse return null;
    if (failure.kind != .unclosed_inline) return null;
    const code_start = failure.offset + 1;
    assert(text[failure.offset] == '{');
    for (scanned.pieces) |piece| {
        // Its code is over, and the cursor in the text after its `:`.
        if (piece.tag == .form_head and piece.start == code_start) return null;
    }
    return code_start;
}

test "the word at a cursor, and what stands before it" {
    // `¦` is the cursor. Then the word, the path's start, and the path, `-` for none.
    const cases = [_]struct { []const u8, ?[3][]const u8 }{
        .{ "¦", .{ "", "", "-" } },
        .{ "  ne¦eds x", .{ "needs", "needs x", "-" } },
        .{ "go fair.ga¦te", .{ "gate", "fair.gate", "fair" } },
        .{ "go fair.¦", .{ "", "fair.", "fair" } },
        .{ "go a.b.c¦", .{ "c", "a.b.c", "a.b" } },
        .{ "x = .mo¦", .{ "mo", ".mo", "" } },
        .{ "x = .moth.po¦ + 1", .{ "po", ".moth.po + 1", ".moth" } },
        .{ ".¦", .{ "", ".", "" } },
        .{ "a.@\"end\".x¦", .{ "x", "a.@\"end\".x", "a.@\"end\"" } },
        .{ "x = @ti¦mes(y)", .{ "@times", "@times(y)", "-" } },
        .{ "x = @¦", .{ "@", "@", "-" } },
        .{ "| Some wo¦rds", null },
        .{ "| {co¦ins}", .{ "coins", "coins}", "-" } },
        .{ "| {if x: a / fa¦ir}", null },
        .{ "| {if x: a / {fa¦ir}}", .{ "fair", "fair}}", "-" } },
        .{ "| {if x: a} wo¦", null },
        .{ "do ? Pay {¦", .{ "", "", "-" } },
        .{ "x // a com¦ment", null },
        .{ "// a com¦ment", null },
        .{ "/// a no¦te", null },
        .{ "a / b¦", .{ "b", "b", "-" } },
        .{ "actor \"Ga¦te\"", null },
        .{ "x = 1.5¦", null },
        .{ "x = 12¦", null },
        .{ "x = 1.¦", null },
        .{ "x $ y¦", null },
        .{ tokenizer_module.byte_order_mark ++ "va¦r", .{ "var", "var", "-" } },
    };
    for (cases) |case| {
        const marked, const expected = case;
        errdefer std.debug.print("at {s}\n", .{marked});
        const offset = std.mem.find(u8, marked, "¦").?;
        var buffer: [64]u8 = undefined;
        const after = marked[offset + "¦".len ..];
        const text = try std.fmt.bufPrint(&buffer, "{s}{s}", .{ marked[0..offset], after });
        const cursor = find(text, @intCast(offset)) orelse {
            try std.testing.expectEqual(expected, null);
            continue;
        };
        try std.testing.expect(expected != null);
        const word, const rest, const path = expected.?;
        try std.testing.expectEqualStrings(word, text[cursor.word.start..cursor.word.end]);
        try std.testing.expectEqualStrings(rest, text[cursor.start..]);
        try std.testing.expectEqualStrings(path, cursor.path orelse "-");
    }
}

test "the key or the value of a tag at a cursor" {
    // `¦` is the cursor. Then the word, and the key before it, `-` for none.
    const cases = [_]struct { []const u8, ?[2][]const u8 }{
        .{ "#¦", .{ "", "-" } },
        .{ "    # ¦", .{ "", "-" } },
        .{ "# mo¦od: dim", .{ "mood", "-" } },
        .{ "# mood:¦", .{ "", "mood" } },
        .{ "x = 1\n# mood : di¦m", .{ "dim", "mood" } },
        .{ "# mood: dim ¦", null },
        .{ "# title: A li¦ne", null },
        .{ "# mood: {is¦}", null },
        .{ "¦# mood", null },
        .{ "| #mo¦od", null },
        .{ "", null },
        .{ tokenizer_module.byte_order_mark ++ "#ti¦", .{ "ti", "-" } },
    };
    for (cases) |case| {
        const marked, const expected = case;
        errdefer std.debug.print("at {s}\n", .{marked});
        const offset = std.mem.find(u8, marked, "¦") orelse {
            try std.testing.expectEqual(null, find_in_tag(marked, 0));
            continue;
        };
        var buffer: [64]u8 = undefined;
        const after = marked[offset + "¦".len ..];
        const text = try std.fmt.bufPrint(&buffer, "{s}{s}", .{ marked[0..offset], after });
        const cursor = find_in_tag(text, @intCast(offset)) orelse {
            try std.testing.expectEqual(expected, null);
            continue;
        };
        try std.testing.expect(expected != null);
        const word, const key = expected.?;
        try std.testing.expectEqualStrings(word, text[cursor.word.start..cursor.word.end]);
        try std.testing.expectEqualStrings(key, cursor.key orelse "-");
    }
}
