//! The translation units of a linked story (spec §10.1, §10.2.1, §10.4, M6.2): what `kreate
//! lines`, the catalogs and the language packs start from. A unit is a piece of text a
//! translation replaces: a text line, spoken or not, an option's title, a character's name
//! line, or the text of a tag whose key is marked `kreate: text`.
//!
//! The linked story has every line as pieces; its text as written, and the conditions it
//! shows under, stand only in the sources. So the walk reads the story's scripts again
//! (translation_scripts.zig) beside the linked story. Only the tools run it, never a game: it
//! allocates from an arena its caller frees.
//!
//! The units are in the order of their owners' paths, by their bytes, and an owner's in the
//! order they are written. A path names no file, so a declaration that moves to another file
//! of its folder changes no unit but its place in the sources.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_cue_table = @import("story_cue_table.zig");
const story_tree = @import("story_tree.zig");
const translation_scripts = @import("translation_scripts.zig");

const File = story_files.File;
const Linked = story_linked.Linked;
const Place = story_cue_table.Place;
const Writer = std.Io.Writer;
pub const none = story_tree.none;

pub const Kind = enum {
    /// A text line: narration, a spoken line or a function's text.
    text,
    /// An option's title.
    title,
    /// A character's name line.
    name,
    /// The text after a tag's key.
    tag,
};

/// Something that decides whether a line shows, as written, its spaces and lines made one
/// space (spec §10.4).
pub const Condition = struct {
    kind: Condition.Kind,
    text: []const u8,

    pub const Kind = enum {
        /// A cue's or an option's line.
        needs,
        wants,
        /// A branch's or an arm's condition.
        @"if",
        /// The condition of a branch before its own, which must not hold.
        unless,
        /// It is one choice of a variation: the variation's built-in.
        one_of,
        /// It is an option's refusal, which shows when a `wants` line doesn't hold.
        refused,
    };
};

pub const Unit = struct {
    /// The path of the cue, named option, character, function or routine that holds it, or
    /// "" for the story's own tags.
    owner: []const u8,
    /// Its place among the owner's units, from 1, and how many they are.
    place: u32 = 0,
    owner_units: u32 = 0,
    kind: Kind,
    /// Its text as written.
    source: []const u8,
    fingerprint: u32,
    at: Place,
    /// Its record in the linked story's messages.
    message: u32,
    /// The character that speaks it, a record, or `none`.
    speaker: u32 = none,
    tone: []const u8 = "",
    /// The writer's notes on the line itself, and on its cue's or routine's header.
    notes: []const []const u8 = &.{},
    header_notes: []const []const u8 = &.{},
    /// From the outermost to the innermost.
    conditions: []const Condition = &.{},
    /// The most code points it may have in any language, or 0 without a limit.
    length_max: u32 = 0,
    /// The cue it stands in, a record, or `none`.
    cue: u32 = none,
};

pub const Units = struct {
    linked: *const Linked,
    list: []const Unit,
    /// Each character's name line, a place in `list`, by its record.
    character_units: []const u32,
};

/// The bits of a text a lock file keeps, to tell whether it changed (spec §10.2.1): the low 32
/// of its Wyhash with seed 0.
pub fn fingerprint_of(text: []const u8) u32 {
    return @truncate(std.hash.Wyhash.hash(0, text));
}

/// The units of `linked`, which was linked from `files`, sorted by path.
pub fn collect(
    arena: Allocator,
    files: []const File,
    linked: *const Linked,
) Allocator.Error!Units {
    assert(files.len == linked.files.len);
    var list: std.ArrayList(Unit) = .empty;
    try translation_scripts.collect(arena, files, linked, &list);
    std.mem.sort(Unit, list.items, {}, unit_less);
    place_units(list.items);
    const character_units = try arena.alloc(u32, linked.tables.characters.len);
    find_names(linked, list.items, character_units);
    return .{ .linked = linked, .list = list.items, .character_units = character_units };
}

fn unit_less(_: void, left: Unit, right: Unit) bool {
    return switch (std.mem.order(u8, left.owner, right.owner)) {
        .lt => true,
        .gt => false,
        .eq => if (left.at.file != right.at.file)
            left.at.file < right.at.file
        else if (left.at.line != right.at.line)
            left.at.line < right.at.line
        else
            left.at.column < right.at.column,
    };
}

/// Each unit's place among its owner's, of units sorted by their owners.
fn place_units(units: []Unit) void {
    var start: usize = 0;
    while (start < units.len) {
        var end = start + 1;
        while (end < units.len and std.mem.eql(u8, units[start].owner, units[end].owner)) end += 1;
        for (units[start..end], 1..) |*unit, place| {
            unit.place = @intCast(place);
            unit.owner_units = @intCast(end - start);
        }
        start = end;
    }
}

fn find_names(linked: *const Linked, units: []const Unit, character_units: []u32) void {
    assert(character_units.len == linked.tables.characters.len);
    @memset(character_units, none);
    for (units, 0..) |unit, index| {
        if (unit.kind != .name) continue;
        for (linked.tables.characters, character_units) |character, *character_unit| {
            if (character.name == unit.message) character_unit.* = @intCast(index);
        }
    }
    for (character_units) |character_unit| assert(character_unit != none);
}

/// The units as text, for goldens: a line for each, then one for each thing it carries.
pub fn write(units: *const Units, writer: *Writer) Writer.Error!void {
    for (units.list) |*unit| try write_unit(units, unit, writer);
}

fn write_unit(units: *const Units, unit: *const Unit, writer: *Writer) Writer.Error!void {
    assert(unit.place >= 1 and unit.place <= unit.owner_units);
    const linked = units.linked;
    try writer.print("{s} · {t} {d} of {d} · {x:0>8}", .{
        if (unit.owner.len == 0) "the story" else unit.owner,
        unit.kind,
        unit.place,
        unit.owner_units,
        unit.fingerprint,
    });
    try story_cue_table.write_place(linked, writer, unit.at);
    try writer.print("    {s}\n", .{unit.source});
    if (unit.speaker != none) {
        const name = units.list[units.character_units[unit.speaker]];
        try writer.print("    speaker {s}, {s}", .{ name.owner, name.source });
        if (unit.tone.len > 0) try writer.print(" ({s})", .{unit.tone});
        try writer.writeAll("\n");
        for (name.notes) |note| try writer.print("    speaker's note {s}\n", .{note});
    }
    for (unit.notes) |note| try writer.print("    note {s}\n", .{note});
    for (unit.header_notes) |note| try writer.print("    header's note {s}\n", .{note});
    for (unit.conditions) |condition| {
        try writer.print("    {t}", .{condition.kind});
        if (condition.text.len > 0) try writer.print(" {s}", .{condition.text});
        try writer.writeAll("\n");
    }
    if (unit.length_max > 0) try writer.print("    at most {d}\n", .{unit.length_max});
    if (unit.cue != none) {
        const table: story_cue_table.Table = .{ .linked = linked };
        try writer.print("    the cue plays {s}\n", .{switch (table.cue(unit.cue).word) {
            .none => "once a visit",
            .once => "once",
            .again => "again and again",
            .side => "at another cue's side, once a visit",
            .side_again => "at another cue's side, again and again",
        }});
    }
}
