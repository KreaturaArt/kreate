//! A translation of one text of a story, checked as far as its words go (spec §10.1.6): the
//! same variations, the pauses and styles kept, the language's plural forms, the glue and the
//! length. What its code names and reads, the link says of the story with the translation in
//! it (translated_story.zig).
//!
//! A line that is a plural in a catalog (catalog_text.zig) comes back as a text for each form
//! of the language. They become one line again here, with the `{@plural(n): … / …}` around
//! them.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const Allocator = std.mem.Allocator;
const core = @import("core");
const catalog_text = @import("catalog_text.zig");
const line_heads = @import("line_heads.zig");
const line_text = @import("line_text.zig");
const translation_units = @import("translation_units.zig");

const Head = line_heads.Head;
const Language = core.Language;
const Line = line_heads.Line;
const Unit = translation_units.Unit;

pub const Given = struct {
    /// The text, or each of the language's forms, in CLDR's order. None is empty.
    forms: []const []const u8,
    /// Whether it translates a text with a plural.
    is_plural: bool,
};

pub const Checked = union(enum) {
    /// A line's text as it would stand in the story; for data, null: its forms are its texts.
    line: ?[]const u8,
    /// The rule it breaks.
    fault: []const u8,
};

pub const Languages = struct { source: Language, target: Language };

/// Checks `given`, a translation of `unit`, which is no text template: translated_template.zig
/// has those.
pub fn check(
    arena: Allocator,
    languages: Languages,
    unit: *const Unit,
    given: *const Given,
) Allocator.Error!Checked {
    assert(given.forms.len > 0);
    for (given.forms) |form| assert(form.len > 0);
    var checker: Checker = .{ .arena = arena, .languages = languages, .unit = unit };
    const line = switch (unit.kind) {
        .data, .plural => checker.check_data(given),
        .template => unreachable,
        .text, .title, .name, .tag => checker.check_line(given),
    } catch |failure| return switch (failure) {
        error.OutOfMemory => error.OutOfMemory,
        error.Refused => .{ .fault = checker.fault },
    };
    return .{ .line = line };
}

/// What an item's name or a text of data may not be: a value of a story holds no more.
pub const too_long = std.fmt.comptimePrint("more than {d} bytes", .{limits.text_value_bytes_max});

/// Of a translation without a number that the text prints, by its code (spec §10.1.6.4).
pub const number_dropped = "'{{{s}}}' isn't in the translation, and a number can't be left out";

/// Of a translation that gives the forms of a plural.
pub const no_plural = "the story's text is no plural any more: export the catalog again";

/// Why `text` can't be an item's name, or null.
pub fn fault_of_item(text: []const u8) ?[]const u8 {
    assert(text.len > 0);
    if (text.len > limits.text_value_bytes_max) return too_long;
    return if (has_control(text, "")) "a name is one line, without control characters" else null;
}

const Error = Allocator.Error || error{Refused};

