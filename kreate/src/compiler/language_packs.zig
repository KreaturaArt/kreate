//! The language packs of a story (spec §10.3.2, §10.3.3, §10.5): `Builder` reads the catalogs
//! of its languages, `l10n/CODE.po`, and makes the pack of each. A line shows the first
//! translation that keeps the rules (catalog_import.zig) of the pack's language and of the
//! one it falls back on, `de` for `de_AT`; else the pack marks it as the source's. A
//! translation of a text that changed since goes in: it is what the game showed before. The
//! language's data files go in as they stand over the story's (language_overlays.zig).
//!
//! The bytes come from the caller, so a command and a game's dev build make the same pack. A
//! tool or a dev build runs this, never a shipped game: it allocates from an arena its caller
//! frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const catalog_import = @import("catalog_import.zig");
const grammar_catalog = @import("grammar_catalog.zig");
const grammar_units = @import("grammar_units.zig");
const language_overlays = @import("language_overlays.zig");
const line_lock = @import("line_lock.zig");
const pack_image = @import("pack_image.zig");
const pack_parts = @import("pack_parts.zig");
const po = @import("po.zig");
const po_read = @import("po_read.zig");
const printed_items = @import("printed_items.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const translated_story = @import("translated_story.zig");
const translation_units = @import("translation_units.zig");
const unit_lines = @import("unit_lines.zig");

const Code = core.languages.Code;
const Language = core.languages.Language;
const Linked = story_linked.Linked;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const Overlay = language_overlays.Overlay;
const none = pack_image.none;

/// A pack's language, and those its lines may be in otherwise: a language in a region has
/// the language's own.
const chain_max = 2;

pub const Error = Allocator.Error || error{
    /// A catalog, a language's data file or the lock file can't be read: a remark says why.
    CatalogInvalid,
    /// More texts than a story holds (`translation_units.too_many_message`).
    TooManyUnits,
};

/// Something to say of a file.
pub const Remark = struct {
    kind: Kind,
    path: []const u8,
    /// From 1, and in it from 1, or 0 for the whole line.
    line: u32,
    column: u32 = 0,
    /// The line ID of the entry that stands there, or "".
    context: []const u8 = "",
    message: []const u8,

    pub const Kind = enum {
        /// The file can't be read, so there is no pack.
        broken,
        /// The entry breaks a rule, so the pack doesn't have it.
        refused,
        /// The entry needs a new translation: a release build refuses it (spec §10.3.2).
        outdated,
    };

    /// `l10n/de.po:12: K7Q2M: the text has changed since`.
    pub fn write(remark: *const Remark, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        assert(remark.line > 0 and remark.message.len > 0);
        try writer.print("{s}:{d}:", .{ remark.path, remark.line });
        if (remark.column > 0) try writer.print("{d}:", .{remark.column});
        if (remark.context.len > 0) try writer.print(" {s}:", .{remark.context});
        try writer.print(" {s}\n", .{remark.message});
    }
};

/// A story to make packs of.
pub const Story = struct {
    /// The files it was linked from, in their order.
    files: []const story_files.File,
    linked: *const Linked,
    /// Its lock file's bytes: without one no line has an ID, and none is translated.
    lock: ?[]const u8,
    /// Files among which its catalogs and its languages' data files are, each at its path in
    /// the story. Others are left aside, and a language without a catalog has no translations.
    entries: []const story_files.Entry,
};

/// A language's catalog, read once.
const Read = struct {
    target: catalog.Target,
    translations: []const ?catalog_import.Translation,
};

/// What a text shows in a language, in place of the source's.
pub const Shown = struct {
    /// The language it is in: the pack's, or the one that falls back on.
    code: Code,
    is_own: bool,
    /// Whether the source's text has changed since.
    is_stale: bool,
    /// A line's or a text template's one text, as it stands in the story.
    forms: []const []const u8,
};

/// The translations of a pack.
const Choice = struct {
    /// Its language, and the one that falls back on.
    codes: []const Code,
    reads: []const Read,
    overlays: []const Overlay,
    /// For each text, the first of `reads` that has it, or `none`.
    chosen: []const u32,
    found: Found,
    /// The story with the translated lines in their places.
    linked: *const Linked,
};

pub const Builder = struct {
    gpa: Allocator,
    arena: Allocator,
    story: *const Story,
    /// The texts that have a line ID.
    texts: catalog.Texts,
    lock: line_lock.Lock,
    /// By the story's languages.
    reads: []?Read,
    overlays: []?[]const Overlay,
    remarks: *std.ArrayList(Remark),

    /// The texts of `story`, whose packs `pack` makes. It links in memory of `gpa`; the rest
    /// is of `arena`, and `story` stays. A fault adds to `remarks`.
    pub fn init(
        gpa: Allocator,
        arena: Allocator,
        story: *const Story,
        remarks: *std.ArrayList(Remark),
    ) Error!Builder {
        const linked = story.linked;
        const units_max = core.limits.translation_units_max;
        const all = try translation_units.collect(arena, story.files, linked, units_max);
        var lock: line_lock.Lock = .{};
        if (story.lock) |bytes| {
            var diagnostic: kreate_data.Diagnostic = .{};
            lock = line_lock.read(arena, bytes, &diagnostic) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.LockInvalid => {
                    try remarks.append(arena, try broken(arena, &diagnostic));
                    return error.CatalogInvalid;
                },
            };
        }
        const units = try arena.create(Units);
        const lines = try with_lines(arena, &all, &lock, units);
        const reads = try arena.alloc(?Read, linked.languages.len);
        @memset(reads, null);
        const overlays = try arena.alloc(?[]const Overlay, linked.languages.len);
        @memset(overlays, null);
        const paths = try arena.alloc([]const u8, story.entries.len);
        for (paths, story.entries) |*path, *entry| path.* = entry.path;
        return .{
            .gpa = gpa,
            .arena = arena,
            .story = story,
            .texts = .{
                .units = units,
                .lines = lines,
                .items = (try printed_items.collect(arena, units)).items,
                .grammar = try grammar_units.collect(arena, linked, paths),
            },
            .lock = lock,
            .reads = reads,
            .overlays = overlays,
            .remarks = remarks,
        };
    }

    /// The pack of language `place` of the story's, which isn't its first, the source's. What
    /// there is to say of the catalogs it reads is added to `remarks`, once a catalog.
    pub fn pack(builder: *Builder, place: u32) Error!pack_image.Parts {
        const arena = builder.arena;
        const choice = try builder.choose_texts(place);
        const linked = choice.linked;
        const line_languages = try arena.alloc(u32, linked.tables.messages.len);
        @memset(line_languages, none);
        for (choice.found.lines.items) |*line| {
            // Two languages' lines may each link, and not together.
            if (line.fault != null) continue;
            line_languages[builder.texts.units.list[line.unit].message] = choice.chosen[line.unit];
        }
        return pack_parts.assemble(arena, &.{
            .source = builder.story.linked,
            .translated = linked,
            .languages = choice.codes,
            .line_languages = line_languages,
            .data = choice.found.data.items,
            .items = choice.found.items.items,
            .overlays = choice.overlays,
        });
    }

    /// What each unit of `texts` shows in language `place` of the story's, as the pack has it:
    /// null for the source's own text. It adds to `remarks` what `pack` does.
    pub fn shown(builder: *Builder, place: u32) Error![]const ?Shown {
        const units = builder.texts.units.list;
        const choice = try builder.choose_texts(place);
        const texts = try builder.arena.alloc(?Shown, units.len);
        for (texts, choice.chosen[0..units.len], 0..) |*text, language, unit| {
            text.* = null;
            if (language == none) continue;
            const translation = &choice.reads[language].translations[unit].?;
            text.* = .{
                .code = choice.codes[language],
                .is_own = language == 0,
                .is_stale = translation.is_stale,
                .forms = if (translation.line) |line|
                    try builder.arena.dupe([]const u8, &.{line})
                else
                    translation.forms,
            };
        }
        for (choice.found.lines.items) |*line| {
            if (line.fault != null) texts[line.unit] = null;
        }
        return texts;
    }

    /// The translations that language `place` shows, with those of its lines in the story.
    fn choose_texts(builder: *Builder, place: u32) Error!Choice {
        const arena = builder.arena;
        const languages = builder.story.linked.languages;
        assert(place > 0 and place < languages.len);
        var chain: [chain_max]u32 = undefined;
        const places = chain_of(languages, place, &chain);
        const codes = try arena.alloc(Code, places.len);
        const reads = try arena.alloc(Read, places.len);
        for (codes, reads, places) |*code, *read, own| {
            code.* = languages[own];
            read.* = try builder.read_of(own);
        }
        const overlays = try builder.overlays_of(places);
        const chosen = try choose(arena, reads, builder.texts.count());
        var found: Found = .{ .builder = builder, .chosen = chosen };
        try found.collect(reads);
        const linked = try translated_story.link(
            builder.gpa,
            arena,
            builder.story.files,
            builder.texts.units,
            found.lines.items,
        );
        return .{
            .codes = codes,
            .reads = reads,
            .overlays = overlays,
            .chosen = chosen,
            .found = found,
            .linked = linked,
        };
    }

    /// The catalog of language `place`, read once.
    fn read_of(builder: *Builder, place: u32) Error!Read {
        assert(place > 0);
        if (builder.reads[place]) |read| return read;
        const arena = builder.arena;
        const code = builder.story.linked.languages[place].text();
        const target: catalog.Target = .{
            .code = code,
            // The link takes only the languages kreate has.
            .language = Language.find(code) catch unreachable,
        };
        const path = try target.path(arena);
        var chain: [chain_max]u32 = undefined;
        const chained = chain_of(builder.story.linked.languages, place, &chain);
        const overlays = try builder.overlays_of(chained);
        const entries = try grammar_catalog.own_entries(
            arena,
            &builder.texts.grammar,
            try builder.entries_of(path),
            overlays,
        );
        const story: catalog_import.Story = .{
            .files = builder.story.files,
            .texts = &builder.texts,
            .lock = &builder.lock,
            .target = &target,
            .overlays = overlays,
        };
        const options: catalog_import.Options = .{ .is_own = true };
        const returned: catalog_import.Returned = .{ .entries = entries };
        const reading = try catalog_import.read(builder.gpa, arena, &story, &returned, options);
        const kind: Remark.Kind = if (reading.is_other) .broken else .refused;
        try builder.add_remarks(kind, path, reading.faults);
        try builder.add_remarks(.outdated, path, reading.outdated);
        if (reading.is_other) return error.CatalogInvalid;
        const read: Read = .{ .target = target, .translations = reading.translations };
        builder.reads[place] = read;
        return read;
    }

    /// The data files of the first language of `places`, over those of the ones after it, each
    /// language's read once.
    fn overlays_of(builder: *Builder, places: []const u32) Error![]const Overlay {
        assert(places.len > 0 and places.len <= chain_max);
        var under: []const Overlay = &.{};
        var place = places.len;
        while (place > 0) {
            place -= 1;
            const own = &builder.overlays[places[place]];
            if (own.* == null) own.* = try builder.read_overlays(places[place], under);
            under = own.*.?;
        }
        return under;
    }

    fn read_overlays(
        builder: *Builder,
        place: u32,
        under: []const Overlay,
    ) Error![]const Overlay {
        const arena = builder.arena;
        var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
        const language: language_overlays.Language = .{
            .linked = builder.story.linked,
            .code = builder.story.linked.languages[place].text(),
            .entries = builder.story.entries,
            .under = under,
        };
        return language_overlays.read(builder.gpa, arena, &language, &faults) catch |failure| {
            if (failure == error.OutOfMemory) return error.OutOfMemory;
            assert(faults.items.len > 0);
            for (faults.items) |*fault| {
                try builder.remarks.append(arena, try broken(arena, fault));
            }
            return error.CatalogInvalid;
        };
    }

    /// The entries of the catalog at `path`, or none without one.
    fn entries_of(builder: *Builder, path: []const u8) Error![]const po.Entry {
        const bytes = for (builder.story.entries) |*entry| {
            if (std.mem.eql(u8, entry.path, path)) break entry.bytes;
        } else return &.{};
        const arena = builder.arena;
        var diagnostic: kreate_data.Diagnostic = .{};
        return po_read.read(arena, path, bytes, &diagnostic) catch |failure| {
            if (failure == error.OutOfMemory) return error.OutOfMemory;
            try builder.remarks.append(arena, try broken(arena, &diagnostic));
            return error.CatalogInvalid;
        };
    }

    fn add_remarks(
        builder: *Builder,
        kind: Remark.Kind,
        path: []const u8,
        remarks: []const catalog_import.Remark,
    ) Allocator.Error!void {
        assert(path.len > 0);
        for (remarks) |*remark| {
            try builder.remarks.append(builder.arena, .{
                .kind = kind,
                .path = path,
                .line = remark.line,
                .context = remark.context,
                .message = remark.message,
            });
        }
    }
};

