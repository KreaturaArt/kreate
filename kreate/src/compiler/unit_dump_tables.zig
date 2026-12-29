//! The structure tables as text (unit_dump.zig): each table with its count, then one record a
//! line with its index. A record names its declaration by index and kind word (`decl 3`), or
//! `unnamed` when a syntax error left it none; a range is `start+count`; a code range is
//! written only once it holds code.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_builtins = @import("unit_builtins.zig");
const Unit = unit_module.Unit;
const Writer = std.Io.Writer;

pub fn write(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.items.len >= tables.enums.len or tables.enums.len > 0);
    try writer.print("variables {d}\n", .{tables.variables.len});
    for (tables.variables, 0..) |variable, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, variable.declaration);
        try write_code(writer, " value", variable.value);
        try writer.writeAll("\n");
    }
    try writer.print("enums {d}\n", .{tables.enums.len});
    for (tables.enums, 0..) |enumeration, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, enumeration.declaration);
        try write_range(writer, " items", enumeration.items);
        try writer.writeAll("\n");
    }
    try writer.print("items {d}\n", .{tables.items.len});
    for (tables.items, 0..) |item, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, item.declaration);
        try writer.print(" = {d}\n", .{item.value});
    }
    try write_functions(unit, writer);
    try writer.print("routines {d}\n", .{tables.routines.len});
    for (tables.routines, 0..) |routine, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, routine.declaration);
        try write_flags(writer, routine.flags);
        try writer.print(" parameters {d}", .{routine.parameters_count});
        try write_code(writer, " body", routine.body);
        try writer.writeAll("\n");
    }
    try write_cues(unit, writer);
    try write_areas(unit, writer);
    try write_answers(unit, writer);
    try write_messages(unit, writer);
    try write_sites(unit, writer);
    const code: unit_tables.CodeRange = .{
        .start = 0,
        .count = @intCast(unit.tables.code_opcodes.len),
    };
    try writer.print("code {d}\n", .{code.count});
    try write_instructions(unit, writer, code);
}

/// The instructions of `range`, one a line with its index: its opcode, then its operand.
pub fn write_instructions(
    unit: anytype,
    writer: *Writer,
    range: unit_tables.CodeRange,
) Writer.Error!void {
    assert(range.start + range.count <= unit.tables.code_opcodes.len);
    for (range.start..range.start + range.count) |index| {
        const byte = unit.tables.code_opcodes[index];
        const opcode = std.enums.fromInt(unit_instructions.Opcode, byte).?;
        const word = unit.tables.code_operands[index];
        try writer.print("  {d} {t}", .{ index, opcode });
        switch (unit_instructions.operand_kind(opcode)) {
            .none => assert(word == 0),
            .integer => try writer.print(" {d}", .{@as(i32, @bitCast(word))}),
            .decimal => try writer.print(" {d}", .{@as(f32, @bitCast(word))}),
            .string => {
                const text = unit.strings.get(@fromBackingInt(word));
                try writer.print(" \"{f}\"", .{std.zig.fmtString(text)});
            },
            // A linked story's operand names a target instead (story_linked.zig).
            .reference => if (@hasDecl(@TypeOf(unit.*), "write_target")) {
                try writer.writeAll(" ");
                try unit.write_target(writer, @bitCast(word));
            } else {
                try write_reference(unit, writer, word);
            },
            .count => try writer.print(" {d}", .{word}),
            .builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(word);
                const name = unit_builtins.builtins[call.builtin].name;
                try writer.print(" {s} {d}", .{ name, call.arguments });
            },
            .target => try writer.print(" to {d}", .{word}),
            .message, .ask, .site => try writer.print(" {d}", .{word}),
        }
        try writer.writeAll("\n");
    }
}

/// ` N a.b`: the reference and its path.
fn write_reference(unit: anytype, writer: *Writer, index: u32) Writer.Error!void {
    assert(index < unit.references.len);
    const reference = unit.references[index];
    try writer.print(" {d} ", .{index});
    const names = unit.reference_names[reference.names_start..][0..reference.names_count];
    for (names, 0..) |name, position| {
        if (position > 0) try writer.writeAll(".");
        try writer.writeAll(unit.strings.get(name));
    }
}

fn write_functions(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.functions.len <= std.math.maxInt(u32));
    try writer.print("functions {d}\n", .{tables.functions.len});
    for (tables.functions, 0..) |function, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, function.declaration);
        try write_flags(writer, function.flags);
        try writer.print(" parameters {d}", .{function.parameters_count});
        if (function.flags.table) try write_range(writer, " arms", function.arms);
        try write_code(writer, " value", function.value);
        try writer.writeAll("\n");
    }
    try writer.print("arms {d}\n", .{tables.arms.len});
    for (tables.arms, 0..) |arm, index| {
        try writer.print("  {d}", .{index});
        try write_position(unit, writer, arm.position);
        try write_code(writer, " condition", arm.condition);
        try write_code(writer, " value", arm.value);
        try writer.writeAll("\n");
    }
}

