//! A catalog's texts for a format that has one text where PO has a plural's forms (spec
//! §10.3.1), in ICU MessageFormat (icu_plural.zig): how an entry's are written, and what those
//! of a file that comes back are.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const icu_plural = @import("icu_plural.zig");
const po = @import("po.zig");

const Category = core.languages.Category;
const Form = icu_plural.Form;
const Language = core.languages.Language;

const forms_max = std.meta.fieldNames(Category).len;

/// The text to translate, in the language `language` of the story; `number` is what it counts.
pub fn source_text(
    arena: Allocator,
    source: *const po.Source,
    number: []const u8,
    language: Language,
) Allocator.Error![]const u8 {
    const plural = source.plural orelse return source.text;
    var categories = language.categories().iterator();
    const first = categories.next().?;
    var forms = [_]Form{
        .{ .category = first, .text = source.text },
        .{ .category = .other, .text = plural },
    };
    // A language with one form has the same text twice.
    return text_of(arena, number, if (first == .other) forms[1..] else &forms);
}

/// The translation of `entry` into `language`, "" when it has none.
pub fn translation_text(
    arena: Allocator,
    entry: *const po.Entry,
    language: Language,
) Allocator.Error![]const u8 {
    if (entry.source.plural == null) return entry.forms[0];
    assert(entry.forms.len == language.forms_count());
    for (entry.forms) |form| {
        if (form.len > 0) break;
    } else return "";
    var forms: [forms_max]Form = undefined;
    var categories = language.categories().iterator();
    for (forms[0..entry.forms.len], entry.forms) |*form, text| {
        form.* = .{ .category = categories.next().?, .text = text };
    }
    return text_of(arena, entry.details.number, forms[0..entry.forms.len]);
}

fn text_of(arena: Allocator, number: []const u8, forms: []const Form) Allocator.Error![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    icu_plural.write(number, forms, &text.writer) catch return error.OutOfMemory;
    return text.written();
}

/// The two texts of an entry, as a file has them.
pub const Given = struct {
    context: []const u8,
    source: []const u8,
    translation: []const u8,
};

pub const Texts = union(enum) {
    good: struct { source: po.Source, forms: []const []const u8 },
    /// Why they are none.
    fault: []const u8,
};

/// What an entry of `given` has for `language`: a plural has each of its forms, "" for one that
/// is missing.
pub fn read(
    arena: Allocator,
    given: *const Given,
    language: Language,
) Allocator.Error!Texts {
    const source_forms = switch (try icu_plural.read(arena, given.source)) {
        .none => return .{ .good = .{
            .source = .{ .context = given.context, .text = given.source },
            .forms = try arena.dupe([]const u8, &.{given.translation}),
        } },
        .fault => |fault| {
            return .{ .fault = try std.fmt.allocPrint(arena, "its source: {s}", .{fault}) };
        },
        .plural => |forms| forms,
    };
    const other = source_forms.get(.other).?;
    const first = for (source_forms.values) |maybe_text| {
        if (maybe_text) |text| break text;
    } else unreachable;
    const forms = try arena.alloc([]const u8, language.forms_count());
    @memset(forms, "");
    if (given.translation.len > 0) {
        if (try read_forms(arena, given.translation, language, forms)) |fault| {
            return .{ .fault = fault };
        }
    }
    return .{ .good = .{
        .source = .{ .context = given.context, .text = first, .plural = other },
        .forms = forms,
    } };
}

/// Fills `forms`, those of `language`, from the plural `text`; what is wrong with it, or null.
fn read_forms(
    arena: Allocator,
    text: []const u8,
    language: Language,
    forms: [][]const u8,
) Allocator.Error!?[]const u8 {
    assert(forms.len == language.forms_count());
    const given = switch (try icu_plural.read(arena, text)) {
        .none => return "the text is a plural: write '{n, plural, …}' with each of the " ++
            "language's forms",
        .fault => |fault| return fault,
        .plural => |found| found,
    };
    var index: u32 = 0;
    for (std.enums.values(Category)) |category| {
        const own = language.categories().contains(category);
        const form = given.get(category);
        if (!own and form != null) {
            return try std.fmt.allocPrint(arena, "the language has no form '{t}'", .{category});
        }
        if (!own) continue;
        forms[index] = form orelse "";
        index += 1;
    }
    assert(index == forms.len);
    return null;
}
