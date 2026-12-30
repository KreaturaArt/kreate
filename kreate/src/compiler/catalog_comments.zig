//! What a catalog says of a text to its translator (spec §10.4), a line each: whose it is and
//! which of the owner's texts, how often its cue plays, who speaks it, when it shows, how long
//! it may be, the writer's notes, and the slots of a text template.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const languages = @import("core").languages;
const catalog_text = @import("catalog_text.zig");
const grammar_units = @import("grammar_units.zig");
const line_lock = @import("line_lock.zig");
const printed_items = @import("printed_items.zig");
const story_cue_table = @import("story_cue_table.zig");
const story_linked = @import("story_linked.zig");
const translation_units = @import("translation_units.zig");

const Condition = translation_units.Condition;
const Language = languages.Language;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const none = translation_units.none;

/// Before the fingerprint of a source that an entry's text alone isn't (`needs_fingerprint` of
/// catalog.zig): a plural's (spec §10.2.1), and that of a value of language data (§10.2.5).
pub const fingerprint_key = "fingerprint: ";

pub fn fingerprint_text(arena: Allocator, fingerprint: u32) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, fingerprint_key ++ "{x:0>8}", .{fingerprint});
}

const separator = " › ";

/// Of the lines that print an item.
const printers_shown_max = 3;

const Lines = struct {
    arena: Allocator,
    list: std.ArrayList([]const u8) = .empty,

    fn add(
        lines: *Lines,
        comptime format: []const u8,
        arguments: anytype,
    ) Allocator.Error!void {
        const text = try std.fmt.allocPrint(lines.arena, format, arguments);
        // A data text may have several lines.
        var parts = std.mem.splitScalar(u8, text, '\n');
        while (parts.next()) |part| {
            try lines.list.append(lines.arena, std.mem.trimEnd(u8, part, " \r"));
        }
        assert(lines.list.items.len > 0);
    }

    /// A note may go on over several lines.
    fn add_notes(
        lines: *Lines,
        what: []const u8,
        notes: []const []const u8,
    ) Allocator.Error!void {
        assert(what.len > 0);
        for (notes, 0..) |note, index| {
            if (index == 0) {
                try lines.add("{s}: {s}", .{ what, note });
            } else {
                try lines.add("  {s}", .{note});
            }
        }
    }
};

/// The comments on `unit`, one of `units`; `plural` is the line as two texts, if it is.
pub fn of(
    arena: Allocator,
    units: *const Units,
    unit: *const Unit,
    plural: ?*const catalog_text.Plural,
) Allocator.Error![]const []const u8 {
    assert(unit.place >= 1 and unit.place <= unit.owner_units);
    var lines: Lines = .{ .arena = arena };
    try lines.add("{s} · {t} {d} of {d}{s}{s}", .{
        try trail_of(arena, unit.owner),
        unit.kind,
        unit.place,
        unit.owner_units,
        if (unit.field.len > 0) " · " else "",
        unit.field,
    });
    if (unit.cue != none) {
        const table: story_cue_table.Table = .{ .linked = units.linked };
        const word = table.cue(unit.cue).word;
        try lines.add("the cue plays {s}", .{translation_units.plays(word)});
    }
    if (unit.speaker != none) try add_speaker(&lines, units, unit);
    try add_conditions(&lines, unit.conditions);
    if (unit.length_max > 0) try lines.add("at most {d} characters", .{unit.length_max});
    const holder = if (unit.cue != none) "note on the cue" else "note on the routine";
    try lines.add_notes(holder, unit.header_notes);
    try lines.add_notes("note", unit.notes);
    for (unit.slots) |*slot| {
        const what = try std.fmt.allocPrint(arena, "slot {s} ({s})", .{ slot.name, slot.type });
        if (slot.notes.len == 0) try lines.add("{s}", .{what});
        try lines.add_notes(what, slot.notes);
    }
    if (plural) |found| try lines.add("one text for each form of {s}", .{found.head});
    if (unit.kind == .plural) try add_forms(&lines, units.linked.source_language(), unit.forms);
    if (plural != null or unit.kind == .plural) {
        try lines.add("{s}", .{try fingerprint_text(arena, unit.fingerprint)});
    }
    return lines.list.items;
}

/// The comments on `item`, which prints in a line of `units` as its name in the language.
pub fn of_item(
    arena: Allocator,
    units: *const Units,
    unit_lines: []const *const line_lock.Line,
    item: *const printed_items.Item,
) Allocator.Error![]const []const u8 {
    assert(item.units.len > 0);
    var lines: Lines = .{ .arena = arena };
    const tree = &units.linked.tree;
    const enum_name = tree.strings.get(tree.declarations[item.enum_declaration].name);
    try lines.add("an item of {s}, as it prints in a text", .{enum_name});
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena, "printed by");
    const shown = @min(item.units.len, printers_shown_max);
    for (item.units[0..shown], 0..) |unit, index| {
        try text.appendSlice(arena, if (index == 0) " " else ", ");
        try text.appendSlice(arena, unit_lines[unit].id.text());
    }
    if (item.units.len > shown) try text.appendSlice(arena, ", …");
    try lines.add("{s}", .{text.items});
    return lines.list.items;
}

