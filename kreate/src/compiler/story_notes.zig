//! The information list (spec §13.2 "Not errors", §12.5.2, M3.2.9), read from a linked
//! story: what the dock and `kreate check` list besides the diagnostics. TigerStyle allows
//! no warnings, so none of these stops a link; each is a note a writer reads, or dismisses.
//!
//! - An item of a `happen` enum that no line answers: an enum is one once an `on happen`
//!   line names it or one of its items.
//! - An actor, a character's or a prop, that no `on` line names; a character without
//!   `actor`, which is offstage.
//! - An area a run can end in by running out (§8.10.3): one with no `again` cue. A bark
//!   area's run ends after its bark, an event area's after its pick, so neither is noted.
//! - A cue or an `ask` that can trap the player (§8.5.5): it offers titled options, and each
//!   has a `wants` line, so all can be greyed at once with no exit. A cue's menu holds the
//!   options of the side cues it joins.
//! - The extern routines and functions, for a host's binding to say which are unbound
//!   (§11.3.3).
//! - An event area (`@event`) that no `kreate: area` value of any data file names.
//! - A path into data whose value is null as shipped: reading it is a run-time error, until the
//!   game gives it a value (§11.1.9).

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const unit_tables = @import("unit_tables.zig");
const story_tree = @import("story_tree.zig");
const story_linked = @import("story_linked.zig");
const story_resolve = @import("story_resolve.zig");
const story_cue_table = @import("story_cue_table.zig");

const Linked = story_linked.Linked;
const Tree = story_tree.Tree;
const Range = unit_tables.Range;
const Place = story_cue_table.Place;
const Table = story_cue_table.Table;
const Writer = std.Io.Writer;
const none = story_tree.none;
const no_record = unit_tables.no_record;

pub const Kind = enum {
    unanswered,
    unheard,
    offstage,
    runs_out,
    trap,
    extern_routine,
    extern_function,
    untabled,
    null_data,
};

pub const Note = struct {
    kind: Kind,
    /// What it is about: an item, a character, a prop, an area, a cue, a routine or a
    /// function; `none` for an `ask` and a path.
    declaration: u32,
    place: Place,
    /// The story's reference that is the path into data, or `none` for the other kinds.
    reference: u32 = none,
};

/// The marks `collect` keeps per declaration, in the caller's buffer.
const Mark = struct {
    /// An item a `happen` line names.
    const answered: u8 = 1 << 0;
    /// An enum a `happen` line names, or one of whose items it names.
    const event_enum: u8 = 1 << 1;
    /// An enum a `happen` line names itself: each of its items is answered.
    const answered_all: u8 = 1 << 2;
    /// A character or a prop an `on` line names.
    const heard: u8 = 1 << 3;
    /// An area a `kreate: area` value names.
    const tabled: u8 = 1 << 4;
};

/// How many notes `linked` may have: one per declaration, and a second per area, and one per
/// `ask` and path into data.
pub fn notes_count_max(linked: *const Linked) u32 {
    const tables = &linked.tables;
    const declared = linked.tree.declarations.len + tables.areas.len;
    return @intCast(declared + tables.asks.len + linked.paths.len);
}

const List = struct {
    notes: []Note,
    count: u32 = 0,

    fn push(list: *List, kind: Kind, declaration: u32, place: Place) void {
        assert(list.count < list.notes.len);
        list.notes[list.count] = .{ .kind = kind, .declaration = declaration, .place = place };
        list.count += 1;
    }
};

/// The notes of `linked`, by kind, each kind in the order of the tables, in `notes`, with
/// `marks` as scratch, a byte per declaration.
pub fn collect(linked: *const Linked, marks: []u8, notes: []Note) []const Note {
    assert(marks.len == linked.tree.declarations.len);
    assert(notes.len >= notes_count_max(linked));
    @memset(marks, 0);
    const table: Table = .{ .linked = linked };
    mark_answers(table, marks);
    mark_tables(linked, marks);
    var list: List = .{ .notes = notes };
    push_items(table, marks, &list);
    push_actors(table, marks, &list);
    push_areas(table, marks, &list);
    push_traps(table, &list);
    push_externs(table, &list);
    push_nulls(table, &list);
    assert(list.count <= notes_count_max(linked));
    return list.notes[0..list.count];
}

