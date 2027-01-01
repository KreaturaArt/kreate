//! The numbers of a story (spec §11.4.7): how many texts, words and characters a reader can see,
//! by what they are, by who speaks them and by folder; and how many areas, cues, options,
//! functions, routines and variables there are. `kreate stats` and the editors show them.
//!
//! With a language's catalog each number comes with how much of it is translated, and what the
//! translation has. Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const po = @import("po.zig");
const story_cue_table = @import("story_cue_table.zig");
const story_linked = @import("story_linked.zig");
const translation_units = @import("translation_units.zig");
const word_count = @import("word_count.zig");

const Count = word_count.Count;
const Linked = story_linked.Linked;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const none = translation_units.none;

pub const Tally = struct {
    texts: u32 = 0,
    count: Count = .{},

    fn add(tally: *Tally, other: *const Tally) void {
        tally.texts += other.texts;
        tally.count.add(other.count);
    }
};

pub const Row = struct {
    /// As the story is written.
    source: Tally = .{},
    /// What of `source` has a translation, which is made from the text as it is.
    done: Tally = .{},
    /// What the translations of those count.
    translation: Count = .{},

    fn add(row: *Row, other: *const Row) void {
        row.source.add(&other.source);
        row.done.add(&other.done);
        row.translation.add(other.translation);
        assert(row.done.texts <= row.source.texts);
    }

    /// How much of the words is translated: 100 only if every text is.
    pub fn percent_done(row: *const Row) u32 {
        if (row.done.texts == row.source.texts) return 100;
        const words: u64 = row.source.count.words;
        if (words == 0) return 0;
        return @intCast(@min(99, @as(u64, row.done.count.words) * 100 / words));
    }
};

/// What a text is, of those that are told apart.
pub const Group = enum {
    /// What is spoken and told.
    lines,
    /// The options'.
    titles,
    /// Text templates, as a card's rules.
    templates,
    /// The other texts of the data files.
    data,
    /// The characters'.
    names,
    /// Of a tag whose key is marked `kreate: text`.
    tags,

    fn of(kind: translation_units.Kind) Group {
        return switch (kind) {
            .text => .lines,
            .title => .titles,
            .template => .templates,
            .data, .plural => .data,
            .name => .names,
            .tag => .tags,
        };
    }
};

/// How many of each the story declares.
pub const Declared = struct {
    areas: u32 = 0,
    cues: u32 = 0,
    options: u32 = 0,
    functions: u32 = 0,
    routines: u32 = 0,
    /// The story's own, and those of its areas and characters.
    variables: u32 = 0,
};

pub const Stats = struct {
    all: Row = .{},
    groups: std.EnumArray(Group, Row) = .initFill(.{}),
    /// The lines that nobody speaks.
    narration: Row = .{},
    /// The lines of each character, by its record.
    characters: []const Row,
    declared: Declared,
};

pub const Folder = struct { path: []const u8, row: Row };

/// What each of `units` counts, for `of_folder` and `folders`. `entries` are a language's
/// (catalog.merge), its header left out: the first are those of the units. Null for none.
pub fn measure(
    arena: Allocator,
    units: *const Units,
    maybe_entries: ?[]const po.Entry,
) Allocator.Error![]const Row {
    const rows = try arena.alloc(Row, units.list.len);
    if (maybe_entries) |entries| assert(entries.len >= units.list.len);
    for (rows, units.list, 0..) |*row, *unit, index| {
        // The story linked, so its texts are good.
        const source = (try source_count(arena, unit)).?;
        row.* = .{ .source = .{ .texts = 1, .count = source } };
        const entry = if (maybe_entries) |entries| &entries[index] else continue;
        if (!entry.is_translated() or entry.is_fuzzy()) continue;
        // A translation that is no text isn't shown.
        const translated = try word_count.of_forms(arena, unit.kind, entry.forms) orelse continue;
        row.done = row.source;
        row.translation = translated;
    }
    return rows;
}

fn source_count(arena: Allocator, unit: *const Unit) Allocator.Error!?Count {
    assert(unit.kind == .plural or unit.forms.len == 1);
    return word_count.of_forms(arena, unit.kind, unit.forms);
}

/// The numbers of the files in `folder` and below it, "" for the whole story. `rows` are
/// `measure`'s.
pub fn of_folder(
    arena: Allocator,
    units: *const Units,
    rows: []const Row,
    folder: []const u8,
) Allocator.Error!Stats {
    assert(rows.len == units.list.len);
    const linked = units.linked;
    const characters = try arena.alloc(Row, linked.tables.characters.len);
    @memset(characters, .{});
    var stats: Stats = .{
        .characters = characters,
        .declared = declared_in(linked, folder),
    };
    for (units.list, rows) |*unit, *row| {
        if (!is_in(linked, unit.at.file, folder)) continue;
        stats.all.add(row);
        const group: Group = .of(unit.kind);
        stats.groups.getPtr(group).add(row);
        if (group != .lines) continue;
        const speaker = if (unit.speaker == none) &stats.narration else &characters[unit.speaker];
        speaker.add(row);
    }
    return stats;
}

/// Each folder that holds a text, itself or below it, sorted by path. The story's own isn't
/// among them: that is the whole story.
pub fn folders(
    arena: Allocator,
    units: *const Units,
    rows: []const Row,
) Allocator.Error![]const Folder {
    assert(rows.len == units.list.len);
    var found: std.StringArrayHashMapUnmanaged(Row) = .empty;
    for (units.list, rows) |*unit, *row| {
        const path = units.linked.files[unit.at.file].path;
        for (path, 0..) |byte, end| {
            if (byte != '/') continue;
            const entry = try found.getOrPut(arena, path[0..end]);
            if (!entry.found_existing) entry.value_ptr.* = .{};
            entry.value_ptr.add(row);
        }
    }
    const list = try arena.alloc(Folder, found.count());
    for (list, found.keys(), found.values()) |*folder, path, row| {
        folder.* = .{ .path = path, .row = row };
    }
    std.mem.sort(Folder, list, {}, folder_less);
    return list;
}

fn folder_less(_: void, left: Folder, right: Folder) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}

fn is_in(linked: *const Linked, file: u32, folder: []const u8) bool {
    if (folder.len == 0) return true;
    const path = linked.files[file].path;
    return path.len > folder.len and path[folder.len] == '/' and
        std.mem.startsWith(u8, path, folder);
}

fn declared_in(linked: *const Linked, folder: []const u8) Declared {
    const table: story_cue_table.Table = .{ .linked = linked };
    var declared: Declared = .{};
    inline for (.{ "areas", "cues", "functions", "routines", "variables" }) |name| {
        const count = &@field(declared, name);
        for (@field(linked.tables, name)) |*record| {
            const file = linked.tree.declarations[record.declaration.to_int()].file;
            count.* += @intFromBool(is_in(linked, file, folder));
        }
    }
    for (linked.tables.options) |*option| {
        const file = table.position_place(option.position).file;
        declared.options += @intFromBool(is_in(linked, file, folder));
    }
    assert(declared.cues <= linked.tables.cues.len);
    return declared;
}