/// The comments on `unit`, a value of `source`.
pub fn of_grammar(
    arena: Allocator,
    source: *const grammar_units.Entry,
    unit: *const grammar_units.Unit,
) Allocator.Error![]const []const u8 {
    assert(unit.about.len > 0);
    var lines: Lines = .{ .arena = arena };
    try lines.add("{s} · language data", .{try trail_of(arena, source.path)});
    try lines.add("{s}", .{unit.about});
    try lines.add_notes("note", unit.notes);
    try lines.add("{s}", .{try fingerprint_text(arena, source.fingerprint)});
    return lines.list.items;
}

/// `market › square › quarrel`. A quoted name keeps its dots.
fn trail_of(arena: Allocator, owner: []const u8) Allocator.Error![]const u8 {
    if (owner.len == 0) return "the story";
    var trail: std.ArrayList(u8) = .empty;
    var is_quoted = false;
    var is_escaped = false;
    for (owner) |byte| {
        if (byte == '.' and !is_quoted) {
            try trail.appendSlice(arena, separator);
            continue;
        }
        if (byte == '"' and !is_escaped) is_quoted = !is_quoted;
        is_escaped = byte == '\\' and !is_escaped;
        try trail.append(arena, byte);
    }
    assert(trail.items.len >= owner.len);
    return trail.items;
}

fn add_speaker(lines: *Lines, units: *const Units, unit: *const Unit) Allocator.Error!void {
    const linked = units.linked;
    const name = units.character_name(unit.speaker);
    // A character without a name on the screen is known by its path.
    const shown = if (name) |found| found.forms[0] else path: {
        const declaration = linked.tables.characters[unit.speaker].declaration.to_int();
        var path: std.Io.Writer.Allocating = .init(lines.arena);
        story_cue_table.write_path(linked, &path.writer, declaration) catch
            return error.OutOfMemory;
        break :path path.written();
    };
    assert(shown.len > 0);
    if (unit.tone.len == 0) {
        try lines.add("spoken by {s}", .{shown});
    } else {
        try lines.add("spoken by {s} ({s})", .{ shown, unit.tone });
    }
    const found = name orelse return;
    try lines.add_notes(try std.fmt.allocPrint(lines.arena, "note on {s}", .{shown}), found.notes);
}

fn add_conditions(lines: *Lines, conditions: []const Condition) Allocator.Error!void {
    for (conditions, 0..) |condition, index| {
        switch (condition.kind) {
            .needs, .@"if" => try lines.add("shows if {s}", .{condition.text}),
            .unless => try lines.add("shows unless {s}", .{condition.text}),
            .wants => if (is_refused(conditions[index..])) {
                try lines.add("shows when the option is refused, as it wants {s}", .{
                    condition.text,
                });
            } else {
                try lines.add("shows if {s}", .{condition.text});
            },
            .refused => if (index == 0 or conditions[index - 1].kind != .wants) {
                try lines.add("shows when the option is refused", .{});
            },
            .one_of => try lines.add("one of several, {s} ({s})", .{
                turn_of(condition.text),
                condition.text,
            }),
        }
    }
}

/// Whether the `wants` lines that `conditions` start with are the ones whose refusal it is.
fn is_refused(conditions: []const Condition) bool {
    assert(conditions[0].kind == .wants);
    for (conditions) |condition| {
        if (condition.kind != .wants) return condition.kind == .refused;
    }
    return false;
}

/// Which of a variation's choices shows, by its built-in.
fn turn_of(variation: []const u8) []const u8 {
    const turns = [_][2][]const u8{
        .{ "@stopping", "in order, then the last again" },
        .{ "@cycle", "in turn" },
        .{ "@shuffle", "in any order" },
        .{ "@once", "in order, each once" },
    };
    for (turns) |turn| {
        if (std.mem.eql(u8, variation, turn[0])) return turn[1];
    }
    // The story it is of has no other built-in there.
    unreachable;
}

/// The forms of a data plural, when a catalog can't show them all as its two texts.
fn add_forms(lines: *Lines, source: Language, forms: []const []const u8) Allocator.Error!void {
    if (forms.len <= catalog_text.forms_count) return;
    var categories = source.categories().iterator();
    for (forms) |form| {
        const category = categories.next() orelse return;
        try lines.add("{t}: {s}", .{ category, form });
    }
}