fn mark_answers(table: Table, marks: []u8) void {
    const tables = &table.linked.tables;
    const declarations = table.linked.tree.declarations;
    for (0..table.answers_count()) |record| {
        const found = table.answer(@intCast(record));
        const key = found.key orelse continue;
        switch (key.kind) {
            .character => marks[tables.characters[key.index].declaration.to_int()] |= Mark.heard,
            .actor => marks[tables.actors[key.index].declaration.to_int()] |= Mark.heard,
            .item => if (found.event == .happen) {
                const scope = declarations[key.index].scope;
                assert(scope != none and declarations[scope].kind == .@"enum");
                marks[key.index] |= Mark.answered;
                marks[scope] |= Mark.event_enum;
            },
            .@"enum" => if (found.event == .happen) {
                marks[key.index] |= Mark.event_enum | Mark.answered_all;
            },
            else => {},
        }
    }
}

/// Marks each area a `kreate: area` value of a data file names: the link resolved each.
fn mark_tables(linked: *const Linked, marks: []u8) void {
    const tree = &linked.tree;
    for (linked.documents.reads) |*maybe_read| {
        const read = if (maybe_read.*) |*it| it else continue;
        for (read.found.list()) |name| {
            if (name.kind != .area) continue;
            var buffer: [limits.text_value_bytes_max]u8 = undefined;
            const text = name.path_text(&read.document, &buffer);
            const target = story_resolve.find_path(tree, text) orelse continue;
            if (target.kind != .declaration) continue;
            const declaration = target.index;
            if (tree.declarations[declaration].kind != .area) continue;
            marks[declaration] |= Mark.tabled;
        }
    }
}

fn push_items(table: Table, marks: []const u8, list: *List) void {
    const declarations = table.linked.tree.declarations;
    for (declarations, 0..) |declaration, index| {
        if (declaration.kind != .item) continue;
        assert(declaration.scope != none);
        const enum_marks = marks[declaration.scope];
        if (enum_marks & Mark.event_enum == 0 or enum_marks & Mark.answered_all != 0) continue;
        if (marks[index] & Mark.answered != 0) continue;
        list.push(.unanswered, @intCast(index), table.declaration_place(@intCast(index)));
    }
}

/// The actors no `on` line names, then the characters without one. A character is named by
/// its own lines, or as a key.
fn push_actors(table: Table, marks: []const u8, list: *List) void {
    const tables = &table.linked.tables;
    for (tables.actors) |actor| {
        const declaration = if (actor.character == no_record)
            actor.declaration.to_int()
        else
            tables.characters[actor.character].declaration.to_int();
        const own_lines = actor.character != no_record and
            tables.characters[actor.character].answers.count > 0;
        if (own_lines or marks[declaration] & Mark.heard != 0) continue;
        list.push(.unheard, declaration, table.declaration_place(declaration));
    }
    for (tables.characters) |character| {
        if (character.actor != no_record) continue;
        const declaration = character.declaration.to_int();
        list.push(.offstage, declaration, table.declaration_place(declaration));
    }
}

/// The areas a run can end in by running out, then the event areas no data names.
fn push_areas(table: Table, marks: []const u8, list: *List) void {
    const tables = &table.linked.tables;
    for (tables.areas) |area| {
        // A bark ends after its bark, an event area's run after its pick (§4.6.3).
        if (area.flags.bark or area.flags.event) continue;
        const cues = tables.cues[area.cues.start..][0..area.cues.count];
        const again = for (cues) |cue| {
            if (cue.flags.again and !cue.flags.side) break true;
        } else false;
        if (again) continue;
        const declaration = area.declaration.to_int();
        list.push(.runs_out, declaration, table.declaration_place(declaration));
    }
    for (tables.areas) |area| {
        if (!area.flags.event) continue;
        const declaration = area.declaration.to_int();
        if (marks[declaration] & Mark.tabled != 0) continue;
        assert(table.linked.tree.declarations[declaration].kind == .area);
        list.push(.untabled, declaration, table.declaration_place(declaration));
    }
}

/// The cues, side cues aside, and the asks that can trap the player.
fn push_traps(table: Table, list: *List) void {
    const tables = &table.linked.tables;
    for (tables.cues) |cue| {
        if (cue.flags.side or !can_trap(table, cue.offers)) continue;
        const declaration = cue.declaration.to_int();
        list.push(.trap, declaration, table.declaration_place(declaration));
    }
    for (tables.asks) |ask| {
        if (!can_trap(table, ask.offers)) continue;
        list.push(.trap, none, table.position_place(ask.position));
    }
}

