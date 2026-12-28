//! The cue table (spec §11.1.6, M3.2.8), read from a linked story: per area, its cues in
//! written order, each with its word, its `needs` lines and its options and joins, each
//! option with its `needs` and `wants`; and the answer lines, each with its areas in order.
//! Every entry has its place in the sources, a file, a line and a column, and the linked
//! story carries no source text: a host that has the sources, the editor or `kreate check`,
//! reads a line's text from its place. An editor builds a board or a form from the table;
//! a debugger shows why a cue was or wasn't playable, and why an area of a line was skipped.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const story_tree = @import("story_tree.zig");
const story_linked = @import("story_linked.zig");
const story_resolve = @import("story_resolve.zig");
const story_state_keys = @import("story_state_keys.zig");

const Linked = story_linked.Linked;
const Range = unit_tables.Range;
const Target = core.code.Target;
const PositionIndex = unit_module.PositionIndex;
const Writer = std.Io.Writer;
const none = story_tree.none;

/// Where an entry stands in the sources.
pub const Place = struct {
    /// In the linked story's files.
    file: u32,
    line: u32,
    column: u32,
};

/// How often a cue's rows run (§4.7).
pub const Word = enum { none, once, again, side, side_again };

pub const Area = struct {
    declaration: u32,
    bark: bool,
    place: Place,
    /// In the cues table.
    cues: Range,
};

pub const Cue = struct {
    declaration: u32,
    word: Word,
    place: Place,
    /// Its `needs` lines, in the conditions table.
    conditions: Range,
    /// Its options and joins, in the offers table.
    offers: Range,
};

pub const Condition = struct {
    kind: unit_tables.ConditionKind,
    place: Place,
};

pub const Offer = union(enum) {
    option: Option,
    /// A `with` join: the side cue it joins, a cue's record, or `none` where its path names
    /// none.
    join: u32,
};

pub const Option = struct {
    /// Its name's declaration, or `none` for an unnamed option.
    declaration: u32,
    say: bool,
    /// A fallback has no title.
    title: bool,
    place: Place,
    /// Its `needs` and `wants` lines, in the conditions table.
    conditions: Range,
};

pub const Answer = struct {
    declaration: u32,
    event: story_resolve.Event,
    /// What its key and the item after it name, each `null` when absent.
    key: ?Target,
    key_item: ?Target,
    place: Place,
    /// Its areas, in written order, in the answer areas table: each a reference.
    areas: Range,
};

/// The cue table of `linked`, read as it is asked.
pub const Table = struct {
    linked: *const Linked,

    pub fn areas_count(table: Table) u32 {
        return @intCast(table.linked.tables.areas.len);
    }

    pub fn answers_count(table: Table) u32 {
        return @intCast(table.linked.tables.answers.len);
    }

    pub fn area(table: Table, record: u32) Area {
        const found = table.linked.tables.areas[record];
        const declaration = found.declaration.to_int();
        return .{
            .declaration = declaration,
            .bark = found.flags.bark,
            .place = table.declaration_place(declaration),
            .cues = found.cues,
        };
    }

    pub fn cue(table: Table, record: u32) Cue {
        const found = table.linked.tables.cues[record];
        const flags = found.flags;
        const declaration = found.declaration.to_int();
        const word: Word = if (flags.side)
            (if (flags.again) .side_again else .side)
        else if (flags.once) .once else if (flags.again) .again else .none;
        return .{
            .declaration = declaration,
            .word = word,
            .place = table.declaration_place(declaration),
            .conditions = found.conditions,
            .offers = found.offers,
        };
    }

    pub fn condition(table: Table, record: u32) Condition {
        const found = table.linked.tables.conditions[record];
        return .{ .kind = found.kind_of(), .place = table.position_place(found.position) };
    }

    pub fn offer(table: Table, record: u32) Offer {
        const linked = table.linked;
        const found = linked.tables.offers[record];
        switch (found.kind_of()) {
            .join => {
                const target = linked.targets[found.index];
                return .{ .join = if (target.kind == .cue) target.index else none };
            },
            .option => {
                const option = linked.tables.options[found.index];
                return .{ .option = .{
                    .declaration = if (option.declaration.is_none())
                        none
                    else
                        option.declaration.to_int(),
                    .say = option.flags.say,
                    .title = option.flags.title,
                    .place = table.position_place(option.position),
                    .conditions = option.conditions,
                } };
            },
        }
    }

    pub fn answer(table: Table, record: u32) Answer {
        const linked = table.linked;
        const found = linked.tables.answers[record];
        const event = linked.targets[found.event.to_int()];
        assert(event.kind == .event);
        const declaration = found.declaration.to_int();
        return .{
            .declaration = declaration,
            .event = @fromBackingInt(@intCast(event.index)),
            .key = if (found.key.is_none()) null else linked.targets[found.key.to_int()],
            .key_item = if (found.key_item.is_none())
                null
            else
                linked.targets[found.key_item.to_int()],
            .place = table.declaration_place(declaration),
            .areas = found.areas,
        };
    }

    /// The area record an answer's area reference `reference` names, or `none`.
    pub fn answer_area(table: Table, reference: u32) u32 {
        const linked = table.linked;
        const target = linked.targets[linked.tables.answer_areas[reference].to_int()];
        return if (target.kind == .area) target.index else none;
    }

    pub fn declaration_place(table: Table, declaration: u32) Place {
        const found = table.linked.tree.declarations[declaration];
        assert(found.place.line >= 1);
        return .{ .file = found.file, .line = found.place.line, .column = found.place.column };
    }

    /// The place of a unit's position: the file of the unit whose positions hold it.
    pub fn position_place(table: Table, index: PositionIndex) Place {
        const linked = table.linked;
        const position = linked.position(index);
        const file = for (linked.units) |unit| {
            const range = unit.positions;
            if (index.to_int() >= range.start and index.to_int() < range.start + range.count) {
                break unit.file;
            }
        } else unreachable;
        return .{ .file = file, .line = position.line, .column = position.column };
    }
};

