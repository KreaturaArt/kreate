//! The linked story (spec §11.3): one immutable story from the units in memory, which the
//! runtime reads. Its strings and declarations are the tree's (story_tree.zig); every unit's
//! positions, references and structure tables follow one another in the listing's order, so
//! a unit's records keep their order, and each index in them is the story's.
//!
//! A record's declaration, position, string, reference and the ranges and records of its
//! parts, its code ranges and its code's operands are moved by the unit's start in the
//! table they index. `none`, `no_record`, an empty range and an empty code range stay as
//! they are, but for the empty ranges that keep their place (`Shift.range_in_place`).
//!
//! Then `patch` gives each reference its target (`core.code.Target`): the record, the
//! parameter, the item or enum, the folder, the data file or the event it resolved to, or a
//! path into data, a record of `paths`, when names follow what it resolved to. Each code
//! operand that named a reference names its target then. The references stay, for the
//! tables' fields that name one (`targets` says what) and for messages and dumps.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_instructions = @import("unit_instructions.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_state_keys = @import("story_state_keys.zig");
const story_line_ids = @import("story_line_ids.zig");
const line_lock = @import("line_lock.zig");
const story_resolve = @import("story_resolve.zig");
const story_paths = @import("story_paths.zig");
const story_documents = @import("story_documents.zig");
const story_files = @import("story_files.zig");
const story_types = @import("story_types.zig");
const story_forms = @import("story_forms.zig");
const story_tools = @import("story_tools.zig");
const core = @import("core");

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
const Target = core.code.Target;
const PathEnd = story_paths.PathEnd;
const Resolution = story_resolve.Resolution;
const none = story_tree.none;
const limits = core.limits;
const languages = core.languages;
const Language = core.Language;

/// A variable's type as the link worked it out from its starting value (spec §6.3), which
/// sizes its place in the run's state, or a function's from its value or its table's arms,
/// which an extern function's host must return (§4.4.7.2): `unknown` where the code doesn't
/// settle it.
pub const VariableKind = story_types.Type.Kind;

/// A parameter's type (spec §4.5.8): `unknown` without one, a set's enum its items' own, and
/// for the others the enum is `none`. A whole number is in `range`.
pub const ParameterType = extern struct {
    /// A `VariableKind`, kept as a word so a loaded image's bytes are checked before they are
    /// read as one (`kind_of`).
    kind: u32,
    enum_declaration: u32,
    range: core.WholeRange,

    pub const untyped: ParameterType = .of(.unknown, .any);

    pub fn of(the_type: story_types.Type, range: core.WholeRange) ParameterType {
        const result: ParameterType = .{
            .kind = @backingInt(the_type.kind),
            .enum_declaration = the_type.index,
            .range = range,
        };
        assert(result.fits());
        return result;
    }

    pub fn kind_of(the_type: ParameterType) VariableKind {
        assert(the_type.fits());
        return @fromBackingInt(@intCast(the_type.kind));
    }

    /// Whether a kind is one a parameter has, with an enum where it needs one, and a range only
    /// where it is a whole number.
    pub fn fits(the_type: ParameterType) bool {
        const word = std.math.cast(u8, the_type.kind) orelse return false;
        const kind = std.enums.fromInt(VariableKind, word) orelse return false;
        if (!the_type.range.is_valid()) return false;
        if (kind != .whole and !the_type.range.is_any()) return false;
        return switch (kind) {
            .unknown, .whole, .decimal, .truth, .text => the_type.enum_declaration == none,
            .set => the_type.enum_declaration != none,
            .plural, .data => false,
        };
    }
};

/// A path into data (spec §3.6.2): where it starts, the names it steps by, and where it ends,
/// as far as the link knows: a data file's root or an item's entry, in the shipped document,
/// or a parameter's or variable's item, by the schema alone.
pub const Path = struct {
    /// A data file, an item, a parameter or a variable.
    start: Target,
    /// Its names past the start: `path_steps`' strings.
    steps: Range,
    end: PathEnd,
};

/// Where a unit's records stand in the story's tables.
pub const LinkedUnit = extern struct {
    /// Its file, in `Imported.listing.files`.
    file: u32,
    positions: Range,
    references: Range,
};

