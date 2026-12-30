//! A line as a catalog has it (spec §10.3.1). Translation tools know plurals: a text with a
//! singular and a plural, for which a language gives each of its forms, a whole sentence each.
//! So a line with one `{@plural(n): one / other}` is two texts in a catalog, each the whole
//! line with one of the forms in place: a language that counts otherwise than the source, or
//! whose verb changes too, has all its words to change. Any other line stays as written.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const line_heads = @import("line_heads.zig");
const line_text = @import("line_text.zig");
const unit_builtins = @import("unit_builtins.zig");

const Piece = line_text.Piece;

/// The forms such a line has: English's, and most languages' that games are written in.
pub const forms_count = 2;

const plural_name = "@plural";

pub const Plural = struct {
    /// What picks the form, as written: `@plural(coins)`.
    head: []const u8,
    /// The line with each form in place.
    forms: [forms_count][]const u8,

    /// What it counts: `coins`.
    pub fn number(plural: *const Plural) []const u8 {
        const start = std.mem.indexOfScalar(u8, plural.head, '(').?;
        const end = std.mem.lastIndexOfScalar(u8, plural.head, ')').?;
        assert(start < end);
        return trim(plural.head[start + 1 .. end]);
    }
};

/// The line `text`, as written without its sigil, or a text template, as two texts; null for
/// one that isn't two: with no plural or several, or one of other than two forms. Nor is one with a
/// variation, whose counter each text would have (§10.1.6), or with logic so deep that a
/// plural around it would be too deep.
pub fn plural_of(arena: Allocator, text: []const u8) Allocator.Error!?Plural {
    assert(text.len > 0);
    const source = try std.mem.concat(arena, u8, &.{ "|", text });
    // A text template may be longer than a line, by its sigil.
    if (source.len > limits.line_token_bytes_max) return null;
    var buffer: [limits.line_token_bytes_max]Piece = undefined;
    const scanned = line_text.scan(source, 0, @intCast(source.len), .prose, &buffer);
    // The story it is of imported.
    assert(scanned.@"error" == null);
    const pieces = scanned.pieces;
    const form = find(source, pieces) orelse return null;
    const head = pieces[form.head];
    const before = source[scanned.text_start .. head.start - 1];
    const after = source[pieces[form.close].end..scanned.text_end];
    const choices: [forms_count][]const Piece = .{
        pieces[form.head + 1 .. form.separator],
        pieces[form.separator + 1 .. form.close],
    };
    var plural: Plural = .{ .head = trim(source[head.start..head.end]), .forms = undefined };
    for (&plural.forms, choices) |*whole, choice| {
        const words = try choice_text(arena, source, choice);
        whole.* = try std.mem.concat(arena, u8, &.{ before, words, after });
        // An empty text is a file's header.
        if (whole.len == 0) return null;
    }
    return plural;
}

/// Where a line's plural stands among its pieces.
const Form = struct { head: u32, separator: u32 = 0, close: u32 = 0 };

fn find(source: []const u8, pieces: []const Piece) ?Form {
    var found: ?Form = null;
    var is_inside = false;
    var separators: u32 = 0;
    var depth: u32 = 0;
    for (pieces, 0..) |piece, index| {
        switch (piece.tag) {
            .text, .glue => {},
            .expression_head, .form_head => {
                const name = if (piece.tag == .form_head) name_of(source, piece) else "";
                if (is_variation(name)) return null;
                if (depth == 0 and std.mem.eql(u8, name, plural_name)) {
                    if (found != null) return null;
                    found = .{ .head = @intCast(index) };
                    is_inside = true;
                }
                depth += 1;
                if (!is_inside and depth == line_text.inline_depth_max) return null;
            },
            .choice_separator => if (is_inside and depth == 1) {
                separators += 1;
                found.?.separator = @intCast(index);
            },
            .close => {
                depth -= 1;
                if (is_inside and depth == 0) {
                    is_inside = false;
                    found.?.close = @intCast(index);
                }
            },
        }
    }
    assert(depth == 0 and !is_inside);
    return if (separators == forms_count - 1) found else null;
}