fn write_cues(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.cues.len <= std.math.maxInt(u32));
    try writer.print("cues {d}\n", .{tables.cues.len});
    for (tables.cues, 0..) |cue, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, cue.declaration);
        try write_flags(writer, cue.flags);
        try write_range(writer, " conditions", cue.conditions);
        try write_range(writer, " offers", cue.offers);
        try write_code(writer, " rows", cue.rows);
        try writer.writeAll("\n");
    }
    try writer.print("options {d}\n", .{tables.options.len});
    for (tables.options, 0..) |option, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, option.declaration);
        try write_position(unit, writer, option.position);
        try write_flags(writer, option.flags);
        try write_range(writer, " conditions", option.conditions);
        try write_message(writer, " title", option.title);
        if (option.title_source != unit_module.empty_string) {
            const source = unit.strings.get(option.title_source);
            try writer.print(" source \"{f}\"", .{std.zig.fmtString(source)});
        }
        try write_code(writer, " refusal", option.refusal);
        try write_code(writer, " rows", option.rows);
        try writer.writeAll("\n");
    }
    try writer.print("asks {d}\n", .{tables.asks.len});
    for (tables.asks, 0..) |ask, index| {
        try writer.print("  {d}", .{index});
        try write_position(unit, writer, ask.position);
        try write_range(writer, " offers", ask.offers);
        try writer.writeAll("\n");
    }
    try write_offers(unit, writer);
}

fn write_offers(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.offers.len <= std.math.maxInt(u32));
    try writer.print("offers {d}\n", .{tables.offers.len});
    for (tables.offers, 0..) |offer, index| {
        try writer.print("  {d} {t} {d}\n", .{ index, offer.kind_of(), offer.index });
    }
    try writer.print("conditions {d}\n", .{tables.conditions.len});
    for (tables.conditions, 0..) |condition, index| {
        try writer.print("  {d} {t}", .{ index, condition.kind_of() });
        try write_position(unit, writer, condition.position);
        try write_code(writer, " expression", condition.code);
        try writer.writeAll("\n");
    }
}

fn write_areas(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.areas.len <= std.math.maxInt(u32));
    try writer.print("areas {d}\n", .{tables.areas.len});
    for (tables.areas, 0..) |area, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, area.declaration);
        try write_flags(writer, area.flags);
        try write_range(writer, " variables", area.variables);
        try write_range(writer, " cues", area.cues);
        try writer.writeAll("\n");
    }
    try writer.print("characters {d}\n", .{tables.characters.len});
    for (tables.characters, 0..) |character, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, character.declaration);
        if (character.actor != unit_tables.no_record) {
            try writer.print(" actor {d}", .{character.actor});
        }
        try write_range(writer, " variables", character.variables);
        try write_range(writer, " answers", character.answers);
        try write_range(writer, " cues", character.cues);
        try write_message(writer, " name", character.name);
        try writer.writeAll("\n");
    }
    try writer.print("actors {d}\n", .{tables.actors.len});
    for (tables.actors, 0..) |actor, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, actor.declaration);
        const handle = unit.strings.get(actor.handle);
        try writer.print(" handle \"{f}\"", .{std.zig.fmtString(handle)});
        if (actor.character != unit_tables.no_record) {
            try writer.print(" of character {d}", .{actor.character});
        }
        try writer.writeAll("\n");
    }
}

fn write_answers(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.answers.len <= std.math.maxInt(u32));
    try writer.print("answers {d}\n", .{tables.answers.len});
    for (tables.answers, 0..) |answer, index| {
        try writer.print("  {d} ", .{index});
        try write_declaration(unit, writer, answer.declaration);
        try writer.print(" event {d}", .{answer.event.to_int()});
        if (!answer.key.is_none()) try writer.print(" key {d}", .{answer.key.to_int()});
        if (!answer.key_item.is_none()) try writer.print(", {d}", .{answer.key_item.to_int()});
        try write_range(writer, " areas", answer.areas);
        try writer.writeAll("\n");
    }
    try writer.print("answer areas {d}\n", .{tables.answer_areas.len});
    for (tables.answer_areas, 0..) |area, index| {
        try writer.print("  {d} reference {d}\n", .{ index, area.to_int() });
    }
    try writer.print("story tags {d}\n", .{tables.story_tags.len});
    for (tables.story_tags, 0..) |tag, index| {
        try writer.print("  {d}", .{index});
        try write_position(unit, writer, tag.position);
        try write_message(writer, " text", tag.message);
        try writer.writeAll("\n");
    }
    try writer.print("story notes {d}\n", .{tables.story_notes.len});
    for (tables.story_notes, 0..) |note, index| {
        try writer.print("  {d}", .{index});
        try write_position(unit, writer, note.position);
        const text = unit.strings.get(note.text);
        try writer.print(" \"{f}\"\n", .{std.zig.fmtString(text)});
    }
}