/// The cue table as text, an entry a line, for goldens and `kreate check`.
pub fn write_table(linked: *const Linked, writer: *Writer) Writer.Error!void {
    const table: Table = .{ .linked = linked };
    assert(linked.targets.len == linked.references.len);
    for (0..table.areas_count()) |record| {
        const found = table.area(@intCast(record));
        try writer.writeAll(if (found.bark) "area bark " else "area ");
        try write_path(linked, writer, found.declaration);
        try write_place(linked, writer, found.place);
        for (found.cues.start..found.cues.start + found.cues.count) |cue_record| {
            try write_cue(table, writer, @intCast(cue_record));
        }
    }
    for (0..table.answers_count()) |record| {
        try write_answer(table, writer, @intCast(record));
    }
}

fn write_cue(table: Table, writer: *Writer, record: u32) Writer.Error!void {
    const linked = table.linked;
    const found = table.cue(record);
    try writer.writeAll("  cue ");
    try writer.writeAll(linked.tree.strings.get(linked.tree.declarations[found.declaration].name));
    if (found.word != .none) try writer.print(" {s}", .{word_text(found.word)});
    try write_place(linked, writer, found.place);
    try write_conditions(table, writer, found.conditions, "    ");
    for (found.offers.start..found.offers.start + found.offers.count) |offer_record| {
        switch (table.offer(@intCast(offer_record))) {
            .join => |cue_record| {
                try writer.writeAll("    with ");
                if (cue_record == none) {
                    try writer.writeAll("none\n");
                } else {
                    const declaration = linked.tables.cues[cue_record].declaration.to_int();
                    try write_path(linked, writer, declaration);
                    try writer.writeAll("\n");
                }
            },
            .option => |option| {
                try writer.writeAll(if (option.say) "    say" else "    do");
                if (option.declaration != none) {
                    const name = linked.tree.declarations[option.declaration].name;
                    try writer.print(" {s}", .{linked.tree.strings.get(name)});
                }
                if (!option.title) try writer.writeAll(" fallback");
                try write_place(linked, writer, option.place);
                try write_conditions(table, writer, option.conditions, "      ");
            },
        }
    }
}

fn word_text(word: Word) []const u8 {
    return switch (word) {
        .none => unreachable,
        .once => "once",
        .again => "again",
        .side => "side",
        .side_again => "side again",
    };
}

fn write_conditions(
    table: Table,
    writer: *Writer,
    conditions: Range,
    indent: []const u8,
) Writer.Error!void {
    assert(indent.len > 0);
    for (conditions.start..conditions.start + conditions.count) |record| {
        const found = table.condition(@intCast(record));
        try writer.print("{s}{t}", .{ indent, found.kind });
        try write_place(table.linked, writer, found.place);
    }
}

fn write_answer(table: Table, writer: *Writer, record: u32) Writer.Error!void {
    const linked = table.linked;
    const found = table.answer(record);
    try writer.print("on {t}", .{found.event});
    if (found.key) |key| {
        try writer.writeAll("(");
        try write_key(linked, writer, key);
        if (found.key_item) |item| {
            try writer.writeAll(", ");
            try write_key(linked, writer, item);
        }
        try writer.writeAll(")");
    }
    // A character's own line: the character is its subject (§4.11.1).
    const scope = linked.tree.declarations[found.declaration].scope;
    if (scope != none) {
        try writer.writeAll(" in ");
        try write_path(linked, writer, scope);
    }
    try write_place(linked, writer, found.place);
    for (found.areas.start..found.areas.start + found.areas.count) |reference| {
        const area_record = table.answer_area(@intCast(reference));
        try writer.writeAll("  area ");
        if (area_record == none) {
            try writer.writeAll("none\n");
            continue;
        }
        try write_path(linked, writer, linked.tables.areas[area_record].declaration.to_int());
        try writer.writeAll("\n");
    }
}

/// An answer line's key: an actor's or a character's path, an item `.x` or an enum.
fn write_key(linked: *const Linked, writer: *Writer, key: Target) Writer.Error!void {
    const tables = &linked.tables;
    const declaration: u32 = switch (key.kind) {
        .item, .@"enum" => key.index,
        .character => tables.characters[key.index].declaration.to_int(),
        .actor => tables.actors[key.index].declaration.to_int(),
        // A line that links has keys of these kinds only.
        else => unreachable,
    };
    if (key.kind == .item) try writer.writeAll(".");
    if (key.kind == .item or key.kind == .@"enum") {
        const name = linked.tree.declarations[declaration].name;
        return writer.writeAll(linked.tree.strings.get(name));
    }
    try write_path(linked, writer, declaration);
}

pub fn write_path(linked: *const Linked, writer: *Writer, declaration: u32) Writer.Error!void {
    assert(declaration < linked.tree.declarations.len);
    const path: story_state_keys.Path = .of(&linked.tree, declaration);
    try path.write(&linked.tree, writer);
}

/// ` at story.krt:3:5` and the line's end.
pub fn write_place(linked: *const Linked, writer: *Writer, place: Place) Writer.Error!void {
    assert(place.file < linked.files.len);
    const path = linked.files[place.file].path;
    try writer.print(" at {s}:{d}:{d}\n", .{ path, place.line, place.column });
}