/// The built-in a form starts with, `@plural`, or "".
fn name_of(source: []const u8, piece: Piece) []const u8 {
    assert(piece.tag == .form_head);
    const code = trim(source[piece.start..piece.end]);
    if (code.len == 0 or code[0] != '@') return "";
    for (code[1..], 1..) |byte, end| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return code[0..end];
    }
    return code;
}

fn is_variation(name: []const u8) bool {
    const class = unit_builtins.classes.get(name) orelse return false;
    return class == .variation;
}

/// One choice's words, as they stand outside of a form: a `/` there needs no escape.
fn choice_text(
    arena: Allocator,
    source: []const u8,
    pieces: []const Piece,
) Allocator.Error![]const u8 {
    if (pieces.len == 0) return "";
    var text: std.ArrayList(u8) = .empty;
    var depth: u32 = 0;
    var index = pieces[0].start;
    // A head's piece starts after its brace.
    if (pieces[0].tag != .text) index -= 1;
    for (pieces) |piece| {
        if (piece.tag == .close) depth -= 1;
        if (piece.tag == .text and depth == 0) {
            assert(index == piece.start);
            try add_unescaped(arena, source[piece.start..piece.end], &text);
        } else {
            try text.appendSlice(arena, source[index..piece.end]);
        }
        index = piece.end;
        if (piece.tag == .expression_head or piece.tag == .form_head) depth += 1;
    }
    assert(depth == 0);
    return trim(text.items);
}

fn add_unescaped(
    arena: Allocator,
    written: []const u8,
    text: *std.ArrayList(u8),
) Allocator.Error!void {
    var index: u32 = 0;
    while (index < written.len) : (index += 1) {
        if (written[index] == '\\') {
            index += 1;
            assert(index < written.len);
            if (written[index] != '/') try text.append(arena, '\\');
        }
        try text.append(arena, written[index]);
    }
}

/// The line of `forms`, one for each of a language's, in a plural of `head`: what `plural_of`
/// took apart. All or none of them end in glue, which the line then has once.
pub fn join(
    arena: Allocator,
    head: []const u8,
    forms: []const line_heads.Line,
) Allocator.Error![]const u8 {
    assert(head.len > 0 and forms.len > 1);
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "{{{s}:", .{head});
    for (forms, 0..) |*form, index| {
        assert(form.is_glued() == forms[0].is_glued());
        try text.appendSlice(arena, if (index == 0) " " else " / ");
        try add_escaped(arena, form, &text);
    }
    try text.append(arena, '}');
    if (forms[0].is_glued()) {
        // A choice's own spaces don't print, and those before glue do.
        const is_spaced = for (forms) |*form| {
            if (std.mem.endsWith(u8, form.source, " \\")) break true;
        } else false;
        try text.appendSlice(arena, if (is_spaced) " \\" else "\\");
    }
    return text.items;
}

/// `form` without its glue, as it stands in a choice: a `/` of its own text is escaped there.
fn add_escaped(
    arena: Allocator,
    form: *const line_heads.Line,
    text: *std.ArrayList(u8),
) Allocator.Error!void {
    var depth: u32 = 0;
    // After the sigil.
    var index: u32 = 1;
    for (form.pieces) |piece| {
        if (piece.tag == .close) depth -= 1;
        if (piece.tag == .text and depth == 0) {
            while (index < piece.end) : (index += 1) {
                const byte = form.source[index];
                if (byte == '/') try text.append(arena, '\\');
                try text.append(arena, byte);
                if (byte != '\\') continue;
                index += 1;
                try text.append(arena, form.source[index]);
            }
        } else if (piece.tag != .glue) {
            try text.appendSlice(arena, form.source[index..piece.end]);
            index = piece.end;
        }
        if (piece.tag == .expression_head or piece.tag == .form_head) depth += 1;
    }
    assert(depth == 0 and index <= form.source.len);
}

fn trim(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " ");
}
