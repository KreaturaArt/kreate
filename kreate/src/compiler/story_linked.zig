//! The linked story (spec §11.3): one immutable story from the units in memory, which the
//! runtime reads. Its strings and declarations are the tree's (story_tree.zig); every unit's
//! positions, references and structure tables follow one another in the listing's order, so
//! a unit's records keep their order, and each index in them is the story's.
//!
//! A record's declaration, position, string, reference and the ranges and records of its
//! parts, its code ranges and its code's operands are moved by the unit's start in the
//! table they index. `none`, `no_record`, an empty range and an empty code range stay as
//! they are, but for the empty ranges that keep their place (`Shift.range_in_place`). The
//! references stay until the code is patched (M3.1.9.2).

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_instructions = @import("unit_instructions.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");

const Carver = memory_carver.Carver;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Unit = unit_module.Unit;
const Position = unit_module.Position;
const Reference = unit_module.Reference;
const StringId = unit_module.StringId;
const DeclarationIndex = unit_module.DeclarationIndex;
const PositionIndex = unit_module.PositionIndex;
const ReferenceIndex = unit_module.ReferenceIndex;
const Table = unit_tables.Table;
const Range = unit_tables.Range;
const CodeRange = unit_tables.CodeRange;
const no_record = unit_tables.no_record;

/// Where a unit's records stand in the story's tables.
pub const LinkedUnit = struct {
    /// Its file, in `Imported.listing.files`.
    file: u32,
    positions: Range,
    references: Range,
};

pub const Linked = struct {
    tree: Tree,
    /// The tree's: the dumps read them here, as a unit's.
    strings: unit_module.Strings,
    declarations: []const story_tree.Declaration,
    units: []const LinkedUnit,
    positions: []const Position,
    references: []const Reference,
    reference_names: []const StringId,
    tables: unit_tables.Tables,

    pub fn position(linked: *const Linked, index: PositionIndex) Position {
        assert(index.to_int() < linked.positions.len);
        const result = linked.positions[index.to_int()];
        assert(result.line >= 1 and result.column >= 1);
        return result;
    }
};

/// Each part's length: the units' summed.
const Lengths = struct {
    units: u32,
    positions: u32,
    references: u32,
    reference_names: u32,
    tables: unit_tables.Lengths,

    fn of(imported: *const Imported) Lengths {
        var lengths: Lengths = .{
            .units = @intCast(imported.units.len),
            .positions = 0,
            .references = 0,
            .reference_names = 0,
            .tables = .initFill(0),
        };
        for (0..imported.units.len) |index| {
            const unit = imported.unit(@intCast(index));
            lengths.positions += @intCast(unit.positions.len);
            lengths.references += @intCast(unit.references.len);
            lengths.reference_names += @intCast(unit.reference_names.len);
            inline for (comptime std.enums.values(Table)) |table| {
                const records: u32 = @intCast(@field(unit.tables, @tagName(table)).len);
                lengths.tables.set(table, lengths.tables.get(table) + records);
            }
        }
        assert(lengths.units == imported.units.len);
        return lengths;
    }
};

const Buffers = struct {
    units: []LinkedUnit,
    positions: []Position,
    references: []Reference,
    reference_names: []StringId,
    tables: unit_tables.Buffers,

    fn carve(carver: *Carver, lengths: Lengths) Buffers {
        const buffers: Buffers = .{
            .units = carver.take(LinkedUnit, lengths.units),
            .positions = carver.take(Position, lengths.positions),
            .references = carver.take(Reference, lengths.references),
            .reference_names = carver.take(StringId, lengths.reference_names),
            .tables = unit_tables.carve(carver, lengths.tables),
        };
        assert(carver.counting or buffers.units.len == lengths.units);
        return buffers;
    }
};

/// The bytes of memory `merge` needs for `imported`.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, .of(imported));
    assert(carver.used > 0);
    return carver.used;
}

