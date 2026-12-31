//! A translation that comes back (spec §10.1.6, §10.3): `read` checks each entry of a file
//! against the story's text it translates, and `merge` puts the good ones into the language's
//! own catalog, `l10n/CODE.po`. An entry that breaks a rule is told by its line, and the
//! catalog keeps what it had.
//!
//! The catalog keeps no more of an entry than a translation needs: its line ID, the text it
//! was made from, its forms and the translator's comments. What the story says of a line
//! stands in `story.pot` and in an export, and would be out of date here.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const catalog = @import("catalog.zig");
const catalog_comments = @import("catalog_comments.zig");
const grammar_catalog = @import("grammar_catalog.zig");
const grammar_units = @import("grammar_units.zig");
const line_lock = @import("line_lock.zig");
const language_overlays = @import("language_overlays.zig");
const po = @import("po.zig");
const po_plurals = @import("po_plurals.zig");
const story_files = @import("story_files.zig");
const text_template = @import("text_template.zig");
const translated_story = @import("translated_story.zig");
const translated_template = @import("translated_template.zig");
const translated_text = @import("translated_text.zig");
const translation_units = @import("translation_units.zig");

const Entry = po.Entry;
const none = translation_units.none;

/// What a file is checked against.
pub const Story = struct {
    /// The files its units were linked from.
    files: []const story_files.File,
    texts: *const catalog.Texts,
    lock: *const line_lock.Lock,
    target: *const catalog.Target,
    /// The language's data, for the texts' values of it: null when they have none, or when they
    /// aren't checked, in the language's own catalog, whose files are.
    data: ?*const grammar_catalog.Data = null,
    /// The language's data files, which its text templates may read (§3.6.11).
    overlays: []const language_overlays.Overlay = &.{},
};

/// Something to say of an entry.
pub const Remark = struct {
    /// Its line in the file, from 1.
    line: u32,
    /// Its line ID, or "" for the file.
    context: []const u8,
    message: []const u8,

    fn less(_: void, left: Remark, right: Remark) bool {
        return left.line < right.line;
    }
};

/// A good translation of a text.
pub const Translation = struct {
    entry: *const Entry,
    /// In CLDR's order.
    forms: []const []const u8,
    /// A line's, as it stands in a script, or a text template's: a plural's forms in one. Null
    /// for literal data's and items'.
    line: ?[]const u8 = null,
    /// The text's that it was made from, or null when the file doesn't say.
    fingerprint: ?u32,
    is_stale: bool,
};

pub const Reading = struct {
    /// The file's first entry, if that is its header.
    header: ?*const Entry = null,
    /// Whether the header says that the file isn't one of the language's to read: the one
    /// fault tells why.
    is_other: bool = false,
    /// Whether the file has the translator's comments.
    has_comments: bool = true,
    /// Of each of the story's texts, by its place (`catalog.Texts`), or null.
    translations: []const ?Translation = &.{},
    /// The rules that entries break, and what is worth a look; both by line.
    faults: []const Remark = &.{},
    notes: []const Remark = &.{},
    /// How many entries are fuzzy, which says that they aren't done, and of lines that are
    /// gone from the story.
    fuzzy: u32 = 0,
    gone: u32 = 0,
    /// The entries of lines that the story has and that need a new translation: fuzzy ones,
    /// and those of a text that changed since.
    outdated: []const Remark = &.{},
};

/// A file that came back, as the reader of its format gives it.
pub const Returned = struct {
    entries: []const Entry,
    /// The entries that are none, by line: they aren't among the others.
    faults: []const Remark = &.{},
    /// Whether it has a place for the translator's comments: one without it says nothing of
    /// those that the catalog has.
    has_comments: bool = true,
};

pub const Options = struct {
    /// Whether the file is the language's own catalog, as CI checks it: a story that changed
    /// leaves lines in it that are gone, or whose old translation no longer fits. That is for
    /// the next export to say, and no fault of the change.
    is_own: bool = false,
};

