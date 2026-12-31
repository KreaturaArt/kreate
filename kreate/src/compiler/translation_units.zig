//! The translation units of a linked story (spec §10.1, §10.2.1, §10.4, M6.2): what `kreate
//! lines`, the catalogs and the language packs start from. A unit is a piece of text a
//! translation replaces: a text line, spoken or not, an option's title, a character's name
//! line, the text of a tag whose key is marked `kreate: text`, or a field of the data marked
//! `kreate: text`, `kreate: plural` or `kreate: template` (translation_data.zig). An empty text
//! is no unit: there is nothing to translate.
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
const limits = @import("core").limits;
const line_lock = @import("line_lock.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_cue_table = @import("story_cue_table.zig");
const story_tree = @import("story_tree.zig");
const translation_declarations = @import("translation_declarations.zig");
const translation_data = @import("translation_data.zig");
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
    /// A data field marked `kreate: text`: literal text, without inline logic.
    data,
    /// A data field marked `kreate: plural`: the source language's forms.
    plural,
    /// A data field marked `kreate: template`: text whose inline forms read slots.
    template,
};

/// What a text template's struct gives its text (spec §3.6.11, §10.4).
pub const Slot = struct {
    name: []const u8,
    /// `int`, `?bytes`; of an item slot, `item of CardKind`.
    type: []const u8,
    /// Its field's doc comment.
    notes: []const []const u8,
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
    /// of the struct, map entry or array of a data file, or "" for the story's own tags.
    owner: []const u8,
    /// Its place among the owner's units, from 1, and how many they are.
    place: u32 = 0,
    owner_units: u32 = 0,
    kind: Kind,
    /// A data unit's field, else "".
    field: []const u8 = "",
    /// Its text: a line's as written, a data field's as Ziggy reads it. A plural's forms, in
    /// CLDR's order, and one text for any other kind.
    forms: []const []const u8,
    fingerprint: u32,
    at: Place,
    /// Its record in the linked story's messages, or `none` for data.
    message: u32 = none,
    /// A data unit's data file in the story's tree, and the node of its value in the file's
    /// document; `none` for a line, and for a field of a tool file, which no story reads.
    data_file: u32 = none,
    node: u32 = none,
    /// Where its field's marker stands in the schema, or `none` for a line.
    marker: u32 = none,
    /// The character that speaks it, a record, or `none`.
    speaker: u32 = none,
    tone: []const u8 = "",
    /// The writer's notes on the line itself, or its field's doc comment, and the notes on its
    /// cue's or routine's header.
    notes: []const []const u8 = &.{},
    header_notes: []const []const u8 = &.{},
    /// A text template's, in the order of its struct's fields.
    slots: []const Slot = &.{},
    /// Their struct, a declaration of the data file's schema, or `none`.
    slots_declaration: u32 = none,
    /// From the outermost to the innermost.
    conditions: []const Condition = &.{},
    /// The most code points it may have in any language, or 0 without a limit.
    length_max: u32 = 0,
    /// Whether a `# length_max` tag of it is no whole number, and so limits nothing. With a
    /// tag schema such a tag doesn't link.
    has_wrong_limit: bool = false,
    /// The cue it stands in, a record, or `none`.
    cue: u32 = none,
};

pub const Units = struct {
    linked: *const Linked,
    list: []const Unit,
    /// Each character's name line, a place in `list`, by its record; `none` for an empty one.
    character_units: []const u32,
    declarations: []const translation_declarations.Declaration,

    /// The name line of the character of record `character`, or null for an empty one.
    pub fn character_name(units: *const Units, character: u32) ?*const Unit {
        const index = units.character_units[character];
        return if (index == none) null else &units.list[index];
    }
};

pub const fingerprint_of = line_lock.fingerprint_of;

pub const Error = Allocator.Error || error{TooManyUnits};

/// What a tool says of a story with `error.TooManyUnits` (spec §13.1).
pub const too_many_message = std.fmt.comptimePrint(
    "a story holds at most {d} translation units",
    .{limits.translation_units_max},
);