/// The story of `imported`'s units, on `tree`, in `memory`, `memory_bytes(imported)` long.
pub fn merge(
    imported: *const Imported,
    tree: *const Tree,
    memory: []align(memory_carver.alignment_max) u8,
) Linked {
    assert(memory.len >= memory_bytes(imported));
    assert(tree.unit_declaration_starts.len == imported.units.len + 1);
    const lengths: Lengths = .of(imported);
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, lengths);
    var shift: Shift = .{ .tree = tree, .unit = 0, .starts = .initFill(0) };
    for (0..imported.units.len) |index| {
        const unit = imported.unit(@intCast(index));
        shift.unit = @intCast(index);
        shift.declarations = tree.unit_declaration_starts[index];
        buffers.units[index] = .{
            .file = imported.units[index].file,
            .positions = .{ .start = shift.positions, .count = @intCast(unit.positions.len) },
            .references = .{ .start = shift.references, .count = @intCast(unit.references.len) },
        };
        merge_unit(&shift, &unit, buffers);
        shift.advance(&unit);
    }
    assert(shift.positions == lengths.positions);
    return .{
        .tree = tree.*,
        .strings = tree.strings,
        .declarations = tree.declarations,
        .units = buffers.units,
        .positions = buffers.positions,
        .references = buffers.references,
        .reference_names = buffers.reference_names,
        .tables = unit_tables.slice(&buffers.tables, lengths.tables),
    };
}

/// A unit's starts in the story's parts, which move its indices.
const Shift = struct {
    tree: *const Tree,
    unit: u32,
    declarations: u32 = 0,
    positions: u32 = 0,
    references: u32 = 0,
    reference_names: u32 = 0,
    starts: unit_tables.Lengths,

    /// Past `unit`, to the next unit's starts.
    fn advance(shift: *Shift, unit: *const Unit) void {
        shift.positions += @intCast(unit.positions.len);
        shift.references += @intCast(unit.references.len);
        shift.reference_names += @intCast(unit.reference_names.len);
        inline for (comptime std.enums.values(Table)) |table| {
            const records: u32 = @intCast(@field(unit.tables, @tagName(table)).len);
            shift.starts.set(table, shift.starts.get(table) + records);
        }
    }

    fn declaration(shift: *const Shift, index: DeclarationIndex) DeclarationIndex {
        if (index.is_none()) return .none;
        return .from_int(shift.declarations + index.to_int());
    }

    fn position(shift: *const Shift, index: PositionIndex) PositionIndex {
        if (index.is_none()) return .none;
        return .from_int(shift.positions + index.to_int());
    }

    fn reference(shift: *const Shift, index: ReferenceIndex) ReferenceIndex {
        if (index.is_none()) return .none;
        return .from_int(shift.references + index.to_int());
    }

    fn string(shift: *const Shift, id: StringId) StringId {
        if (id.is_none()) return .none;
        return shift.tree.story_string(shift.unit, id);
    }

    fn range(shift: *const Shift, comptime table: Table, local: Range) Range {
        if (local.count == 0) return .empty;
        return .{ .start = shift.starts.get(table) + local.start, .count = local.count };
    }

    /// A range that keeps its place when empty, where the next owner's parts start: a
    /// function's arms, an enum's items and an answer's areas.
    fn range_in_place(shift: *const Shift, comptime table: Table, local: Range) Range {
        return .{ .start = shift.starts.get(table) + local.start, .count = local.count };
    }

    fn code(shift: *const Shift, local: CodeRange) CodeRange {
        if (local.is_empty()) return .empty;
        return .{ .start = shift.starts.get(.code_opcodes) + local.start, .count = local.count };
    }

    fn record(shift: *const Shift, comptime table: Table, local: u32) u32 {
        if (local == no_record) return no_record;
        return shift.starts.get(table) + local;
    }
};

/// Copies `unit`'s positions, references and records into `buffers`, moved by `shift`.
fn merge_unit(shift: *const Shift, unit: *const Unit, buffers: Buffers) void {
    @memcpy(buffers.positions[shift.positions..][0..unit.positions.len], unit.positions);
    for (unit.reference_names, 0..) |name, index| {
        buffers.reference_names[shift.reference_names + index] = shift.string(name);
    }
    for (unit.references, 0..) |local, index| {
        var moved = local;
        moved.names_start += shift.reference_names;
        moved.scope = shift.declaration(local.scope);
        moved.position = shift.position(local.position);
        switch (local.form_of()) {
            .setting => moved.detail += shift.references,
            .parameter_type => moved.detail += shift.declarations,
            else => {},
        }
        buffers.references[shift.references + index] = moved;
    }
    inline for (comptime std.enums.values(Table)) |table| {
        if (table == .code_operands) continue;
        const records = @field(unit.tables, @tagName(table));
        const into = @field(buffers.tables, @tagName(table));
        const start = shift.starts.get(table);
        for (records, 0..) |local, index| into[start + index] = move_record(table, shift, local);
    }
    const code_start = shift.starts.get(.code_opcodes);
    assert(code_start == shift.starts.get(.code_operands));
    const opcodes = unit.tables.code_opcodes;
    for (opcodes, unit.tables.code_operands, 0..) |byte, word, index| {
        const opcode: unit_instructions.Opcode = @fromBackingInt(@intCast(byte));
        buffers.tables.code_operands[code_start + index] = move_operand(shift, opcode, word);
    }
}