/// Checks the entries of `returned` against `story`. It links in memory of `gpa`.
pub fn read(
    gpa: Allocator,
    arena: Allocator,
    story: *const Story,
    returned: *const Returned,
    options: Options,
) Allocator.Error!Reading {
    const entries = returned.entries;
    var reader: Reader = .{
        .arena = arena,
        .story = story,
        .is_own = options.is_own,
        .templates = (try catalog.template(arena, story.texts))[1..],
        .translations = try arena.alloc(?Translation, story.texts.count()),
        .order = po_plurals.own_order(story.target.language),
    };
    @memset(reader.translations, null);
    reader.reading.has_comments = returned.has_comments;
    try reader.faults.appendSlice(arena, returned.faults);
    for (entries) |*entry| {
        if (entry.is_header()) reader.reading.header = entry;
    }
    if (try reader.read_header(entries)) {
        for (entries) |*entry| if (!entry.is_header()) try reader.read_entry(entry);
        const overlays = try reader.check_grammar(gpa);
        try reader.check_text_templates(overlays);
        try reader.check_lines(gpa);
    } else {
        reader.reading.is_other = true;
    }
    std.mem.sort(Remark, reader.faults.items, {}, Remark.less);
    std.mem.sort(Remark, reader.notes.items, {}, Remark.less);
    reader.reading.translations = reader.translations;
    reader.reading.faults = reader.faults.items;
    reader.reading.notes = reader.notes.items;
    // In the file's order.
    reader.reading.outdated = reader.outdated.items;
    return reader.reading;
}