/// The units of `linked`, which was linked from `files`, sorted by path. A story has at most
/// `units_max`: `limits.translation_units_max`, but in a test.
pub fn collect(
    arena: Allocator,
    files: []const File,
    linked: *const Linked,
    units_max: u32,
) Error!Units {
    assert(files.len == linked.files.len);
    assert(units_max <= limits.translation_units_max);
    var list: std.ArrayList(Unit) = .empty;
    const option_length_max = try translation_data.collect(arena, files, linked, &list);
    try translation_scripts.collect(arena, files, linked, option_length_max, &list);
    if (list.items.len > units_max) return error.TooManyUnits;
    std.mem.sort(Unit, list.items, {}, unit_less);
    place_units(list.items);
    const character_units = try arena.alloc(u32, linked.tables.characters.len);
    find_names(linked, list.items, character_units);
    return .{
        .linked = linked,
        .list = list.items,
        .character_units = character_units,
        .declarations = try translation_declarations.collect(arena, linked),
    };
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
pub fn place_units(units: []Unit) void {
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
}

/// The units as text, for goldens: a line for each, then one for each thing it carries; and
/// the declarations, a line each.
pub fn write(units: *const Units, writer: *Writer) Writer.Error!void {
    for (units.list) |*unit| try write_unit(units, unit, writer);
    for (units.declarations) |declaration| {
        try writer.print("{t} {s} \"{s}\"", .{
            declaration.kind,
            declaration.path,
            declaration.handle,
        });
        try story_cue_table.write_place(units.linked, writer, declaration.at);
    }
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
    if (unit.field.len > 0) try writer.print(" · {s}", .{unit.field});
    try story_cue_table.write_place(linked, writer, unit.at);
    for (unit.forms) |form| {
        // A newline in a data text is a line break inside one unit.
        var lines = std.mem.splitScalar(u8, form, '\n');
        while (lines.next()) |line| try writer.print("    {s}\n", .{line});
    }
    if (unit.speaker != none) {
        try writer.writeAll("    speaker ");
        const declaration = linked.tables.characters[unit.speaker].declaration.to_int();
        try story_cue_table.write_path(linked, writer, declaration);
        const name = units.character_name(unit.speaker);
        if (name) |found| try writer.print(", {s}", .{found.forms[0]});
        if (unit.tone.len > 0) try writer.print(" ({s})", .{unit.tone});
        try writer.writeAll("\n");
        const notes = if (name) |found| found.notes else &.{};
        for (notes) |note| try writer.print("    speaker's note {s}\n", .{note});
    }
    for (unit.notes) |note| try writer.print("    note {s}\n", .{note});
    for (unit.slots) |*slot| {
        try writer.print("    slot {s}: {s}\n", .{ slot.name, slot.type });
        for (slot.notes) |note| try writer.print("    slot's note {s}\n", .{note});
    }
    for (unit.header_notes) |note| try writer.print("    header's note {s}\n", .{note});
    for (unit.conditions) |condition| {
        try writer.print("    {t}", .{condition.kind});
        if (condition.text.len > 0) try writer.print(" {s}", .{condition.text});
        try writer.writeAll("\n");
    }
    if (unit.length_max > 0) try writer.print("    at most {d}\n", .{unit.length_max});
    if (unit.has_wrong_limit) try writer.writeAll("    a limit that is no number\n");
    if (unit.cue != none) {
        const table: story_cue_table.Table = .{ .linked = linked };
        try writer.print("    the cue plays {s}\n", .{plays(table.cue(unit.cue).word)});
    }
}

/// How often a cue plays, by the word after its name.
pub fn plays(word: story_cue_table.Word) []const u8 {
    return switch (word) {
        .none => "once a visit",
        .once => "once",
        .again => "again and again",
        .side => "at another cue's side, once a visit",
        .side_again => "at another cue's side, again and again",
    };
}
