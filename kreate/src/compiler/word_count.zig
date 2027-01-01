//! The words and characters of a text that a reader can see (spec §11.4.7), for the numbers that
//! writers and translators are paid by. All the choices of a text count, as each was written and
//! is to be translated; a value, `{coins}`, counts as none.
//!
//! A word is what stands between two spaces or em dashes and has a letter or a digit in it. A
//! Chinese or Japanese character is a word of its own, as their texts have no spaces.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const line_heads = @import("line_heads.zig");
const line_text = @import("line_text.zig");
const text_template = @import("text_template.zig");
const Kind = @import("translation_units.zig").Kind;

const Line = line_heads.Line;

pub const Count = struct {
    words: u32 = 0,
    /// Code points, the spaces among them.
    characters: u32 = 0,

    pub fn add(count: *Count, other: Count) void {
        count.words += other.words;
        count.characters += other.characters;
    }
};

/// What `text`, a story's or a translation's of `kind`, as written, counts; null for one that
/// isn't a text of a story, which only a translation can be.
pub fn of_text(arena: Allocator, kind: Kind, text: []const u8) Allocator.Error!?Count {
    switch (kind) {
        .data, .plural => {
            var counter: Counter = .{};
            counter.read(text);
            return counter.count;
        },
        .template => {},
        .tag => return of_line(arena, .tag, text),
        .text, .title, .name => return of_line(arena, .prose, text),
    }
    var count: Count = .{};
    var spans: text_template.Lines = .{ .text = text };
    while (spans.next()) |span| {
        const words = std.mem.trim(u8, text[span.start..span.end], " ");
        // An empty line, which is no line's text.
        if (words.len == 0) continue;
        count.add(try of_line(arena, .tag, words) orelse return null);
    }
    return count;
}

/// What the forms of a plural count, each the whole text with one of them in place, as a
/// catalog has it (spec §10.3.1). What they begin and end with alike was written once.
pub fn of_forms(
    arena: Allocator,
    kind: Kind,
    forms: []const []const u8,
) Allocator.Error!?Count {
    assert(forms.len > 0);
    var count: Count = .{};
    const is_literal = kind == .data or kind == .plural;
    const shared: Shared = if (is_literal) .{} else .of(forms);
    for (forms, 0..) |form, index| {
        if (!is_literal and index > 0 and std.mem.eql(u8, form, forms[0])) continue;
        const end = form.len - shared.suffix;
        const own = if (index == 0) form else form[shared.prefix..end];
        if (std.mem.trim(u8, own, " \n").len == 0) continue;
        count.add(try of_text(arena, kind, own) orelse return null);
    }
    return count;
}

fn of_line(arena: Allocator, kind: line_text.Kind, text: []const u8) Allocator.Error!?Count {
    return switch (try line_heads.scan(arena, text, kind)) {
        .line => |*line| of_scanned(line),
        .fault => null,
    };
}

/// The bytes that forms have alike, up to a space and from one on, outside of any braces.
const Shared = struct {
    prefix: u32 = 0,
    suffix: u32 = 0,

    fn of(forms: []const []const u8) Shared {
        const first = forms[0];
        var shared: Shared = .{};
        var shortest = first.len;
        for (forms[1..]) |form| shortest = @min(shortest, form.len);
        var depth: u32 = 0;
        var index: usize = 0;
        var is_prefix = true;
        while (index < first.len) : (index += 1) {
            is_prefix = is_prefix and for (forms[1..]) |form| {
                if (index >= form.len or form[index] != first[index]) break false;
            } else true;
            switch (first[index]) {
                '\\' => index += 1,
                '{' => depth += 1,
                '}' => depth -|= 1,
                ' ', '\n' => if (depth == 0) {
                    if (is_prefix) {
                        shared.prefix = @intCast(index + 1);
                        continue;
                    }
                    const suffix: u32 = @intCast(first.len - index);
                    if (shared.prefix + suffix > shortest) continue;
                    for (forms[1..]) |form| {
                        if (!std.mem.endsWith(u8, form, first[index..])) break;
                    } else {
                        shared.suffix = suffix;
                        break;
                    }
                },
                else => {},
            }
        }
        assert(shared.prefix + shared.suffix <= shortest);
        return shared;
    }
};