const Reader = struct {
    arena: Allocator,
    story: *const Story,
    is_own: bool,
    /// The story's texts as an export has them.
    templates: []const Entry,
    translations: []?Translation,
    /// Where the file has each of the language's forms.
    order: po_plurals.Order,
    /// Each text by its entry's context, once it is asked for.
    places: std.StringHashMapUnmanaged(u32) = .empty,
    lines: std.ArrayList(translated_story.Text) = .empty,
    /// The places of the text templates that have a translation.
    text_templates: std.ArrayList(u32) = .empty,
    faults: std.ArrayList(Remark) = .empty,
    notes: std.ArrayList(Remark) = .empty,
    outdated: std.ArrayList(Remark) = .empty,
    reading: Reading = .{},

    fn add(
        reader: *Reader,
        list: *std.ArrayList(Remark),
        entry: *const Entry,
        comptime format: []const u8,
        arguments: anytype,
    ) Allocator.Error!void {
        try list.append(reader.arena, .{
            .line = entry.line,
            .context = entry.source.context orelse "",
            .message = try std.fmt.allocPrint(reader.arena, format, arguments),
        });
    }

    /// The fields that say how the file is to be read; whether it can be.
    fn read_header(reader: *Reader, entries: []const Entry) Allocator.Error!bool {
        const header = reader.reading.header orelse return true;
        const fields = header.forms[0];
        const target = reader.story.target;
        const faults = &reader.faults;
        if (po.header_field(fields, "Language")) |code| {
            if (code.len > 0 and !is_same_language(code, target.code)) {
                try reader.add(faults, header, "a catalog of '{s}', not of '{s}'", .{
                    code, target.code,
                });
                return false;
            }
        }
        const has_plural = for (entries) |*entry| {
            if (entry.source.plural != null and !is_empty(entry)) break true;
        } else false;
        const field = po.header_field(fields, "Plural-Forms") orelse return true;
        if (!has_plural) return true;
        const found = po_plurals.order_of(field, target.language) catch {
            const text = "'Plural-Forms' isn't 'nplurals=N; plural=EXPRESSION;' for each number";
            try reader.add(faults, header, text, .{});
            return false;
        };
        switch (found) {
            .order => |order| reader.order = order,
            .missing => |category| {
                try reader.add(faults, header, "'Plural-Forms' has no form of its own for " ++
                    "'{t}', which the language has: keep the header of the export", .{category});
                return false;
            },
        }
        return true;
    }

    fn read_entry(reader: *Reader, entry: *const Entry) Allocator.Error!void {
        assert(!entry.is_header());
        // Not done: the catalog keeps what it had.
        if (is_empty(entry)) return;
        if (entry.is_fuzzy()) {
            reader.reading.fuzzy += 1;
            const context = entry.source.context orelse return;
            if (try reader.place_of(context) == null) return;
            return reader.add(&reader.outdated, entry, "the translation is fuzzy", .{});
        }
        const faults = &reader.faults;
        const context = entry.source.context orelse {
            return reader.add(faults, entry, "no line ID", .{});
        };
        const place = try reader.place_of(context) orelse {
            if (reader.is_own or reader.is_gone(context)) {
                reader.reading.gone += 1;
                return;
            }
            return reader.add(faults, entry, "the story has no such line", .{});
        };
        if (reader.translations[place] != null) {
            return reader.add(faults, entry, "a second translation of the line", .{});
        }
        const translation = try reader.translation_of(entry, place);
        if (translation.forms.len > 1) {
            var categories = reader.story.target.language.categories().iterator();
            for (translation.forms) |form| {
                const category = categories.next().?;
                if (form.len > 0) continue;
                return reader.add(faults, entry, "the form of '{t}' is empty", .{category});
            }
        }
        reader.translations[place] = translation;
        if (translation.is_stale) {
            try reader.add(&reader.outdated, entry, "the text has changed since", .{});
        }
        const units = reader.story.texts.units;
        if (reader.story.texts.grammar_at(place) != null) return;
        if (place >= units.list.len) {
            const fault = translated_text.fault_of_item(translation.forms[0]) orelse return;
            return reader.refuse(place, fault);
        }
        // The language's texts of items decide how long a template is.
        if (units.list[place].kind == .template) {
            return reader.text_templates.append(reader.arena, place);
        }
        const languages = reader.languages_of();
        const given = given_of(&translation);
        const unit = &units.list[place];
        const checked = try translated_text.check(reader.arena, languages, unit, &given);
        switch (checked) {
            .fault => |fault| try reader.refuse(place, fault),
            .line => |maybe_text| if (maybe_text) |text| {
                reader.translations[place].?.line = text;
                try reader.lines.append(reader.arena, .{ .unit = place, .text = text });
            },
        }
    }

    fn languages_of(reader: *const Reader) translated_text.Languages {
        return .{
            .source = reader.story.texts.units.linked.source_language(),
            .target = reader.story.target.language,
        };
    }

    /// Checks the text templates, once the language's other texts of data are known, and its
    /// data files, `overlays`.
    fn check_text_templates(
        reader: *Reader,
        overlays: []const language_overlays.Overlay,
    ) Allocator.Error!void {
        if (reader.text_templates.items.len == 0) return;
        const arena = reader.arena;
        const units = reader.story.texts.units;
        var translated: text_template.Translated = .empty;
        for (units.list, reader.translations[0..units.list.len]) |*unit, *maybe_translation| {
            if (unit.node == none or unit.kind == .template) continue;
            const translation = if (maybe_translation.*) |*found| found else continue;
            const place: text_template.TextPlace = .{
                .data_file = unit.data_file,
                .node = unit.node,
            };
            try translated.put(arena, place, translation.forms);
        }
        const documents = try language_overlays.read_documents(arena, units.linked, overlays);
        for (reader.text_templates.items) |place| {
            const translation = &reader.translations[place].?;
            const unit = &units.list[place];
            const given = given_of(translation);
            switch (try translated_template.check(
                arena,
                units.linked,
                reader.languages_of(),
                unit,
                &given,
                &translated,
                documents,
            )) {
                .fault => |fault| try reader.refuse(place, fault),
                .text => |found| {
                    translation.line = found.text;
                    try reader.add_dropped(translation.entry, found.dropped);
                },
            }
        }
    }

    /// Tells the values of a text that its translation leaves out.
    fn add_dropped(
        reader: *Reader,
        entry: *const Entry,
        dropped: []const []const u8,
    ) Allocator.Error!void {
        for (dropped) |code| {
            const format = "'{{{s}}}' of the text isn't in the translation";
            try reader.add(&reader.notes, entry, format, .{code});
        }
    }

    /// The place of the text that `context` names, or null.
    fn place_of(reader: *Reader, context: []const u8) Allocator.Error!?u32 {
        if (reader.places.count() == 0) {
            for (reader.templates, 0..) |*template, place| {
                try reader.places.put(reader.arena, template.source.context.?, @intCast(place));
            }
        }
        return reader.places.get(context);
    }

    /// Whether `context` was one of the story's: no line gets an ID that was another's.
    fn is_gone(reader: *const Reader, context: []const u8) bool {
        if (grammar_units.is_context(context)) return true;
        if (std.mem.startsWith(u8, context, "item.")) return true;
        for (reader.story.lock.lines) |*line| {
            if (std.mem.eql(u8, line.id.text(), context)) return line.state == .retired;
        }
        return false;
    }

    /// The translation that `entry` is of the text at `place`. A form it doesn't have is
    /// empty.
    fn translation_of(
        reader: *const Reader,
        entry: *const Entry,
        place: u32,
    ) Allocator.Error!Translation {
        assert(place < reader.templates.len);
        const version = reader.story.texts.version_at(place);
        const template = &reader.templates[place];
        // A tool may leave out the comment that says it.
        const fingerprint = catalog.fingerprint_of(entry) orelse
            if (!has_same_text(entry, template))
                null
            else if (version) |*own|
                own.fingerprint
            else
                null;
        const forms = if (entry.source.plural == null) entry.forms else forms: {
            const forms = try reader.arena.alloc([]const u8, reader.order.count);
            for (forms, reader.order.list()) |*form, own| {
                form.* = if (own < entry.forms.len) entry.forms[own] else "";
            }
            break :forms forms;
        };
        return .{
            .entry = entry,
            .forms = forms,
            .fingerprint = fingerprint,
            .is_stale = if (version) |*own|
                !own.is_current(fingerprint)
            else
                !has_same_text(entry, template),
        };
    }

    /// Leaves out the translation of the text at `place`, which breaks a rule.
    fn refuse(reader: *Reader, place: u32, fault: []const u8) Allocator.Error!void {
        assert(fault.len > 0);
        const translation = reader.translations[place].?;
        if (reader.is_own and translation.is_stale) {
            const format = "the old translation no longer fits: {s}";
            try reader.add(&reader.notes, translation.entry, format, .{fault});
        } else {
            try reader.add(&reader.faults, translation.entry, "{s}", .{fault});
        }
        reader.translations[place] = null;
    }

    /// Checks the lines' code, in the story.
    fn check_lines(reader: *Reader, gpa: Allocator) Allocator.Error!void {
        const story = reader.story;
        const texts = reader.lines.items;
        try translated_story.check(gpa, reader.arena, story.files, story.texts.units, texts);
        for (texts) |*text| {
            const translation = reader.translations[text.unit].?;
            try reader.add_dropped(translation.entry, text.dropped);
            if (text.fault) |fault| try reader.refuse(text.unit, fault);
        }
    }

    /// Checks the values of language data, in its files; what those are then.
    fn check_grammar(
        reader: *Reader,
        gpa: Allocator,
    ) Allocator.Error![]const language_overlays.Overlay {
        const arena = reader.arena;
        const texts = reader.story.texts;
        const data = reader.story.data orelse return reader.story.overlays;
        assert(!reader.is_own);
        const start = texts.grammar_start();
        const values = try arena.alloc(?[]const u8, texts.grammar.list.len);
        for (values, reader.translations[start..]) |*value, *translation| {
            value.* = if (translation.*) |*found| found.forms[0] else null;
        }
        const faults = try arena.alloc(?[]const u8, values.len);
        try grammar_catalog.check(gpa, arena, data, &texts.grammar, values, faults);
        for (faults, start..) |maybe_fault, place| {
            if (maybe_fault) |fault| try reader.refuse(@intCast(place), fault);
        }
        return grammar_catalog.overlays_with(arena, data, &texts.grammar, values);
    }
};