/// `local`, a record of `table`, with the story's indices.
fn move_record(comptime table: Table, shift: *const Shift, local: table.Element()) table.Element() {
    return switch (table) {
        .code_opcodes => local,
        .code_operands => comptime unreachable,
        .answer_areas => shift.reference(local),
        .notes => shift.string(local),
        else => move_structure(table, shift, local),
    };
}

fn move_structure(
    comptime table: Table,
    shift: *const Shift,
    local: table.Element(),
) table.Element() {
    var moved = local;
    const Record = table.Element();
    if (@hasField(Record, "declaration")) moved.declaration = shift.declaration(local.declaration);
    if (@hasField(Record, "position")) moved.position = shift.position(local.position);
    switch (table) {
        .variables => moved.value = shift.code(local.value),
        .enums => moved.items = shift.range_in_place(.items, local.items),
        .items => {},
        .functions => {
            moved.value = shift.code(local.value);
            moved.arms = shift.range_in_place(.arms, local.arms);
        },
        .arms => {
            moved.condition = shift.code(local.condition);
            moved.value = shift.code(local.value);
        },
        .routines => moved.body = shift.code(local.body),
        .cues => {
            moved.conditions = shift.range(.conditions, local.conditions);
            moved.rows = shift.code(local.rows);
            moved.offers = shift.range(.offers, local.offers);
        },
        .options => {
            moved.title = shift.record(.messages, local.title);
            moved.conditions = shift.range(.conditions, local.conditions);
            moved.refusal = shift.code(local.refusal);
            moved.rows = shift.code(local.rows);
        },
        .asks => moved.offers = shift.range(.offers, local.offers),
        .offers => moved.index = switch (local.kind_of()) {
            .option => shift.record(.options, local.index),
            .join => shift.references + local.index,
        },
        .conditions => moved.code = shift.code(local.code),
        else => return move_people(table, shift, moved),
    }
    return moved;
}

/// The tables of areas, characters and their answers, and of lines.
fn move_people(
    comptime table: Table,
    shift: *const Shift,
    local: table.Element(),
) table.Element() {
    var moved = local;
    switch (table) {
        .areas => {
            moved.variables = shift.range(.variables, local.variables);
            moved.cues = shift.range(.cues, local.cues);
        },
        .characters => {
            moved.name = shift.record(.messages, local.name);
            moved.actor = shift.record(.actors, local.actor);
            moved.variables = shift.range(.variables, local.variables);
            moved.answers = shift.range(.answers, local.answers);
            moved.cues = shift.range(.cues, local.cues);
        },
        .actors => {
            moved.handle = shift.string(local.handle);
            moved.character = shift.record(.characters, local.character);
        },
        .answers => {
            moved.event = shift.reference(local.event);
            moved.key = shift.reference(local.key);
            moved.key_item = shift.reference(local.key_item);
            moved.areas = shift.range_in_place(.answer_areas, local.areas);
        },
        .story_tags => moved.message = shift.record(.messages, local.message),
        .story_notes => moved.text = shift.string(local.text),
        .messages => {
            moved.speaker = shift.reference(local.speaker);
            moved.tone = shift.string(local.tone);
            moved.pieces = shift.range(.message_pieces, local.pieces);
            moved.tags = shift.range(.messages, local.tags);
            moved.notes = shift.range(.notes, local.notes);
        },
        .message_pieces => {
            moved.text = shift.string(local.text);
            moved.code = shift.code(local.code);
        },
        else => comptime unreachable,
    }
    return moved;
}

/// The operand of an instruction of `opcode`, with the story's indices.
fn move_operand(shift: *const Shift, opcode: unit_instructions.Opcode, word: u32) u32 {
    return switch (unit_instructions.operand_kind(opcode)) {
        .none, .integer, .decimal, .count, .builtin => word,
        .string => @backingInt(shift.string(@fromBackingInt(word))),
        .reference => shift.references + word,
        .message => shift.starts.get(.messages) + word,
        .ask => shift.starts.get(.asks) + word,
        .target => shift.starts.get(.code_opcodes) + word,
    };
}