/// Whether a menu offers titled options, each with a `wants` line: the options of `offers`
/// and of the side cues it joins.
fn can_trap(table: Table, offers: Range) bool {
    const tables = &table.linked.tables;
    var titled: u32 = 0;
    var exits: u32 = 0;
    for (offers.start..offers.start + offers.count) |record| {
        switch (table.offer(@intCast(record))) {
            .option => count_option(table, @intCast(record), &titled, &exits),
            .join => |cue_record| {
                if (cue_record == none) continue;
                const joined = tables.cues[cue_record].offers;
                // A side cue joins no other: its own menu is options only.
                for (joined.start..joined.start + joined.count) |joined_record| {
                    if (table.offer(@intCast(joined_record)) != .option) continue;
                    count_option(table, @intCast(joined_record), &titled, &exits);
                }
            },
        }
    }
    assert(exits <= titled);
    return titled > 0 and exits == 0;
}

/// Counts the option of offer `record`, if it has a title, and as an exit if it has no
/// `wants` line.
fn count_option(table: Table, record: u32, titled: *u32, exits: *u32) void {
    const tables = &table.linked.tables;
    const offer = tables.offers[record];
    assert(offer.kind_of() == .option);
    const option = tables.options[offer.index];
    if (!option.flags.title) return;
    titled.* += 1;
    const conditions = tables.conditions[option.conditions.start..][0..option.conditions.count];
    for (conditions) |condition| {
        if (condition.kind_of() == .wants) return;
    }
    exits.* += 1;
}

fn push_externs(table: Table, list: *List) void {
    const tables = &table.linked.tables;
    for (tables.routines) |routine| {
        if (!routine.flags.@"extern") continue;
        const declaration = routine.declaration.to_int();
        list.push(.extern_routine, declaration, table.declaration_place(declaration));
    }
    for (tables.functions) |function| {
        if (!function.flags.@"extern") continue;
        const declaration = function.declaration.to_int();
        list.push(.extern_function, declaration, table.declaration_place(declaration));
    }
}

/// The paths into data whose value is null as shipped, where a value is read.
fn push_nulls(table: Table, list: *List) void {
    const linked = table.linked;
    assert(linked.targets.len == linked.references.len);
    for (linked.targets, linked.references, 0..) |target, reference, index| {
        if (target.kind != .path) continue;
        const form = reference.form_of();
        if (form != .value and form != .item) continue;
        if (!is_null(linked, linked.paths[target.index])) continue;
        assert(list.count < list.notes.len);
        list.notes[list.count] = .{
            .kind = .null_data,
            .declaration = none,
            .place = table.position_place(reference.position),
            .reference = @intCast(index),
        };
        list.count += 1;
    }
}

/// Whether the shipped data has null at the end of `path`, or before it. One from a parameter
/// or a variable isn't known.
fn is_null(linked: *const Linked, path: story_linked.Path) bool {
    if (path.start.kind != .data_file and path.start.kind != .item) return false;
    const end = path.end;
    if (end.data_file == none) return false;
    const read = if (linked.documents.reads[end.data_file]) |*read| read else return false;
    // A `?any` item that holds none is the empty set, not null (§3.6.4).
    const found = read.schema.types[end.type];
    if (found.tag == .any and found.optional and end.marker.kind == .item) return false;
    if (end.node != kreate_data.document.none) {
        return read.document.node(end.node).tag == .null;
    }
    // Every step had a name, so what isn't there was left out: null, but for a list or a map,
    // which reads as empty (§3.6.4).
    return found.optional or (found.tag != .slice and found.tag != .map);
}

/// What a summary counts together, and says of one and of more.
const Summed = struct { kinds: []const Kind, one: []const u8, more: []const u8 };