/// ` label message N`, unless there is no message.
fn write_message(writer: *Writer, label: []const u8, message: u32) Writer.Error!void {
    assert(label.len > 0);
    if (message == unit_tables.no_record) return;
    try writer.print("{s} message {d}", .{ label, message });
}

fn write_sites(unit: anytype, writer: *Writer) Writer.Error!void {
    const sites = unit.tables.variation_sites;
    try writer.print("variation sites {d}\n", .{sites.len});
    for (sites, 0..) |site, index| {
        const name = unit_builtins.builtins[site.builtin].name;
        try writer.print("  {d} {s} choices {d} holder ", .{ index, name, site.choices });
        try write_declaration(unit, writer, site.holder);
        try writer.writeAll("\n");
    }
}

pub fn write_messages(unit: anytype, writer: *Writer) Writer.Error!void {
    const tables = &unit.tables;
    assert(tables.messages.len <= std.math.maxInt(u32));
    try writer.print("messages {d}\n", .{tables.messages.len});
    for (tables.messages, 0..) |message, index| {
        try writer.print("  {d} {t}", .{ index, message.kind_of() });
        try write_position(unit, writer, message.position);
        if (!message.speaker.is_none()) {
            try writer.print(" speaker {d}", .{message.speaker.to_int()});
        }
        if (message.tone != unit_module.empty_string) {
            try writer.print(" tone \"{s}\"", .{unit.strings.get(message.tone)});
        }
        try write_range(writer, " pieces", message.pieces);
        try write_range(writer, " tags", message.tags);
        try write_range(writer, " notes", message.notes);
        if (!message.owner.is_none()) {
            try writer.writeAll(" owner ");
            try write_declaration(unit, writer, message.owner);
        }
        try writer.writeAll("\n");
    }
    try writer.print("message pieces {d}\n", .{tables.message_pieces.len});
    for (tables.message_pieces, 0..) |piece, index| {
        try writer.print("  {d} {t}", .{ index, piece.kind_of() });
        if (piece.text != unit_module.empty_string) {
            const text = unit.strings.get(piece.text);
            try writer.print(" \"{f}\"", .{std.zig.fmtString(text)});
        }
        if (piece.kind_of() == .form_builtin) {
            const call: unit_instructions.BuiltinCall = @bitCast(piece.builtin);
            const name = unit_builtins.builtins[call.builtin].name;
            try writer.print(" {s} {d}", .{ name, call.arguments });
        }
        if (piece.site != unit_tables.no_record) try writer.print(" site {d}", .{piece.site});
        try write_code(writer, "", piece.code);
        try writer.writeAll("\n");
    }

    try writer.print("notes {d}\n", .{tables.notes.len});
    for (tables.notes, 0..) |note, index| {
        try writer.print("  {d} \"{f}\"\n", .{ index, std.zig.fmtString(unit.strings.get(note)) });
    }
}

/// The names of the flags that are set, each after a space.
fn write_flags(writer: *Writer, flags: anytype) Writer.Error!void {
    const Flags = @TypeOf(flags);
    comptime assert(@typeInfo(Flags).@"struct".layout == .@"packed");
    inline for (@typeInfo(Flags).@"struct".field_names) |name| {
        if (comptime !std.mem.eql(u8, name, "unused")) {
            if (@field(flags, name)) try writer.print(" {s}", .{name});
        }
    }
}

/// ` at line:column`.
fn write_position(
    unit: anytype,
    writer: *Writer,
    index: unit_module.PositionIndex,
) Writer.Error!void {
    const position = unit.position(index);
    assert(position.line >= 1);
    try writer.print(" at {d}:{d}", .{ position.line, position.column });
}

/// `decl N "name"`, or `unnamed`.
fn write_declaration(
    unit: anytype,
    writer: *Writer,
    declaration: unit_module.DeclarationIndex,
) Writer.Error!void {
    if (declaration.is_none()) return writer.writeAll("unnamed");
    assert(declaration.to_int() < unit.declarations.len);
    const name = unit.strings.get(unit.declarations[declaration.to_int()].name);
    try writer.print("decl {d} \"{f}\"", .{ declaration.to_int(), std.zig.fmtString(name) });
}

fn write_range(writer: *Writer, label: []const u8, range: unit_tables.Range) Writer.Error!void {
    assert(label.len > 0);
    try writer.print("{s} {d}+{d}", .{ label, range.start, range.count });
}

fn write_code(
    writer: *Writer,
    label: []const u8,
    range: unit_tables.CodeRange,
) Writer.Error!void {
    assert(label.len == 0 or label[0] == ' ');
    if (range.is_empty()) return;
    try writer.print("{s} code {d}+{d}", .{ label, range.start, range.count });
}
