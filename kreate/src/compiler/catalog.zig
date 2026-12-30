//! The catalogs of a story (spec §10.3): `l10n/story.pot`, every text of it to translate, and
//! a language's catalog as `kreate export` hands it out, which is the story as it is with the
//! translations that `l10n/CODE.po` has.
//!
//! An entry's context is its line ID, so a translation stays with its line whatever becomes of
//! the text. The entry of a language's catalog keeps the text it was translated from: when
//! that is no longer the story's, nor one that `kreate lines --minor` says still counts, the
//! translation is fuzzy, and stands with the text it was made from. An entry of language data
//! (grammar_units.zig) has its path in the data for its context, and is fuzzy when any value of
//! its source entry changed.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const languages = @import("core").languages;
const catalog_comments = @import("catalog_comments.zig");
const catalog_text = @import("catalog_text.zig");
const grammar_units = @import("grammar_units.zig");
const line_lock = @import("line_lock.zig");
const po = @import("po.zig");
const printed_items = @import("printed_items.zig");
const translation_units = @import("translation_units.zig");

const Entry = po.Entry;
const Language = languages.Language;
const Line = line_lock.Line;
const Unit = translation_units.Unit;
const Units = translation_units.Units;

/// The template's file, beside the lock file.
pub const template_path = "l10n/story.pot";

/// A language that the story is translated to.
pub const Target = struct {
    /// Its name in the manifest: `de_AT`.
    code: []const u8,
    language: Language,

    /// Its catalog's file.
    pub fn path(target: *const Target, arena: Allocator) Allocator.Error![]const u8 {
        assert(target.code.len > 0);
        return std.fmt.allocPrint(arena, "l10n/{s}.po", .{target.code});
    }
};

/// All of a story that is to translate.
pub const Texts = struct {
    units: *const Units,
    /// Each unit's line in the lock file.
    lines: []const *const Line,
    /// The items that a line may print.
    items: []const printed_items.Item,
    /// The values of data that a language has its own of.
    grammar: grammar_units.Units = .{},

    /// How many entries they have in a catalog, its header aside.
    pub fn count(texts: *const Texts) u32 {
        assert(texts.lines.len == texts.units.list.len);
        return texts.grammar_start() + @as(u32, @intCast(texts.grammar.list.len));
    }

    /// The place of the first value of language data among the entries: the units come first,
    /// then the items.
    pub fn grammar_start(texts: *const Texts) u32 {
        return @intCast(texts.units.list.len + texts.items.len);
    }

    /// The value of language data at `place`, or null for another text.
    pub fn grammar_at(texts: *const Texts, place: u32) ?*const grammar_units.Unit {
        assert(place < texts.count());
        const start = texts.grammar_start();
        return if (place < start) null else &texts.grammar.list[place - start];
    }

    /// What a translation of the text at `place` is held to. Null for an item, which is another
    /// one without its name.
    pub fn version_at(texts: *const Texts, place: u32) ?Version {
        if (place < texts.lines.len) {
            const line = texts.lines[place];
            assert(line.state == .ok);
            return .{ .fingerprint = line.fingerprint, .older = line.older };
        }
        const unit = texts.grammar_at(place) orelse return null;
        return .{ .fingerprint = texts.grammar.fingerprint_of(unit) };
    }

    /// The language they are written in.
    pub fn source_code(texts: *const Texts) []const u8 {
        return source_code_of(texts.units.linked.languages);
    }
};

/// The text that a translation was made from, as the lock file keeps it.
pub const Version = struct {
    fingerprint: u32,
    /// Those of older ones whose translations still count.
    older: []const u32 = &.{},

    /// Whether a text of `fingerprint` is this one, or an older one that still counts.
    pub fn is_current(version: *const Version, fingerprint: ?u32) bool {
        const own = fingerprint orelse return false;
        if (own == version.fingerprint) return true;
        return std.mem.indexOfScalar(u32, version.older, own) != null;
    }
};