const Checker = struct {
    arena: Allocator,
    languages: Languages,
    unit: *const Unit,
    fault: []const u8 = "",

    fn refuse(checker: *Checker, comptime format: []const u8, arguments: anytype) Error {
        checker.fault = try std.fmt.allocPrint(checker.arena, format, arguments);
        return error.Refused;
    }

    /// Data's texts are literal.
    fn check_data(checker: *Checker, given: *const Given) Error!?[]const u8 {
        const is_plural = checker.unit.kind == .plural;
        assert(is_plural or checker.unit.forms.len == 1);
        if (is_plural != given.is_plural) return checker.refuse_plural(is_plural);
        for (given.forms) |form| {
            if (has_control(form, "\n\t")) return checker.refuse("a control character", .{});
            if (form.len > limits.text_value_bytes_max) return checker.refuse(too_long, .{});
            const length = std.unicode.utf8CountCodepoints(form) catch unreachable;
            try checker.check_length(@intCast(length));
        }
        return null;
    }

    fn refuse_plural(checker: *Checker, is_plural: bool) Error {
        const text = if (is_plural)
            "the story's text is a plural now: export the catalog again"
        else
            no_plural;
        return checker.refuse("{s}", .{text});
    }

    fn check_length(checker: *Checker, length: u32) Error!void {
        const length_max = checker.unit.length_max;
        if (length_max == 0 or length <= length_max) return;
        return checker.refuse("{d} characters: the text may have {d}", .{ length, length_max });
    }

    fn check_line(checker: *Checker, given: *const Given) Error!?[]const u8 {
        const written = checker.unit.forms[0];
        const plural = if (checker.languages.source.forms_count() == catalog_text.forms_count)
            try catalog_text.plural_of(checker.arena, written)
        else
            null;
        const source = try checker.scan(written);
        const text = if (given.is_plural) text: {
            const found = plural orelse return checker.refuse_plural(false);
            break :text try checker.join(&found, given.forms);
        } else given.forms[0];
        const line = try checker.scan(text);
        try checker.check_glue(&source, &line);
        try checker.check_variations(&source, &line);
        try checker.check_plurals(&line);
        const sources: []const Line = if (plural) |*found| sources: {
            const lines = try checker.arena.alloc(Line, found.forms.len);
            for (lines, &found.forms) |*own, form| own.* = try checker.scan(form);
            break :sources lines;
        } else &.{source};
        if (given.is_plural) {
            for (given.forms) |form| {
                try checker.check_placeholders(sources, &try checker.scan(form));
            }
        } else {
            try checker.check_placeholders(sources, &line);
        }
        try checker.check_length(line.length());
        return std.mem.trim(u8, text, " ");
    }

    fn scan(checker: *Checker, text: []const u8) Error!Line {
        const kind: line_text.Kind = if (checker.unit.kind == .tag) .tag else .prose;
        return switch (try line_heads.scan(checker.arena, text, kind)) {
            .line => |line| line,
            .fault => |fault| checker.refuse("{s}", .{fault}),
        };
    }

    /// The forms as one line. A language with one form needs no plural.
    fn join(
        checker: *Checker,
        plural: *const catalog_text.Plural,
        forms: []const []const u8,
    ) Error![]const u8 {
        assert(forms.len == checker.languages.target.forms_count());
        if (forms.len == 1) return forms[0];
        const lines = try checker.arena.alloc(Line, forms.len);
        for (lines, forms) |*line, form| {
            line.* = try checker.scan(form);
            if (line.is_glued() == lines[0].is_glued()) continue;
            return checker.refuse("glue ('\\' at the end) in one form and not in another", .{});
        }
        return catalog_text.join(checker.arena, plural.head, lines);
    }

    fn check_glue(checker: *Checker, source: *const Line, line: *const Line) Error!void {
        if (source.is_glued() == line.is_glued()) return;
        const text = if (source.is_glued())
            "the text ends in glue, '\\', and its translation doesn't"
        else
            "the translation ends in glue, '\\', and the text doesn't";
        return checker.refuse("{s}", .{text});
    }

    /// Every language counts with the same counters: so each variation is there once, with as
    /// many choices.
    fn check_variations(checker: *Checker, source: *const Line, line: *const Line) Error!void {
        const is_taken = try checker.arena.alloc(bool, line.heads.len);
        @memset(is_taken, false);
        for (source.heads) |*head| {
            if (!head.is_variation()) continue;
            var choices: ?u32 = null;
            for (line.heads, is_taken) |*own, *taken| {
                if (taken.* or !std.mem.eql(u8, own.code, head.code)) continue;
                if (choices == null) choices = own.choices;
                if (own.choices != head.choices) continue;
                taken.* = true;
                break;
            } else {
                const found = choices orelse {
                    return checker.refuse("the variation '{f}' is missing", .{head.*});
                };
                return checker.refuse("'{f}' has {d} choice{s}, and the text's {d}", .{
                    head.*, found, if (found == 1) "" else "s", head.choices,
                });
            }
        }
        for (line.heads, is_taken) |*own, taken| {
            if (!own.is_variation() or taken) continue;
            return checker.refuse("the text has no such variation: '{f}'", .{own.*});
        }
    }

    fn check_plurals(checker: *Checker, line: *const Line) Error!void {
        const target = checker.languages.target;
        const fault = try fault_of_plurals(checker.arena, target, line.heads) orelse return;
        return checker.refuse("{s}", .{fault});
    }

    /// `sources` are the text's lines: one that is a plural in a catalog is two.
    fn check_placeholders(
        checker: *Checker,
        sources: []const Line,
        line: *const Line,
    ) Error!void {
        const heads = try checker.arena.alloc([]const Head, sources.len);
        for (heads, sources) |*own, *source| own.* = source.heads;
        const fault = try fault_of_marks(checker.arena, heads, line.heads) orelse return;
        return checker.refuse("{s}", .{fault});
    }
};

/// The plural among `heads` that hasn't the forms of `target`, told, or null.
pub fn fault_of_plurals(
    arena: Allocator,
    target: Language,
    heads: []const Head,
) Allocator.Error!?[]const u8 {
    for (heads) |*head| {
        if (!head.is_plural() or head.choices == target.forms_count()) continue;
        var names: std.Io.Writer.Allocating = .init(arena);
        write_categories(target, &names.writer) catch return error.OutOfMemory;
        const format = "'{f}' has {d} form{s}, and the language has {d}: {s}";
        return try std.fmt.allocPrint(arena, format, .{
            head.*,
            head.choices,
            if (head.choices == 1) "" else "s",
            target.forms_count(),
            names.written(),
        });
    }
    return null;
}

/// Whether `heads` lack a pause or a style that each of `sources` has whatever it shows, or
/// have one that none has: told, or null.
pub fn fault_of_marks(
    arena: Allocator,
    sources: []const []const Head,
    heads: []const Head,
) Allocator.Error!?[]const u8 {
    assert(sources.len > 0);
    for (sources[0]) |*head| {
        if (!head.is_placeholder() or head.is_in_choice) continue;
        const is_in_all = for (sources[1..]) |other| {
            if (!has(other, head)) break false;
        } else true;
        if (!is_in_all or has(heads, head)) continue;
        return try std.fmt.allocPrint(arena, "'{f}' is missing", .{head.*});
    }
    for (heads) |*own| {
        if (!own.is_placeholder()) continue;
        const is_known = for (sources) |source| {
            if (has(source, own)) break true;
        } else false;
        if (!is_known) return try std.fmt.allocPrint(arena, "the text has no '{f}'", .{own.*});
    }
    return null;
}

fn has(heads: []const Head, wanted: *const Head) bool {
    for (heads) |*head| {
        if (head.is_form == wanted.is_form and std.mem.eql(u8, head.code, wanted.code)) return true;
    }
    return false;
}

/// `one, few, many, other`.
pub fn write_categories(language: Language, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    var categories = language.categories().iterator();
    var written: u32 = 0;
    while (categories.next()) |category| : (written += 1) {
        if (written > 0) try writer.writeAll(", ");
        try writer.writeAll(@tagName(category));
    }
    assert(written == language.forms_count());
}

fn has_control(text: []const u8, allowed: []const u8) bool {
    for (text) |byte| {
        const is_control = byte < ' ' or byte == 0x7f;
        if (is_control and std.mem.indexOfScalar(u8, allowed, byte) == null) return true;
    }
    return false;
}