fn given_of(translation: *const Translation) translated_text.Given {
    return .{
        .forms = translation.forms,
        .is_plural = translation.entry.source.plural != null,
    };
}

/// Whether nothing is translated.
fn is_empty(entry: *const Entry) bool {
    return for (entry.forms) |form| {
        if (form.len > 0) break false;
    } else true;
}

fn has_same_text(left: *const Entry, right: *const Entry) bool {
    if (!std.mem.eql(u8, left.source.text, right.source.text)) return false;
    const plural = left.source.plural orelse return right.source.plural == null;
    return std.mem.eql(u8, plural, right.source.plural orelse return false);
}

/// Whether two codes name one language, whatever its region, as tools write them: `de-AT`.
pub fn is_same_language(left: []const u8, right: []const u8) bool {
    const left_end = std.mem.indexOfAny(u8, left, "_-@") orelse left.len;
    const right_end = std.mem.indexOfAny(u8, right, "_-@") orelse right.len;
    return std.ascii.eqlIgnoreCase(left[0..left_end], right[0..right_end]);
}

pub const Merged = struct {
    /// The language's own catalog.
    entries: []const Entry,
    /// The translations it didn't have, or had other than this.
    taken: u32 = 0,
    /// Those it had already.
    same: u32 = 0,
    /// Those of an older text than the one the catalog has a translation of.
    older: u32 = 0,
};