const summed = [_]Summed{
    .{
        .kinds = &.{.null_data},
        .one = "path to a null in the data",
        .more = "paths to a null in the data",
    },
    .{ .kinds = &.{.trap}, .one = "menu can trap the player", .more = "menus can trap the player" },
    .{
        .kinds = &.{.unanswered},
        .one = "event that no line answers",
        .more = "events that no line answers",
    },
    .{
        .kinds = &.{.untabled},
        .one = "event area that no data names",
        .more = "event areas that no data names",
    },
    .{
        .kinds = &.{.unheard},
        .one = "actor that no 'on' line names",
        .more = "actors that no 'on' line names",
    },
    .{
        .kinds = &.{.runs_out},
        .one = "area where a run can run out",
        .more = "areas where a run can run out",
    },
    .{ .kinds = &.{.offstage}, .one = "character offstage", .more = "characters offstage" },
    .{
        .kinds = &.{ .extern_routine, .extern_function },
        .one = "extern for the host to bind",
        .more = "externs for the host to bind",
    },
};

comptime {
    // Each kind is in one of them.
    var count: u32 = 0;
    for (summed) |sum| count += sum.kinds.len;
    assert(count == std.enums.values(Kind).len);
}

/// How many notes there are of what, in one line; nothing without a note.
pub fn write_summary(notes: []const Note, writer: *Writer) Writer.Error!void {
    if (notes.len == 0) return;
    var left: usize = notes.len;
    for (summed) |sum| {
        var count: u32 = 0;
        for (notes) |note| {
            if (std.mem.findScalar(Kind, sum.kinds, note.kind) != null) count += 1;
        }
        if (count == 0) continue;
        if (left < notes.len) try writer.writeAll("; ");
        try writer.print("{d} {s}", .{ count, if (count == 1) sum.one else sum.more });
        left -= count;
    }
    assert(left == 0);
    try writer.writeAll(" (--notes lists them)\n");
}

/// The notes as text, a note a line, for goldens and `kreate check --notes`.
pub fn write_notes(
    linked: *const Linked,
    notes: []const Note,
    writer: *Writer,
) Writer.Error!void {
    assert(notes.len <= notes_count_max(linked));
    for (notes) |note| {
        try write_note(linked, note, writer);
        try story_cue_table.write_place(linked, writer, note.place);
    }
}

/// A note without its place.
pub fn write_note(linked: *const Linked, note: Note, writer: *Writer) Writer.Error!void {
    const tree = &linked.tree;
    assert(note.declaration != none or note.kind == .trap or note.kind == .null_data);
    assert((note.reference != none) == (note.kind == .null_data));
    switch (note.kind) {
        .unanswered => {
            const item = tree.declarations[note.declaration];
            try writer.print("no line answers .{s} of ", .{tree.strings.get(item.name)});
            try story_cue_table.write_path(linked, writer, item.scope);
        },
        .unheard => {
            const kind = tree.declarations[note.declaration].kind;
            try writer.print("no 'on' line names the {s} ", .{switch (kind) {
                .character => "character",
                else => "prop",
            }});
            try story_cue_table.write_path(linked, writer, note.declaration);
        },
        .offstage => {
            try writer.writeAll("the character ");
            try story_cue_table.write_path(linked, writer, note.declaration);
            try writer.writeAll(" has no actor: it is offstage");
        },
        .runs_out => {
            try writer.writeAll("a run can end in ");
            try story_cue_table.write_path(linked, writer, note.declaration);
            try writer.writeAll(" by running out: it has no 'again' cue");
        },
        .trap => {
            if (note.declaration == none) {
                try writer.writeAll("an ask");
            } else {
                try writer.writeAll("the cue ");
                try story_cue_table.write_path(linked, writer, note.declaration);
            }
            try writer.writeAll(" can trap the player: each titled option has 'wants'");
        },
        .extern_routine, .extern_function => {
            const noun = if (note.kind == .extern_routine) "routine" else "function";
            try writer.print("the host binds the extern {s} ", .{noun});
            try story_cue_table.write_path(linked, writer, note.declaration);
        },
        .untabled => {
            try writer.writeAll("no 'kreate: area' value names the event area ");
            try story_cue_table.write_path(linked, writer, note.declaration);
        },
        .null_data => {
            const reference = linked.references[note.reference];
            const names = linked.reference_names[reference.names_start..];
            const is_item = reference.form_of() == .item;
            for (names[0..reference.names_count], 0..) |name, position| {
                if (position > 0 or is_item) try writer.writeAll(".");
                try writer.writeAll(linked.strings.get(name));
            }
            try writer.writeAll(" is null until the game gives it a value");
        },
    }
}