/// A file of the story: its path and kind. A story from `link` borrows the paths of the
/// files it was given, as its tree does; one loaded from an image owns them.
pub const LinkedFile = struct {
    path: []const u8,
    kind: story_files.Kind,
};

pub const Linked = struct {
    tree: Tree,
    /// Every file of the listing, which `LinkedUnit.file` and the tree's files index.
    files: []const LinkedFile,
    /// The tree's: the dumps read them here, as a unit's.
    strings: unit_module.Strings,
    declarations: []const story_tree.Declaration,
    units: []const LinkedUnit,
    positions: []const Position,
    references: []const Reference,
    reference_names: []const StringId,
    tables: unit_tables.Tables,
    /// Each reference's target, once patched.
    targets: []const Target = &.{},
    paths: []const Path = &.{},
    path_steps: []const StringId = &.{},
    /// Each variable's kind, by its record.
    variable_kinds: []const VariableKind = &.{},
    /// Each function's kind, by its record.
    function_kinds: []const VariableKind = &.{},
    /// Each declaration's type if it is a parameter, else `untyped`. A function's or
    /// routine's parameters follow it.
    parameter_types: []const ParameterType = &.{},
    /// Every variable, area, cue, option and variation site, sorted by its key's bytes: the
    /// order of a save's entries (spec §8.11.1).
    state_order: []const story_state_keys.Entry = &.{},
    /// Each message's line ID as a number (`line_lock.Id.from_number`), or
    /// `story_line_ids.no_id`; empty for a story without a lock file (spec §10.2).
    line_ids: []const u32 = &.{},
    /// Where a stand-alone reader starts (spec §8.2.1): an area's record, or none.
    start_area: []const u32 = &.{},
    /// The languages the story ships, the source language first (spec §3.7.1), or none.
    languages: []const languages.Code = &.{},
    /// Each data file's schema and document, read from the story's own copy of their bytes.
    documents: story_documents.Documents = .{ .reads = &.{}, .keyed_maps = &.{}, .bytes = &.{} },

    /// The story's own counts, which size the runtime's buffers (spec §11.3.1): each at most
    /// its limit of §13.1, as the link checked.
    pub const Sizes = struct {
        variables: u32,
        areas: u32,
        cues: u32,
        options: u32,
        /// One random stream per area (§8.13).
        streams: u32,
        data_bytes: u32,
    };

    /// The record of the area a stand-alone reader starts in, if the story has one.
    pub fn start(linked: *const Linked) ?u32 {
        assert(linked.start_area.len <= 1);
        if (linked.start_area.len == 0) return null;
        assert(linked.start_area[0] < linked.tables.areas.len);
        return linked.start_area[0];
    }

    /// The line ID of message `message`, or null for a line that has none (spec §10.2.6).
    pub fn line_id(linked: *const Linked, message: u32) ?line_lock.Id {
        assert(message < linked.tables.messages.len);
        if (linked.line_ids.len == 0) return null;
        assert(linked.line_ids.len == linked.tables.messages.len);
        const number = linked.line_ids[message];
        return if (number == story_line_ids.no_id) null else .from_number(number);
    }

    /// The language the story is written in: English for a story that names none.
    pub fn source_language(linked: *const Linked) Language {
        return story_tools.source_of(linked.languages);
    }

    /// What the state's keys are written from, `owners` found in the story's tables.
    pub fn state_keys(
        linked: *const Linked,
        owners: *const story_state_keys.Owners,
    ) story_state_keys.Keys {
        return .{
            .tree = &linked.tree,
            .tables = &linked.tables,
            .owners = owners,
            .line_ids = linked.line_ids,
        };
    }

    pub fn sizes(linked: *const Linked) Sizes {
        const tables = &linked.tables;
        const result: Sizes = .{
            .variables = @intCast(tables.variables.len),
            .areas = @intCast(tables.areas.len),
            .cues = @intCast(tables.cues.len),
            .options = @intCast(tables.options.len),
            .streams = @intCast(tables.areas.len),
            .data_bytes = @intCast(linked.documents.bytes.len),
        };
        assert(result.streams == result.areas);
        return result;
    }

    /// `variable 3 "coins"`, `parameter 0`, `path 2`: its kind, its index and its name.
    pub fn write_target(
        linked: *const Linked,
        writer: *std.Io.Writer,
        target: Target,
    ) std.Io.Writer.Error!void {
        try writer.print("{t} {d}", .{ target.kind, target.index });
        const tree = &linked.tree;
        const tables = &linked.tables;
        const declaration: u32 = switch (target.kind) {
            .parameter, .path => return,
            .event => return writer.print(" {t}", .{
                @as(story_resolve.Event, @fromBackingInt(@intCast(target.index))),
            }),
            .folder => return writer.print(" \"{s}\"", .{tree.folders[target.index].path}),
            .data_file => {
                const name = tree.strings.get(tree.data_files[target.index].name);
                return writer.print(" \"{s}\"", .{name});
            },
            .item, .@"enum" => target.index,
            .variable => tables.variables[target.index].declaration.to_int(),
            .function => tables.functions[target.index].declaration.to_int(),
            .routine => tables.routines[target.index].declaration.to_int(),
            .area => tables.areas[target.index].declaration.to_int(),
            .character => tables.characters[target.index].declaration.to_int(),
            .actor => tables.actors[target.index].declaration.to_int(),
            .cue => tables.cues[target.index].declaration.to_int(),
            .option => tables.options[target.index].declaration.to_int(),
        };
        const name = tree.strings.get(tree.declarations[declaration].name);
        try writer.print(" \"{f}\"", .{std.zig.fmtString(name)});
    }

    /// Whether `target` names a record, a place, a declaration, a folder, a data file, an
    /// event or a path the story has.
    pub fn fits(linked: *const Linked, target: Target) bool {
        const tree = &linked.tree;
        const tables = &linked.tables;
        const declarations = tree.declarations;
        return switch (target.kind) {
            .variable => target.index < tables.variables.len,
            // A parameter stands after its owner, among the declarations.
            .parameter => target.index < declarations.len,
            .item => target.index < declarations.len and
                declarations[target.index].kind == .item,
            .@"enum" => target.index < declarations.len and
                declarations[target.index].kind == .@"enum",
            .function => target.index < tables.functions.len,
            .routine => target.index < tables.routines.len,
            .area => target.index < tables.areas.len,
            .character => target.index < tables.characters.len,
            .actor => target.index < tables.actors.len,
            .cue => target.index < tables.cues.len,
            .option => target.index < tables.options.len,
            .folder => target.index < tree.folders.len,
            .data_file => target.index < tree.data_files.len,
            .event => target.index < std.enums.values(story_resolve.Event).len,
            .path => target.index < linked.paths.len,
        };
    }

    pub fn position(linked: *const Linked, index: PositionIndex) Position {
        assert(index.to_int() < linked.positions.len);
        const result = linked.positions[index.to_int()];
        assert(result.line >= 1 and result.column >= 1);
        return result;
    }
};