fn of_scanned(line: *const Line) Count {
    var counter: Counter = .{};
    // Whether the word before each open form goes on into its choices.
    var before: [line_text.inline_depth_max]bool = undefined;
    var depth: u32 = 0;
    var heads_read: u32 = 0;
    for (line.pieces, 0..) |piece, position| {
        switch (piece.tag) {
            .text => {
                var buffer: [limits.line_token_bytes_max]u8 = undefined;
                const text = line_text.decode_text(line.source, piece, &buffer);
                counter.read(if (depth == 0)
                    text
                else
                    line_text.trim_choice(line.pieces, position, text));
            },
            .expression_head, .form_head => {
                const head = &line.heads[heads_read];
                heads_read += 1;
                // What a value prints is a word, which isn't the writer's: `{name}'s`.
                if (!head.is_form and !head.is_placeholder()) counter.in_word = true;
                before[depth] = counter.in_word;
                depth += 1;
            },
            .choice_separator => counter.in_word = before[depth - 1],
            .close => depth -= 1,
            .glue => {},
        }
    }
    assert(depth == 0 and heads_read == line.heads.len);
    return counter.count;
}

const Counter = struct {
    count: Count = .{},
    /// Whether the word that the text is in was counted.
    in_word: bool = false,

    fn read(counter: *Counter, text: []const u8) void {
        var view: std.unicode.Utf8Iterator = .{ .bytes = text, .i = 0 };
        while (view.nextCodepoint()) |character| {
            counter.count.characters += @intFromBool(character != '\n');
            switch (class_of(character)) {
                .space => counter.in_word = false,
                .mark => {},
                .letter => {
                    counter.count.words += @intFromBool(!counter.in_word);
                    counter.in_word = true;
                },
                .ideograph => {
                    counter.count.words += 1;
                    counter.in_word = false;
                },
            }
        }
        assert(counter.count.words <= counter.count.characters);
    }
};

const Class = enum {
    /// Ends a word.
    space,
    /// Makes no word: a full stop, a dash, an emoji.
    mark,
    /// Or a digit.
    letter,
    /// A word of its own: Han, Hiragana and Katakana.
    ideograph,
};

const Range = struct { first: u21, last: u21, class: Class };

/// The blocks beyond ASCII that hold no letters, and the ideographs. Sorted.
const ranges = [_]Range{
    .{ .first = 0x80, .last = 0x9f, .class = .mark },
    .{ .first = 0xa0, .last = 0xa0, .class = .space },
    .{ .first = 0xa1, .last = 0xa9, .class = .mark },
    .{ .first = 0xab, .last = 0xb1, .class = .mark },
    .{ .first = 0xb4, .last = 0xb4, .class = .mark },
    .{ .first = 0xb6, .last = 0xb8, .class = .mark },
    .{ .first = 0xbb, .last = 0xbb, .class = .mark },
    .{ .first = 0xbf, .last = 0xbf, .class = .mark },
    .{ .first = 0xd7, .last = 0xd7, .class = .mark },
    .{ .first = 0xf7, .last = 0xf7, .class = .mark },
    .{ .first = 0x37e, .last = 0x37e, .class = .mark },
    .{ .first = 0x387, .last = 0x387, .class = .mark },
    .{ .first = 0x55a, .last = 0x55f, .class = .mark },
    .{ .first = 0x589, .last = 0x58a, .class = .mark },
    .{ .first = 0x5be, .last = 0x5be, .class = .mark },
    .{ .first = 0x60c, .last = 0x60d, .class = .mark },
    .{ .first = 0x61b, .last = 0x61f, .class = .mark },
    .{ .first = 0x6d4, .last = 0x6d4, .class = .mark },
    .{ .first = 0x964, .last = 0x965, .class = .mark },
    .{ .first = 0x2000, .last = 0x200b, .class = .space },
    .{ .first = 0x200c, .last = 0x2013, .class = .mark },
    // The em dash, and the one before who speaks.
    .{ .first = 0x2014, .last = 0x2015, .class = .space },
    .{ .first = 0x2016, .last = 0x2027, .class = .mark },
    .{ .first = 0x2028, .last = 0x2029, .class = .space },
    .{ .first = 0x202a, .last = 0x202e, .class = .mark },
    .{ .first = 0x202f, .last = 0x202f, .class = .space },
    .{ .first = 0x2030, .last = 0x205e, .class = .mark },
    .{ .first = 0x205f, .last = 0x205f, .class = .space },
    .{ .first = 0x2060, .last = 0x206f, .class = .mark },
    .{ .first = 0x20a0, .last = 0x20cf, .class = .mark },
    .{ .first = 0x2190, .last = 0x245f, .class = .mark },
    .{ .first = 0x2500, .last = 0x2bff, .class = .mark },
    .{ .first = 0x2e00, .last = 0x2e7f, .class = .mark },
    .{ .first = 0x3000, .last = 0x3000, .class = .space },
    .{ .first = 0x3001, .last = 0x3004, .class = .mark },
    .{ .first = 0x3005, .last = 0x3007, .class = .ideograph },
    .{ .first = 0x3008, .last = 0x3020, .class = .mark },
    .{ .first = 0x3030, .last = 0x303f, .class = .mark },
    .{ .first = 0x3041, .last = 0x309f, .class = .ideograph },
    .{ .first = 0x30a0, .last = 0x30a0, .class = .mark },
    .{ .first = 0x30a1, .last = 0x30fa, .class = .ideograph },
    .{ .first = 0x30fb, .last = 0x30fb, .class = .mark },
    .{ .first = 0x30fc, .last = 0x30ff, .class = .ideograph },
    .{ .first = 0x31f0, .last = 0x31ff, .class = .ideograph },
    .{ .first = 0x3400, .last = 0x4dbf, .class = .ideograph },
    .{ .first = 0x4e00, .last = 0x9fff, .class = .ideograph },
    .{ .first = 0xf900, .last = 0xfaff, .class = .ideograph },
    .{ .first = 0xfe00, .last = 0xfe6f, .class = .mark },
    .{ .first = 0xfeff, .last = 0xff0f, .class = .mark },
    .{ .first = 0xff1a, .last = 0xff20, .class = .mark },
    .{ .first = 0xff3b, .last = 0xff40, .class = .mark },
    .{ .first = 0xff5b, .last = 0xff65, .class = .mark },
    .{ .first = 0xff66, .last = 0xff9d, .class = .ideograph },
    .{ .first = 0x1f000, .last = 0x1faff, .class = .mark },
    .{ .first = 0x20000, .last = 0x3ffff, .class = .ideograph },
};