fn broken(arena: Allocator, diagnostic: *const kreate_data.Diagnostic) Allocator.Error!Remark {
    assert(diagnostic.path.len > 0);
    return .{
        .kind = .broken,
        .path = diagnostic.path,
        .line = diagnostic.line,
        .column = diagnostic.column,
        .message = try arena.dupe(u8, diagnostic.message()),
    };
}

/// The language `place` of `languages` and the one it falls back on.
fn chain_of(languages: []const Code, place: u32, chain: *[chain_max]u32) []const u32 {
    chain[0] = place;
    chain[1] = core.languages.fallback_of(languages, place) orelse return chain[0..1];
    assert(chain[1] != place);
    return chain[0..2];
}

/// Leaves in `units` those of `all` whose texts `lock` has a line of, and gives their lines.
fn with_lines(
    arena: Allocator,
    all: *const Units,
    lock: *const line_lock.Lock,
    units: *Units,
) Allocator.Error![]const *const line_lock.Line {
    const found = try unit_lines.of(arena, all.list, lock);
    assert(found.len == all.list.len);
    var list: std.ArrayList(Unit) = .empty;
    var lines: std.ArrayList(*const line_lock.Line) = .empty;
    const places = try arena.alloc(u32, all.list.len);
    for (all.list, found, places) |*unit, maybe_line, *place| {
        place.* = none;
        const line = maybe_line orelse continue;
        place.* = @intCast(list.items.len);
        try list.append(arena, unit.*);
        try lines.append(arena, line);
    }
    const character_units = try arena.alloc(u32, all.character_units.len);
    for (character_units, all.character_units) |*own, before| {
        own.* = if (before == none) none else places[before];
    }
    units.* = .{
        .linked = all.linked,
        .list = list.items,
        .character_units = character_units,
        .declarations = all.declarations,
    };
    return lines.items;
}