/// Each part's length: the units' summed.
const Lengths = struct {
    files: u32,
    units: u32,
    positions: u32,
    references: u32,
    reference_names: u32,
    tables: unit_tables.Lengths,
    slots: story_tree.SlotsLengths,

    fn of(imported: *const Imported) Lengths {
        var lengths: Lengths = .{
            .slots = story_tree.slots_lengths(imported),
            .files = @intCast(imported.listing.files.len),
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
    files: []LinkedFile,
    units: []LinkedUnit,
    positions: []Position,
    references: []Reference,
    reference_names: []StringId,
    tables: unit_tables.Buffers,
    /// The tree's two tables, compacted (`story_tree.compact`).
    string_slots: []u32,
    slots: []story_tree.Slot,

    fn carve(carver: *Carver, lengths: Lengths) Buffers {
        const buffers: Buffers = .{
            .string_slots = carver.take(u32, lengths.slots.strings),
            .slots = carver.take(story_tree.Slot, lengths.slots.names),
            .files = carver.take(LinkedFile, lengths.files),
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
    for (imported.listing.files, buffers.files) |file, *linked_file| {
        linked_file.* = .{ .path = file.path, .kind = file.kind };
    }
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
        .tree = story_tree.compact(tree, buffers.string_slots, buffers.slots),
        .files = buffers.files,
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
            moved.title_source = shift.string(local.title_source);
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
            moved.owner = shift.declaration(local.owner);
        },
        .message_pieces => {
            moved.text = shift.string(local.text);
            moved.code = shift.code(local.code);
            moved.site = shift.record(.variation_sites, local.site);
        },
        .variation_sites => moved.holder = shift.declaration(local.holder),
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
        .site => shift.starts.get(.variation_sites) + word,
        .target => shift.starts.get(.code_opcodes) + word,
    };
}

/// The patch's own buffers.
const PatchBuffers = struct {
    targets: []Target,
    paths: []Path,
    path_steps: []StringId,
    variable_kinds: []VariableKind,
    function_kinds: []VariableKind,
    parameter_types: []ParameterType,
    /// Each declaration's record in its kind's table, else `none`.
    records: []u32,
    /// The state's entries in their keys' order, and what the keys need.
    state_order: []story_state_keys.Entry,
    owners: story_state_keys.Owners,
    start_area: []u32,
    languages: []languages.Code,

    fn carve(carver: *Carver, lengths: Lengths, declarations: u32) PatchBuffers {
        const tables = lengths.tables;
        const entries = tables.get(.variables) + tables.get(.areas) + tables.get(.cues) +
            tables.get(.options) + tables.get(.variation_sites);
        const buffers: PatchBuffers = .{
            .targets = carver.take(Target, lengths.references),
            // A reference is at most one path, and its steps are some of its names.
            .paths = carver.take(Path, lengths.references),
            .path_steps = carver.take(StringId, lengths.reference_names),
            .variable_kinds = carver.take(VariableKind, lengths.tables.get(.variables)),
            .function_kinds = carver.take(VariableKind, lengths.tables.get(.functions)),
            .parameter_types = carver.take(ParameterType, declarations),
            .records = carver.take(u32, declarations),
            .state_order = carver.take(story_state_keys.Entry, entries),
            .start_area = carver.take(u32, 1),
            .languages = carver.take(languages.Code, limits.languages_max),
            .owners = .carve(carver, .{
                .options = tables.get(.options),
                .sites = tables.get(.variation_sites),
                .cues = tables.get(.cues),
                .declarations = declarations,
            }),
        };
        assert(carver.counting or buffers.records.len == declarations);
        return buffers;
    }
};

/// What `patch` keeps of the declarations' types.
pub const Typing = struct {
    types: []const story_types.Type,
    facts: []const story_forms.Facts,
};

/// The bytes of memory `patch` needs for `imported`, with at most `declarations`.
pub fn patch_memory_bytes(imported: *const Imported, declarations: u32) u64 {
    var carver: Carver = .counting_only;
    _ = PatchBuffers.carve(&carver, .of(imported), declarations);
    assert(carver.used > 0);
    return carver.used;
}

/// Gives each of `linked`'s references its target, by `resolved` and the paths' `ends`, and
/// patches the code's operands to name them, gives each variable and function its kind by
/// `typing`, and the story its start area and languages, as the tool files give them, in
/// `memory`, `patch_memory_bytes` long.
pub fn patch(
    linked: *Linked,
    imported: *const Imported,
    resolved: *const story_resolve.Resolved,
    ends: []const PathEnd,
    typing: Typing,
    tools: *const story_tools.Tools,
    memory: []align(memory_carver.alignment_max) u8,
) void {
    const declarations: u32 = @intCast(linked.tree.declarations.len);
    assert(memory.len >= patch_memory_bytes(imported, declarations));
    assert(resolved.resolutions.len == linked.references.len);
    assert(ends.len == linked.references.len);
    assert(typing.types.len == declarations);
    var carver: Carver = .init(memory);
    const buffers: PatchBuffers = .carve(&carver, .of(imported), declarations);
    add_records(linked, buffers.records);
    var paths: u32 = 0;
    var steps: u32 = 0;
    for (linked.references, resolved.resolutions, ends, 0..) |reference, found, end, index| {
        const start = target_of(linked, buffers.records, found);
        // A data file is read as a path, which keeps where it ends.
        if (found.names_taken == reference.names_count and found.kind != .data_file) {
            buffers.targets[index] = start;
            continue;
        }
        assert(found.names_taken <= reference.names_count);
        const names = linked.reference_names[reference.names_start..][0..reference.names_count];
        const past = names[found.names_taken..];
        @memcpy(buffers.path_steps[steps..][0..past.len], past);
        buffers.paths[paths] = .{
            .start = start,
            .steps = .{ .start = steps, .count = @intCast(past.len) },
            .end = end,
        };
        buffers.targets[index] = .of(.path, paths);
        paths += 1;
        steps += @intCast(past.len);
    }
    const tables = &linked.tables;
    const operands: []u32 = @constCast(tables.code_operands);
    for (tables.code_opcodes, operands) |byte, *operand| {
        const opcode: unit_instructions.Opcode = @fromBackingInt(@intCast(byte));
        if (unit_instructions.operand_kind(opcode) != .reference) continue;
        operand.* = @bitCast(buffers.targets[operand.*]);
    }
    keep_types(linked, typing, &buffers);
    // The save's order (spec §8.11.1), worked out once.
    buffers.owners.find(tables);
    const keys = linked.state_keys(&buffers.owners);
    story_state_keys.sort_entries(&keys, buffers.state_order);
    linked.state_order = buffers.state_order;
    if (tools.start != none) {
        assert(linked.tree.declarations[tools.start].kind == .area);
        buffers.start_area[0] = buffers.records[tools.start];
        linked.start_area = buffers.start_area;
    }
    const languages_count = tools.languages.len;
    @memcpy(buffers.languages[0..languages_count], tools.languages);
    linked.languages = buffers.languages[0..languages_count];
    linked.targets = buffers.targets;
    linked.paths = buffers.paths[0..paths];
    linked.path_steps = buffers.path_steps[0..steps];
    for (linked.targets) |target| assert(linked.fits(target));
    for (linked.paths) |path| assert(path.start.kind != .path and linked.fits(path.start));
}

/// Each variable's and function's kind, and each parameter's type, by `typing`.
fn keep_types(
    linked: *Linked,
    typing: Typing,
    buffers: *const PatchBuffers,
) void {
    const tables = &linked.tables;
    const types = typing.types;
    assert(types.len == linked.tree.declarations.len);
    for (tables.variables, buffers.variable_kinds) |variable, *kind| {
        kind.* = types[variable.declaration.to_int()].kind;
    }
    for (tables.functions, buffers.function_kinds) |function, *kind| {
        kind.* = types[function.declaration.to_int()].kind;
    }
    const tree_declarations = linked.tree.declarations;
    for (buffers.parameter_types, tree_declarations, types, typing.facts) |
        *kept,
        declaration,
        the_type,
        facts,
    | {
        const is_parameter = declaration.kind == .parameter;
        kept.* = if (is_parameter) .of(the_type, facts.parameter_range) else .untyped;
    }
    linked.parameter_types = buffers.parameter_types;
    linked.variable_kinds = buffers.variable_kinds;
    linked.function_kinds = buffers.function_kinds;
}

/// Each declaration's record: every table's records name theirs.
fn add_records(linked: *const Linked, records: []u32) void {
    assert(records.len == linked.tree.declarations.len);
    @memset(records, none);
    const tables = &linked.tables;
    const names = .{
        "variables", "enums",   "items", "functions",  "routines",
        "cues",      "options", "areas", "characters", "actors",
    };
    inline for (names) |name| {
        for (@field(tables, name), 0..) |record, index| {
            const declaration = record.declaration;
            if (!declaration.is_none()) records[declaration.to_int()] = @intCast(index);
        }
    }
}

/// What a resolution names, before any fields.
fn target_of(linked: *const Linked, records: []const u32, found: Resolution) Target {
    switch (found.kind) {
        .folder => return .of(.folder, found.index),
        .data_file => return .of(.data_file, found.index),
        .event => return .of(.event, found.index),
        // A story that links resolves every name.
        .unresolved => unreachable,
        .declaration => {},
    }
    const declarations = linked.tree.declarations;
    const declaration = declarations[found.index];
    const kind: Target.Kind = switch (declaration.kind) {
        .item => return .of(.item, found.index),
        .@"enum" => return .of(.@"enum", found.index),
        .parameter => {
            // Parameters follow their function's or routine's declaration.
            const owner = declaration.scope;
            assert(owner < found.index);
            return .of(.parameter, found.index - owner - 1);
        },
        .variable => .variable,
        .function => .function,
        .routine => .routine,
        .area => .area,
        .character => .character,
        .prop, .actor => .actor,
        .cue => .cue,
        .option => .option,
        // An `on` line names nothing.
        .answer => unreachable,
    };
    const record = records[found.index];
    assert(record != none);
    return .of(kind, record);
}