/// The entries of `story.pot`: its header, and one for each of `texts`.
pub fn template(arena: Allocator, texts: *const Texts) Allocator.Error![]Entry {
    const units = texts.units;
    const entries = try arena.alloc(Entry, texts.count() + 1);
    entries[0] = try header_of(arena, units.linked.languages, null);
    const entries_of_items = entries[1 + units.list.len ..];
    for (entries[1..][0..units.list.len], units.list, texts.lines) |*entry, *unit, line| {
        assert(line.state == .ok and line.fingerprint == unit.fingerprint);
        entry.* = try entry_of(arena, units, unit, line);
    }
    for (entries_of_items[0..texts.items.len], texts.items) |*entry, *item| {
        entry.* = try entry_of_item(arena, texts, item);
    }
    for (entries[1 + texts.grammar_start() ..], texts.grammar.list) |*entry, *unit| {
        entry.* = try entry_of_grammar(arena, texts, unit);
    }
    return entries;
}

/// A file's first entry, whose translation is its fields.
fn header_of(
    arena: Allocator,
    codes: []const languages.Code,
    maybe_target: ?*const Target,
) Allocator.Error!Entry {
    var fields: std.Io.Writer.Allocating = .init(arena);
    const source = source_code_of(codes);
    write_fields(&fields.writer, source, maybe_target) catch return error.OutOfMemory;
    const forms = try arena.alloc([]const u8, 1);
    forms[0] = fields.written();
    var extracted: std.ArrayList([]const u8) = .empty;
    if (maybe_target) |target| {
        var own = target.language.categories().iterator();
        var index: u32 = 0;
        while (own.next()) |category| : (index += 1) {
            const text = "msgstr[{d}] is the form of CLDR's '{t}'";
            try extracted.append(arena, try std.fmt.allocPrint(arena, text, .{ index, category }));
        }
    } else {
        const text = "The story's texts, written by `kreate lines`: never edit them.";
        try extracted.append(arena, text);
    }
    return .{ .extracted = extracted.items, .source = .{ .text = "" }, .forms = forms };
}

/// A story that names no language is English.
fn source_code_of(codes: []const languages.Code) []const u8 {
    return if (codes.len == 0) "en" else codes[0].text();
}

fn write_fields(
    writer: *std.Io.Writer,
    source: []const u8,
    maybe_target: ?*const Target,
) std.Io.Writer.Error!void {
    assert(source.len > 0);
    try writer.print("Language: {s}\n", .{if (maybe_target) |target| target.code else ""});
    try writer.writeAll(
        \\MIME-Version: 1.0
        \\Content-Type: text/plain; charset=UTF-8
        \\Content-Transfer-Encoding: 8bit
        \\
    );
    if (maybe_target) |target| {
        try writer.writeAll("Plural-Forms: ");
        try target.language.write_plural_forms(writer);
        try writer.writeByte('\n');
    }
    // The field Poedit reads and writes.
    try writer.print("X-Source-Language: {s}\n", .{source});
}

/// The entry of `unit`, not translated.
fn entry_of(
    arena: Allocator,
    units: *const Units,
    unit: *const Unit,
    line: *const Line,
) Allocator.Error!Entry {
    assert(unit.forms.len > 0);
    const plural = switch (unit.kind) {
        // Literal text.
        .data, .plural => null,
        .text, .title, .name, .tag, .template => if (units.linked.source_language().forms_count() ==
            catalog_text.forms_count)
            try catalog_text.plural_of(arena, unit.forms[0])
        else
            null,
    };
    const context = try arena.dupe(u8, line.id.text());
    const source: po.Source = if (plural) |found|
        .{ .context = context, .text = found.forms[0], .plural = found.forms[1] }
    else if (unit.kind == .plural)
        .{ .context = context, .text = unit.forms[0], .plural = unit.forms[unit.forms.len - 1] }
    else
        .{ .context = context, .text = unit.forms[0] };
    const references = try arena.alloc([]const u8, 1);
    references[0] = units.linked.files[unit.at.file].path;
    return .{
        .extracted = try catalog_comments.of(arena, units, unit, if (plural) |*it| it else null),
        .references = references,
        .source = source,
        .details = .{
            .number = if (plural) |*found| found.number() else "",
            .length_max = unit.length_max,
            .has_code = switch (unit.kind) {
                .data, .plural => false,
                .text, .title, .name, .tag, .template => true,
            },
            .limits_values = unit.kind == .template,
        },
        // As gettext writes a template's.
        .forms = try empty_forms(arena, if (source.plural == null) 1 else 2),
    };
}

