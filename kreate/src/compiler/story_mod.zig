//! A mod for the tools (spec §3.6.9, §10.2.8): a folder of data files that a host puts in the
//! place of the story's, each at the path of the one it replaces. The story is linked with
//! them where its own stand, and the mod's texts are those of its files that it changed: a text
//! that is the shipped one at its path keeps the story's translation. `pack` makes the data
//! pack of one language from their translations (data_pack.zig).
//!
//! Only the tools run this, never a game: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const catalog_import = @import("catalog_import.zig");
const data_pack = @import("data_pack.zig");
const memory_carver = @import("memory_carver.zig");
const replaced_texts = @import("replaced_texts.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_replacement = @import("story_replacement.zig");
const translation_units = @import("translation_units.zig");

const Code = core.languages.Code;
const Entry = story_files.Entry;
const Linked = story_linked.Linked;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
const none = translation_units.none;

/// A data file of the mod.
pub const File = struct {
    path: []const u8,
    bytes: []const u8,
    /// Its place among the story's.
    data_file: u32,
};

pub const Error = Allocator.Error || error{
    /// A file of it takes no place in the story: the diagnostic says why.
    ModInvalid,
};

/// The data files among `entries`, the mod's files, in the order of their paths there. Each
/// is checked as a host's `set_data` checks it in the story of `linked`, which was linked
/// from `shipped`.
pub fn files_of(
    arena: Allocator,
    linked: *const Linked,
    shipped: []const Entry,
    entries: []const Entry,
    diagnostic: *kreate_data.Diagnostic,
) Error![]const File {
    var files: std.ArrayList(File) = .empty;
    for (entries) |*entry| {
        const kind = story_files.kind_of(entry.path) orelse continue;
        switch (kind) {
            .script => {
                const message = "a mod holds data files, and no scripts";
                diagnostic.set(entry.path, "", 0, message, .{});
                return error.ModInvalid;
            },
            .schema => {
                // One beside its data file serves an editor.
                if (is_shipped(shipped, entry)) continue;
                const message = "a mod's schema must be the story's: a mod can't change one";
                diagnostic.set(entry.path, "", 0, message, .{});
                return error.ModInvalid;
            },
            .document => {},
        }
        const data_file = find_data_file(linked, entry.path) orelse {
            const message = "the story has no data file at this path that a mod could replace";
            diagnostic.set(entry.path, "", 0, message, .{});
            return error.ModInvalid;
        };
        const size = story_replacement.memory_bytes(entry.bytes.len);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
        const read = story_replacement.read(linked, data_file, entry.bytes, memory, diagnostic);
        _ = read catch return error.ModInvalid;
        const own: File = .{ .path = entry.path, .bytes = entry.bytes, .data_file = data_file };
        try files.append(arena, own);
    }
    assert(files.items.len <= linked.tree.data_files.len);
    return files.items;
}

fn is_shipped(shipped: []const Entry, entry: *const Entry) bool {
    return for (shipped) |*own| {
        if (!std.mem.eql(u8, own.path, entry.path)) continue;
        break std.mem.eql(u8, own.bytes, entry.bytes);
    } else false;
}

fn find_data_file(linked: *const Linked, path: []const u8) ?u32 {
    return for (0..linked.tree.data_files.len) |place| {
        const data_file: u32 = @intCast(place);
        if (std.mem.eql(u8, replaced_texts.path_of(linked, data_file), path)) break data_file;
    } else null;
}

/// The files of the story with the mod's in their places, to link: without the lock file,
/// which has the story's own lines.
pub fn replaced_entries(
    arena: Allocator,
    shipped: []const Entry,
    files: []const File,
) Allocator.Error![]const Entry {
    var entries: std.ArrayList(Entry) = .empty;
    var replaced_count: u32 = 0;
    for (shipped) |*entry| {
        if (story_files.is_lock(entry.path)) continue;
        const bytes = for (files) |*file| {
            if (!std.mem.eql(u8, file.path, entry.path)) continue;
            replaced_count += 1;
            break file.bytes;
        } else entry.bytes;
        try entries.append(arena, .{ .path = entry.path, .bytes = bytes });
    }
    assert(replaced_count == files.len);
    return entries.items;
}

/// Leaves of `all`, the units of the story linked with the mod's files, those that are the
/// mod's own: `shipped` is the story without it.
pub fn own_units(
    arena: Allocator,
    shipped: *const Linked,
    all: *const Units,
) Allocator.Error!Units {
    const linked = all.linked;
    assert(shipped.tree.data_files.len == linked.tree.data_files.len);
    var list: std.ArrayList(Unit) = .empty;
    for (all.list) |*unit| {
        if (unit.data_file == none) continue;
        const read = &linked.documents.reads[unit.data_file].?;
        const before = &shipped.documents.reads[unit.data_file].?;
        if (replaced_texts.find_shipped(read, unit.node, before) != null) continue;
        try list.append(arena, unit.*);
    }
    translation_units.place_units(list.items);
    // No one speaks a text of the data.
    return .{ .linked = linked, .list = list.items, .character_units = &.{}, .declarations = &.{} };
}

/// The data pack of `files` in the language `code`, whose catalog gave `translations`, one or
/// null for each of `units`.
pub fn pack(
    arena: Allocator,
    files: []const File,
    units: *const Units,
    code: *const Code,
    translations: []const ?catalog_import.Translation,
) Allocator.Error!data_pack.Parts {
    assert(files.len > 0);
    assert(translations.len == units.list.len);
    var strings: Strings = .{ .arena = arena };
    const hashes = try arena.alloc(u64, files.len);
    for (files, hashes) |*file, *hash| {
        hash.* = data_pack.hash_of(file.bytes);
        try strings.add(file.path);
    }
    var found: std.ArrayList(Found) = .empty;
    for (units.list, translations) |*unit, *maybe_translation| {
        const translation = if (maybe_translation.*) |*own| own else continue;
        const file: u32 = for (files, 0..) |*file, place| {
            if (file.data_file == unit.data_file) break @intCast(place);
        } else unreachable;
        try found.append(arena, .{
            .file = file,
            .node = unit.node,
            // A template's plurals stand in its one text.
            .forms = if (translation.line) |*line| line[0..1] else translation.forms,
        });
    }
    std.mem.sort(Found, found.items, {}, Found.less);
    const texts = try arena.alloc(data_pack.Text, found.items.len);
    for (texts, found.items) |*text, *own| {
        const start: u32 = @intCast(strings.ends.items.len);
        for (own.forms) |form| try strings.add(form);
        text.* = .{
            .file = own.file,
            .node = own.node,
            .forms = .{ .start = start, .count = @intCast(own.forms.len) },
        };
    }
    return .{
        .languages = try arena.dupe(Code, code[0..1]),
        .files = hashes,
        .texts = texts,
        .string_bytes = strings.bytes.items,
        .string_ends = strings.ends.items,
    };
}

const Found = struct {
    file: u32,
    node: u32,
    forms: []const []const u8,

    fn less(_: void, left: Found, right: Found) bool {
        return if (left.file == right.file) left.node < right.node else left.file < right.file;
    }
};

const Strings = struct {
    arena: Allocator,
    bytes: std.ArrayList(u8) = .empty,
    ends: std.ArrayList(u32) = .empty,

    fn add(strings: *Strings, string: []const u8) Allocator.Error!void {
        assert(string.len > 0);
        try strings.bytes.appendSlice(strings.arena, string);
        try strings.ends.append(strings.arena, @intCast(strings.bytes.items.len));
    }
};
