//! Which heading of the spec says what stands at a place in a story's file (spec §11.6.9). The
//! service's tests check that every heading is there, and that each word of kreate's has one
//! (service/help_topics_test.zig).

const std = @import("std");
const assert = std.debug.assert;

/// The headings by their anchors, as GitHub makes them.
const Topic = struct { words: []const []const u8, anchor: []const u8 };

/// Where one begins who is at nothing in particular.
pub const guide = "19-writers-guide";
pub const data_files = "36-data-files";
pub const tool_files = "37-tool-files";
pub const story_tests = "112-story-tests";

const texts = "51-text-tags-and-notes";
const inline_logic = "62-inline-logic";
const options = "48-options";

/// Words of scripts, and of the built-ins those that have more than their table.
pub const topics = [_]Topic{
    .{ .words = &.{"area"}, .anchor = "46-areas" },
    .{ .words = &.{ "cue", "side", "with" }, .anchor = "47-cues" },
    .{ .words = &.{ "do", "say", "needs", "wants" }, .anchor = options },
    .{ .words = &.{"ask"}, .anchor = "58-ask" },
    .{ .words = &.{"end"}, .anchor = "59-row-boundaries" },
    .{ .words = &.{"var"}, .anchor = "41-variables" },
    .{ .words = &.{"function"}, .anchor = "44-functions" },
    .{ .words = &.{ "routine", "extern", "@wait" }, .anchor = "45-routines" },
    .{ .words = &.{"enum"}, .anchor = "43-enums" },
    .{ .words = &.{"character"}, .anchor = "49-characters" },
    .{ .words = &.{"actor"}, .anchor = "410-props" },
    .{ .words = &.{"on"}, .anchor = "411-answers" },
    .{ .words = &.{"bark"}, .anchor = "88-barks" },
    .{ .words = &.{ "once", "again" }, .anchor = "83-how-often" },
    .{ .words = &.{ "if", "else", "also" }, .anchor = "56-conditional-rows-and-also" },
    .{ .words = &.{"go"}, .anchor = "55-moves" },
    .{ .words = &.{"finish"}, .anchor = "810-ending-a-run" },
    .{ .words = &.{ "and", "or", "not", "has", "lacks" }, .anchor = "64-operators" },
    .{
        .words = &.{ "@times", "@this_visit", "@picks_since" },
        .anchor = "65-histories-and-counts",
    },
    .{ .words = &.{ "@stopping", "@cycle", "@shuffle", "@once" }, .anchor = "57-variation-rows" },
    .{ .words = &.{ "@em", "@style", "@pause", "@plural" }, .anchor = inline_logic },
    .{ .words = &.{"@reset"}, .anchor = "812-resets" },
    .{ .words = &.{"@seed_random"}, .anchor = "813-random-streams" },
    .{ .words = &.{"@event"}, .anchor = "46-areas" },
    .{ .words = &.{"@field"}, .anchor = data_files },
    .{ .words = &.{ "|", "#", "///" }, .anchor = texts },
    .{ .words = &.{"?"}, .anchor = options },
    .{ .words = &.{"{"}, .anchor = inline_logic },
    .{ .words = &.{"name:"}, .anchor = "52-spoken-lines" },
    .{ .words = &.{"name("}, .anchor = "54-uses" },
    .{ .words = &.{"name ="}, .anchor = "53-effects" },
};

pub fn anchor_of(word: []const u8) ?[]const u8 {
    assert(word.len > 0);
    for (&topics) |*topic| {
        for (topic.words) |known| if (std.mem.eql(u8, known, word)) return topic.anchor;
    }
    // Most built-ins stand in one table.
    return if (word[0] == '@' and word.len > 1) anchor_of_built_in else null;
}

const anchor_of_built_in = "7-built-ins";

/// The heading for what stands at the byte `offset` of a script: the word of kreate's that is
/// there, what the text there belongs to, or what the whole line is.
pub fn topic_in_script(text: []const u8, offset: usize) []const u8 {
    assert(offset <= text.len);
    const start = if (std.mem.lastIndexOfScalar(u8, text[0..offset], '\n')) |end| end + 1 else 0;
    const end = std.mem.indexOfScalarPos(u8, text, offset, '\n') orelse text.len;
    const line = text[start..end];
    const column = offset - start;
    const sigil = sigil_of(line);
    const in_text = sigil != null and column > sigil.?;
    if (!in_text or is_in_braces(line[sigil.?..], column - sigil.?)) {
        if (anchor_of_word(line, column)) |anchor| return anchor;
        if (in_text) return inline_logic;
    } else return anchor_of(sigil_word(line[sigil.?..])) orelse guide;
    return topic_of_line(line) orelse guide;
}

/// Where a line's text begins, be it prose, a title, a tag or a comment.
fn sigil_of(line: []const u8) ?usize {
    var is_quoted = false;
    for (line, 0..) |byte, position| {
        if (byte == '"' and (position == 0 or line[position - 1] != '\\')) is_quoted = !is_quoted;
        if (is_quoted) continue;
        if (byte == '|' or byte == '?' or byte == '#') return position;
        if (std.mem.startsWith(u8, line[position..], "//")) return position;
    }
    return null;
}

fn sigil_word(text: []const u8) []const u8 {
    assert(text.len > 0);
    return if (std.mem.startsWith(u8, text, "///")) "///" else text[0..1];
}

/// Whether the byte `position` of a line's text stands in inline logic.
fn is_in_braces(text: []const u8, position: usize) bool {
    var depth: u32 = 0;
    for (text[0..@min(position, text.len)], 0..) |byte, place| {
        if (place > 0 and text[place - 1] == '\\') continue;
        if (byte == '{') depth += 1;
        if (byte == '}') depth -|= 1;
    }
    return depth > 0;
}

/// For the word at `column`, or the one that ends there.
fn anchor_of_word(line: []const u8, column: usize) ?[]const u8 {
    assert(column <= line.len);
    var start = column;
    while (start > 0 and is_letter(line[start - 1])) start -= 1;
    var end = column;
    if (end < line.len and line[end] == '@') end += 1;
    while (end < line.len and is_letter(line[end])) end += 1;
    if (start > 0 and line[start - 1] == '@') start -= 1;
    // Behind a dot it is a name, whatever it is.
    if (start == end or (start > 0 and line[start - 1] == '.')) return null;
    return anchor_of(line[start..end]);
}

fn topic_of_line(line: []const u8) ?[]const u8 {
    const code = std.mem.trim(u8, line, " \t\r");
    if (code.len == 0) return null;
    var end: usize = 0;
    while (end < code.len and (is_letter(code[end]) or code[end] == '@')) end += 1;
    const first = code[0..end];
    if (first.len > 0 and std.mem.eql(u8, first, "end")) {
        var words = std.mem.tokenizeScalar(u8, code[end..], ' ');
        if (words.next()) |closed| if (anchor_of(closed)) |anchor| return anchor;
    }
    if (first.len > 0) if (anchor_of(first)) |anchor| return anchor;
    // A path, and what is done with it.
    while (end < code.len and (is_letter(code[end]) or code[end] == '.')) end += 1;
    if (end == 0 or end == code.len) return null;
    const rest = std.mem.trimStart(u8, code[end..], " ");
    if (rest.len == 0) return null;
    return switch (rest[0]) {
        ':' => anchor_of("name:"),
        '(' => anchor_of("name("),
        '=', '+', '-' => anchor_of("name ="),
        else => null,
    };
}

fn is_letter(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}