/// The entry of an item: its text is its identifier, which it prints in the source language.
fn entry_of_item(
    arena: Allocator,
    texts: *const Texts,
    item: *const printed_items.Item,
) Allocator.Error!Entry {
    const linked = texts.units.linked;
    const declaration = linked.tree.declarations[item.declaration];
    assert(declaration.kind == .item);
    const references = try arena.alloc([]const u8, 1);
    references[0] = linked.files[declaration.file].path;
    return .{
        .extracted = try catalog_comments.of_item(arena, texts.units, texts.lines, item),
        .references = references,
        .source = .{ .context = item.path, .text = linked.tree.strings.get(declaration.name) },
        .forms = try empty_forms(arena, 1),
    };
}

/// The entry of a value of language data, whose text is the story's own value.
fn entry_of_grammar(
    arena: Allocator,
    texts: *const Texts,
    unit: *const grammar_units.Unit,
) Allocator.Error!Entry {
    assert(unit.text.len > 0);
    const source = &texts.grammar.entries[unit.entry];
    const references = try arena.alloc([]const u8, 1);
    references[0] = texts.units.linked.files[source.at.file].path;
    return .{
        .extracted = try catalog_comments.of_grammar(arena, source, unit),
        .references = references,
        .source = .{ .context = unit.context, .text = unit.text },
        .forms = try empty_forms(arena, 1),
    };
}

fn empty_forms(arena: Allocator, count: u32) Allocator.Error![][]const u8 {
    assert(count > 0);
    const forms = try arena.alloc([]const u8, count);
    @memset(forms, "");
    return forms;
}

/// How far a language's catalog is.
pub const Counts = struct { texts: u32 = 0, empty: u32 = 0, fuzzy: u32 = 0 };

pub const Catalog = struct {
    entries: []const Entry,
    counts: Counts,
};

/// The catalog of `target`: an entry for each of `texts`, with the translations of `before`,
/// the entries of the language's own file. A line that isn't the story's any more has none.
pub fn merge(
    arena: Allocator,
    texts: *const Texts,
    target: *const Target,
    before: []const Entry,
) Allocator.Error!Catalog {
    var translations: std.StringHashMapUnmanaged(*const Entry) = .empty;
    var maybe_header: ?*const Entry = null;
    for (before) |*entry| {
        if (entry.is_header()) {
            maybe_header = entry;
        } else if (entry.source.context) |context| {
            try translations.put(arena, context, entry);
        }
    }
    const merged = try template(arena, texts);
    merged[0] = try header(arena, texts, target, maybe_header);
    var counts: Counts = .{ .texts = texts.count() };
    for (merged[1..], 0..) |*entry, index| {
        const forms_count = if (entry.source.plural == null) 1 else target.language.forms_count();
        entry.forms = try empty_forms(arena, forms_count);
        if (translations.get(entry.source.context.?)) |translation| {
            try translate(arena, entry, texts.version_at(@intCast(index)), translation);
        }
        counts.empty += @intFromBool(!entry.is_translated());
        counts.fuzzy += @intFromBool(entry.is_translated() and entry.is_fuzzy());
    }
    return .{ .entries = merged, .counts = counts };
}