comptime {
    for (ranges[0 .. ranges.len - 1], ranges[1..]) |range, next| {
        assert(range.first <= range.last and range.last < next.first);
    }
}

fn class_of(character: u21) Class {
    if (character < 0x80) {
        const byte: u8 = @intCast(character);
        if (std.ascii.isWhitespace(byte)) return .space;
        return if (std.ascii.isAlphanumeric(byte)) .letter else .mark;
    }
    for (ranges) |range| {
        if (character < range.first) break;
        if (character <= range.last) return range.class;
    }
    return .letter;
}

const testing = std.testing;

fn expect_count(kind: Kind, forms: []const []const u8, words: u32, characters: u32) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    errdefer std.debug.print("text '{s}'\n", .{forms[0]});
    const count = (try of_forms(arena_state.allocator(), kind, forms)).?;
    try testing.expectEqual(Count{ .words = words, .characters = characters }, count);
}

test "a word has a letter or a digit, and stands between spaces or em dashes" {
    try expect_count(.data, &.{"The moth's well-known trick, 3 times."}, 6, 37);
    try expect_count(.data, &.{"Yes—no … !"}, 2, 10);
    try expect_count(.data, &.{"Où ça ?\nIci."}, 3, 11);
    try expect_count(.data, &.{"Ночь, улица 🎉"}, 2, 13);
    try expect_count(.data, &.{"- \u{2013} !"}, 0, 5);
}

test "a Chinese or Japanese character is a word" {
    try expect_count(.data, &.{"你好,Wren。"}, 3, 8);
    try expect_count(.data, &.{"ランタン祭り"}, 6, 6);
    try expect_count(.data, &.{"등불 축제"}, 2, 5);
}

test "all choices of a text count, and a value doesn't" {
    try expect_count(.text, &.{"You have {coins} {@plural(coins): coin / coins}."}, 4, 20);
    try expect_count(.text, &.{"{name}'s stall"}, 1, 8);
    try expect_count(.text, &.{"stor{@plural(n): y / ies}"}, 1, 8);
    try expect_count(.text, &.{"{if a: Yes / No}, {@em: un}{@pause 1}real \\"}, 3, 14);
    try expect_count(.title, &.{"Left \\/ right"}, 2, 12);
}

test "a template's lines, and a plural's forms in the data" {
    try expect_count(.template, &.{"Deals {damage}.\n\nDraw {draws}."}, 2, 13);
    try expect_count(.plural, &.{ "pack of cards", "packs of cards" }, 6, 27);
}

test "what a catalog's forms share counts once" {
    const cards = [_][]const u8{ "Sie haben eine Karte hier.", "Sie haben {n} Karten hier." };
    try expect_count(.text, &cards, 6, 33);
    try expect_count(.text, &.{ "Ein Rabe", "Raben" }, 3, 13);
    try expect_count(.text, &.{ "{if a: x y / z} b", "{if a: x y / w} b" }, 7, 10);
    try expect_count(.text, &.{ "gleich viel", "gleich viel" }, 2, 11);
}

test "a text that is none isn't counted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqual(null, try of_text(arena, .text, "a {b"));
    try testing.expectEqual(null, try of_forms(arena, .template, &.{ "a", "}" }));
}