/// For each of `count` texts, the first of `reads` that has a translation of it, or `none`.
fn choose(arena: Allocator, reads: []const Read, count: u32) Allocator.Error![]const u32 {
    const chosen = try arena.alloc(u32, count);
    @memset(chosen, none);
    for (reads, 0..) |*read, index| {
        assert(read.translations.len == count);
        for (chosen, read.translations) |*own, *translation| {
            if (own.* == none and translation.* != null) own.* = @intCast(index);
        }
    }
    return chosen;
}

/// The chosen translations, by what they are of.
const Found = struct {
    builder: *const Builder,
    chosen: []const u32,
    lines: std.ArrayList(translated_story.Text) = .empty,
    data: std.ArrayList(pack_parts.DataText) = .empty,
    items: std.ArrayList(pack_parts.ItemName) = .empty,

    fn collect(found: *Found, reads: []const Read) Allocator.Error!void {
        const arena = found.builder.arena;
        const texts = &found.builder.texts;
        assert(found.chosen.len == texts.count());
        for (found.chosen, 0..) |language, index| {
            if (language == none) continue;
            const translation = &reads[language].translations[index].?;
            const place: u32 = @intCast(index);
            // A value of language data is in its file, which goes in whole.
            if (texts.grammar_at(place) != null) continue;
            if (place >= texts.units.list.len) {
                try found.items.append(arena, .{
                    .declaration = texts.items[place - texts.units.list.len].declaration,
                    .language = language,
                    .name = translation.forms[0],
                });
                continue;
            }
            const unit = &texts.units.list[place];
            if (unit.message != none) {
                try found.lines.append(arena, .{ .unit = place, .text = translation.line.? });
            } else if (unit.node != none) {
                const is_template = unit.kind == .template;
                try found.data.append(arena, .{
                    .data_file = unit.data_file,
                    .node = unit.node,
                    .language = language,
                    // A template's plurals stand in its one text.
                    .forms = if (is_template)
                        try arena.dupe([]const u8, &.{translation.line.?})
                    else
                        translation.forms,
                });
            }
        }
    }
};