/// The first entry of `target`'s catalog, with what a translator added to `maybe_before`.
pub fn header(
    arena: Allocator,
    texts: *const Texts,
    target: *const Target,
    maybe_before: ?*const Entry,
) Allocator.Error!Entry {
    var entry = try header_of(arena, texts.units.linked.languages, target);
    if (maybe_before) |before| try keep_header(arena, &entry, before);
    assert(entry.is_header());
    return entry;
}

/// Gives `entry`, a header, the comments of `before`, a translator's, and the fields that kreate
/// doesn't write: who translated it, and when.
fn keep_header(arena: Allocator, entry: *Entry, before: *const Entry) Allocator.Error!void {
    assert(entry.is_header() and before.is_header());
    var fields: std.ArrayList(u8) = .empty;
    try fields.appendSlice(arena, entry.forms[0]);
    var lines = std.mem.tokenizeScalar(u8, before.forms[0], '\n');
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        if (po.header_field(entry.forms[0], line[0..colon]) != null) continue;
        try fields.appendSlice(arena, line);
        try fields.append(arena, '\n');
    }
    const forms = try arena.alloc([]const u8, 1);
    forms[0] = fields.items;
    entry.forms = forms;
    entry.comments = before.comments;
}

/// Gives `entry`, of a text of `version`, or an item's, the translation `before` has.
fn translate(
    arena: Allocator,
    entry: *Entry,
    version: ?Version,
    before: *const Entry,
) Allocator.Error!void {
    entry.comments = before.comments;
    const has_text = for (before.forms) |form| {
        if (form.len > 0) break true;
    } else false;
    if (!has_text) return;
    const has_forms = fits(entry, before);
    if (has_forms) {
        entry.forms = before.forms;
    } else {
        // A text that has a plural now, or had one: each form is to be written from the last,
        // the one for most numbers.
        const forms = try empty_forms(arena, @intCast(entry.forms.len));
        @memset(forms, before.forms[before.forms.len - 1]);
        entry.forms = forms;
    }
    if (has_forms and !before.is_fuzzy() and still_counts(version, before)) return;
    const flags = try arena.alloc([]const u8, 1);
    flags[0] = po.fuzzy;
    entry.flags = flags;
    entry.previous = if (before.is_fuzzy() and before.previous != null) before.previous else .{
        .text = before.source.text,
        .plural = before.source.plural,
    };
}

/// Whether `translation` has the forms that `entry`, a language's, is to have.
fn fits(entry: *const Entry, translation: *const Entry) bool {
    return (entry.source.plural == null) == (translation.source.plural == null) and
        entry.forms.len == translation.forms.len;
}

/// Whether `translation`, of a text of `maybe_version` or of an item, needs no other: the
/// language's own catalog has it whole, of a text that still counts.
pub fn is_done(maybe_version: ?Version, translation: *const Entry) bool {
    return !translation.is_fuzzy() and translation.is_translated() and
        still_counts(maybe_version, translation);
}

/// Whether the text `translation` was made from is that of `maybe_version`, or an older one
/// that needs no new translation.
fn still_counts(maybe_version: ?Version, translation: *const Entry) bool {
    const version = maybe_version orelse return true;
    return version.is_current(fingerprint_of(translation));
}

/// Whether the text of `entry` doesn't say by itself what its translation was made from: a
/// plural's two texts aren't all of it, and a value of language data is one of its entry's.
pub fn needs_fingerprint(entry: *const Entry) bool {
    if (entry.source.plural != null) return true;
    return grammar_units.is_context(entry.source.context orelse return false);
}

/// The fingerprint of the text that `entry` translates, or null for one that lost it.
pub fn fingerprint_of(entry: *const Entry) ?u32 {
    if (!needs_fingerprint(entry)) return line_lock.fingerprint_of(&.{entry.source.text});
    const key = catalog_comments.fingerprint_key;
    for (entry.extracted) |comment| {
        if (!std.mem.startsWith(u8, comment, key)) continue;
        return std.fmt.parseInt(u32, comment[key.len..], 16) catch null;
    }
    return null;
}
