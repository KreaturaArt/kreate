//! A translation of a text template (spec §10.1.10): template text for the same struct, with
//! the language's plural forms, the source's `{@em: …}` and `{@style(…): …}`, and within the
//! template's LIMIT as the language's own item texts fill it. The forms and slots are checked
//! as the link checks a source template (text_template.zig).
//!
//! A template that is a plural in a catalog (catalog_text.zig) comes back as a text for each
//! form of the language. They become one template again here, line by line, as a form of a
//! template stands in one line.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const catalog_text = @import("catalog_text.zig");
const line_heads = @import("line_heads.zig");
const text_template = @import("text_template.zig");
const translated_text = @import("translated_text.zig");
const translation_units = @import("translation_units.zig");

const Given = translated_text.Given;
const Head = line_heads.Head;
const Languages = translated_text.Languages;
const Line = line_heads.Line;
const Linked = @import("story_linked.zig").Linked;
const Read = @import("story_data.zig").Read;
const Unit = translation_units.Unit;

pub const Checked = union(enum) {
    text: struct {
        /// The template in the language, its forms in one.
        text: []const u8,
        /// The values of the source's template that it leaves out, as written there, but no
        /// number: that is a fault.
        dropped: []const []const u8,
    },
    /// The rule it breaks.
    fault: []const u8,
};

/// Checks `given`, a translation of the text template `unit` of `linked`. `translated` has the
/// language's texts of data, and `overlays` its own data files, each at its place among the
/// story's; the source's stand for the others.
pub fn check(
    arena: Allocator,
    linked: *const Linked,
    languages: Languages,
    unit: *const Unit,
    given: *const Given,
    translated: *const text_template.Translated,
    overlays: []const ?Read,
) Allocator.Error!Checked {
    assert(unit.kind == .template and unit.forms.len == 1);
    assert(given.forms.len > 0);
    var checker: Checker = .{
        .arena = arena,
        .languages = languages,
        .unit = unit,
        .slots = .{
            .tree = &linked.tree,
            .documents = &linked.documents,
            .data_file = unit.data_file,
            .declaration = unit.slots_declaration,
        },
        .translated = translated,
        .overlays = overlays,
    };
    return checker.run(given) catch |failure| switch (failure) {
        error.OutOfMemory => error.OutOfMemory,
        error.Refused => .{ .fault = checker.fault },
    };
}

const Error = Allocator.Error || error{Refused};

/// A template's text, each of its lines scanned.
const Text = struct {
    lines: []const Line,
    /// Of all lines.
    heads: []const Head,
};