/// The catalog of the language of `story` with the translations of `reading`; `own` is what
/// its file has. A line that is gone from the story is gone from it.
pub fn merge(
    arena: Allocator,
    story: *const Story,
    own: []const Entry,
    reading: *const Reading,
) Allocator.Error!Merged {
    const texts = story.texts;
    assert(reading.translations.len == texts.count());
    var before: std.StringHashMapUnmanaged(*const Entry) = .empty;
    var own_header: ?*const Entry = null;
    for (own) |*entry| {
        if (entry.is_header()) own_header = entry;
        const context = entry.source.context orelse continue;
        if (!is_empty(entry)) try before.put(arena, context, entry);
    }
    var entries: std.ArrayList(Entry) = .empty;
    const header = reading.header orelse own_header;
    try entries.append(arena, try catalog.header(arena, texts, story.target, header));
    var merged: Merged = .{ .entries = undefined };
    const templates = (try catalog.template(arena, texts))[1..];
    for (templates, reading.translations, 0..) |*template, *maybe_translation, place| {
        const had = before.get(template.source.context.?);
        const translation = if (maybe_translation.*) |*found| found else {
            if (had) |entry| try entries.append(arena, entry.*);
            continue;
        };
        if (had) |entry| {
            const is_good = catalog.is_done(texts.version_at(@intCast(place)), entry);
            const has_text = is_good or
                (has_same_text(entry, translation.entry) and !entry.is_fuzzy());
            if (has_text and has_same_forms(entry.forms, translation.forms)) {
                var kept = entry.*;
                if (reading.has_comments) kept.comments = translation.entry.comments;
                try entries.append(arena, kept);
                merged.same += 1;
                continue;
            }
            if (is_good and translation.is_stale) {
                try entries.append(arena, entry.*);
                merged.older += 1;
                continue;
            }
        }
        var taken = try entry_of(arena, translation);
        if (!reading.has_comments) taken.comments = if (had) |entry| entry.comments else &.{};
        try entries.append(arena, taken);
        merged.taken += 1;
    }
    merged.entries = entries.items;
    assert(merged.entries.len <= templates.len + 1);
    return merged;
}

/// What the catalog keeps of `translation`.
fn entry_of(arena: Allocator, translation: *const Translation) Allocator.Error!Entry {
    const source = translation.entry.source;
    assert(translation.forms.len > 0);
    var extracted: []const []const u8 = &.{};
    if (catalog.needs_fingerprint(translation.entry)) if (translation.fingerprint) |fingerprint| {
        extracted = try arena.dupe([]const u8, &.{
            try catalog_comments.fingerprint_text(arena, fingerprint),
        });
    };
    return .{
        .comments = translation.entry.comments,
        .extracted = extracted,
        .source = source,
        .forms = translation.forms,
    };
}

fn has_same_forms(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |own, other| if (!std.mem.eql(u8, own, other)) return false;
    return true;
}