const Checker = struct {
    arena: Allocator,
    languages: Languages,
    unit: *const Unit,
    slots: text_template.Slots,
    translated: *const text_template.Translated,
    overlays: []const ?Read,
    fault: []const u8 = "",

    fn refuse(checker: *Checker, comptime format: []const u8, arguments: anytype) Error {
        checker.fault = try std.fmt.allocPrint(checker.arena, format, arguments);
        return error.Refused;
    }

    fn run(checker: *Checker, given: *const Given) Error!Checked {
        const written = checker.unit.forms[0];
        const has_forms = checker.languages.source.forms_count() == catalog_text.forms_count;
        const plural = if (has_forms) try catalog_text.plural_of(checker.arena, written) else null;
        const forms = try checker.arena.alloc(Text, given.forms.len);
        for (forms, given.forms) |*form, text| form.* = try checker.scan_text(text);
        const text = if (given.is_plural) text: {
            const found = plural orelse return checker.refuse("{s}", .{translated_text.no_plural});
            break :text try checker.join(&found, forms);
        } else given.forms[0];

        const whole = try checker.scan_text(text);
        const source = try checker.scan_text(written);
        if (try translated_text.fault_of_plurals(
            checker.arena,
            checker.languages.target,
            whole.heads,
        )) |fault| return checker.refuse("{s}", .{fault});
        var fault: text_template.Fault = .{};
        text_template.check(&checker.slots, &.{
            .language = checker.languages.target,
            .limit = checker.unit.length_max,
            .translated = checker.translated,
            .overlays = checker.overlays,
        }, text, &fault) catch return checker.refuse("{s}", .{fault.message()});
        try checker.check_marks(if (given.is_plural) &plural.? else null, &source, forms);
        return .{ .text = .{ .text = text, .dropped = try checker.dropped_of(&source, &whole) } };
    }

    /// The marks around words that each form keeps.
    fn check_marks(
        checker: *Checker,
        maybe_plural: ?*const catalog_text.Plural,
        source: *const Text,
        forms: []const Text,
    ) Error!void {
        var sources: [catalog_text.forms_count][]const Head = @splat(source.heads);
        if (maybe_plural) |plural| {
            for (&sources, &plural.forms) |*heads, form| {
                heads.* = (try checker.scan_text(form)).heads;
            }
        }
        for (forms) |*form| {
            const heads = form.heads;
            const fault = try translated_text.fault_of_marks(checker.arena, &sources, heads);
            if (fault) |found| return checker.refuse("{s}", .{found});
        }
    }

    fn scan_text(checker: *Checker, text: []const u8) Error!Text {
        const arena = checker.arena;
        if (text.len > limits.text_value_bytes_max) {
            return checker.refuse(translated_text.too_long, .{});
        }
        if (std.mem.trim(u8, text, " \n").len == 0) return checker.refuse("only spaces", .{});
        var lines: std.ArrayList(Line) = .empty;
        var heads: std.ArrayList(Head) = .empty;
        var spans: text_template.Lines = .{ .text = text };
        const line = try arena.create(text_template.Line);
        while (spans.next()) |span| {
            var fault: text_template.Fault = .{};
            line.scan(text, span, &fault) catch return checker.refuse("{s}", .{fault.message()});
            const source = try arena.dupe(u8, line.source[0 .. 1 + span.end - span.start]);
            const pieces = try arena.dupe(@TypeOf(line.pieces[0]), line.pieces);
            const own = try line_heads.heads_of(arena, source, pieces);
            try lines.append(arena, .{ .source = source, .pieces = pieces, .heads = own });
            try heads.appendSlice(arena, own);
        }
        assert(lines.items.len > 0);
        return .{ .lines = lines.items, .heads = heads.items };
    }

    /// The forms as one template: each line where they differ has the plural around it.
    fn join(
        checker: *Checker,
        plural: *const catalog_text.Plural,
        forms: []const Text,
    ) Error![]const u8 {
        assert(forms.len == checker.languages.target.forms_count());
        const arena = checker.arena;
        for (forms) |*form| {
            if (form.lines.len == forms[0].lines.len) continue;
            return checker.refuse("a line break in one form and not in another", .{});
        }
        var text: std.ArrayList(u8) = .empty;
        const own = try arena.alloc(Line, forms.len);
        for (forms[0].lines, 0..) |*first, index| {
            var is_same = true;
            for (own, forms) |*line, *form| {
                line.* = form.lines[index];
                is_same = is_same and std.mem.eql(u8, line.source, first.source);
            }
            if (index > 0) try text.append(arena, '\n');
            // After the sigil.
            const whole = if (is_same)
                first.source[1..]
            else
                try catalog_text.join(arena, plural.head, own);
            try text.appendSlice(arena, whole);
        }
        return text.items;
    }

    /// The source's values that print a slot that no value of the translation prints. A number
    /// is what the text tells the reader, so it has to be printed.
    fn dropped_of(
        checker: *Checker,
        source: *const Text,
        whole: *const Text,
    ) Error![]const []const u8 {
        const arena = checker.arena;
        var printed: std.ArrayList([]const u8) = .empty;
        for (whole.heads) |*head| {
            if (!head.is_form) try printed.append(arena, slot_of(head.code));
        }
        var dropped: std.ArrayList([]const u8) = .empty;
        for (source.heads) |*head| {
            if (head.is_form) continue;
            const slot = slot_of(head.code);
            const is_known = for (printed.items) |other| {
                if (std.mem.eql(u8, slot, other)) break true;
            } else false;
            if (is_known) continue;
            switch (checker.slots.tag_of(checker.slots.find(slot).?)) {
                .int, .float => return checker.refuse(translated_text.number_dropped, .{head.code}),
                else => {},
            }
            try dropped.append(arena, head.code);
            // Told once.
            try printed.append(arena, slot);
        }
        return dropped.items;
    }
};

/// The slot that a value prints: `summons` of `summons.name`, of
/// `@plural_of(draws, summons.plural)` and of `@field(grammar, summons, "accusative")`.
fn slot_of(code: []const u8) []const u8 {
    const path = if (std.mem.indexOfScalar(u8, code, ',')) |comma| code[comma + 1 ..] else code;
    const end = std.mem.indexOfAny(u8, path, ".,") orelse path.len;
    const slot = std.mem.trim(u8, path[0..end], " ");
    assert(slot.len > 0);
    return slot;
}
