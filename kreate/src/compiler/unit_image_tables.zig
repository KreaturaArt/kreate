//! `unit_image.load`'s checks of the structure tables (unit_tables.zig): every index in range
//! and of the kind its slot takes, every range inside its table, each part in its owner, every
//! instruction and code range, and every message's pieces.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const Unit = unit_module.Unit;
const DeclarationIndex = unit_module.DeclarationIndex;
const DeclarationKind = unit_module.DeclarationKind;
const unit_instructions = @import("unit_instructions.zig");
const unit_builtins = @import("unit_builtins.zig");
const Opcode = unit_instructions.Opcode;

pub const Fault = error{
    /// A declaration that isn't a variable.
    InvalidVariable,
    /// A declaration that isn't an enum, or items that don't follow the enum before.
    InvalidEnum,
    /// A declaration that isn't an item of its enum.
    InvalidItem,
    /// A declaration that isn't a function, unknown flags, parameters that don't follow it,
    /// or arms without a table or that don't follow the function before.
    InvalidFunction,
    /// A position out of range.
    InvalidArm,
    /// A declaration that isn't a routine, unknown flags, `@wait` without `extern`,
    /// or parameters that don't follow it.
    InvalidRoutine,
    /// A declaration that isn't a cue, or unknown or clashing flags.
    InvalidCue,
    /// A declaration that isn't an option, a position out of range, or unknown or clashing
    /// flags.
    InvalidOption,
    /// A position out of range.
    InvalidAsk,
    /// An unknown kind, options not offered once each in order, a join that isn't a `with`
    /// reference, or menus that don't tile the offers.
    InvalidOffer,
    /// A position out of range, an unknown kind, or ranges that don't tile the conditions.
    InvalidCondition,
    /// A declaration that isn't an area, unknown or clashing flags, or variables or cues
    /// out of range or of another owner.
    InvalidArea,
    /// A declaration that isn't a character, an actor that isn't its own, or
    /// variables, answers or cues out of range or of another owner; or cues the areas and
    /// characters don't tile.
    InvalidCharacter,
    /// A declaration of another kind than its character says, a handle out of range, or a
    /// character whose actor it isn't.
    InvalidActor,
    /// A declaration that isn't an answer, a reference out of range or of another form, or
    /// areas that don't follow the answer before.
    InvalidAnswer,
    /// A position out of range, or a message that isn't a tag.
    InvalidStoryTag,
    InvalidStoryNote,
    /// An unknown kind, a position, speaker or tone out of range or where its kind has none,
    /// tags that aren't the tag messages after it, pieces or notes that don't follow the
    /// message before, or pieces that don't nest: a choice outside a form, a `}` that closes
    /// nothing, glue before the end, or forms more than 3 deep. Or a title, name line or
    /// story tag that isn't a message of its kind. Or an inline variation without its site,
    /// or a site on another piece.
    InvalidMessage,
    /// A variation site whose built-in is no variation, or with no choices or more than 16.
    InvalidVariationSite,
    /// Opcodes and operands of different lengths, an unknown opcode, an operand its kind
    /// doesn't allow, or a code range out of the code, with a jump out of it, or with a `vary`
    /// whose jump table isn't in it.
    InvalidCode,
};

pub fn check(unit: *const Unit) Fault!void {
    return check_with(unit, ReferenceOperands{ .unit = unit });
}

/// A unit's code operands of reference kind: each a reference of a form its opcode takes.
const ReferenceOperands = struct {
    unit: *const Unit,

    fn reference_word_fits(operands: ReferenceOperands, opcode: Opcode, word: u32) bool {
        const references = operands.unit.references;
        return word < references.len and
            unit_instructions.takes_form(opcode, references[word].form_of());
    }
};

/// `check`, with the code operands of reference kind checked by
/// `operands.reference_word_fits(opcode, word)`: a linked story's name targets
/// (linked_image_checks.zig), not references.
pub fn check_with(unit: *const Unit, operands: anytype) Fault!void {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    // The code and the pieces name sites, and the code messages by kind, so they come first.
    try check_sites(unit);
    try check_messages(unit);
    try check_code(unit, operands);
    for (unit.tables.variables) |variable| {
        if (!declares(unit, variable.declaration, .variable)) return error.InvalidVariable;
    }
    try check_enums(unit);
    try check_functions(unit);
    try check_cues(unit);
    try check_offers(unit);
    try check_areas(unit);
    try check_characters(unit);
    try check_answers(unit);
    for (unit.tables.story_tags) |tag| {
        if (!has_position(unit, tag.position)) return error.InvalidStoryTag;
        if (!is_message(unit, tag.message, .tag, false)) return error.InvalidStoryTag;
    }
    for (unit.tables.story_notes) |note| {
        if (!has_position(unit, note.position)) return error.InvalidStoryNote;
        if (!has_string(unit, note.text)) return error.InvalidStoryNote;
    }
    for (unit.tables.options) |option| {
        if (!is_message(unit, option.title, .title, !option.flags.title)) {
            return error.InvalidMessage;
        }
        if (option.flags.title and option.title == unit_tables.no_record and
            unit.diagnostics.len == 0) return error.InvalidMessage;
        // Only an unnamed option's title keeps its source.
        if (!has_string(unit, option.title_source)) return error.InvalidMessage;
        const kept = option.flags.title and option.declaration.is_none();
        if (kept != (option.title_source != unit_module.empty_string)) {
            return error.InvalidMessage;
        }
    }
    for (unit.tables.characters) |character| {
        if (!is_message(unit, character.name, .text, unit.diagnostics.len > 0)) {
            return error.InvalidMessage;
        }
    }
    for (unit.tables.routines) |routine| {
        const flags = routine.flags;
        if (!declares(unit, routine.declaration, .routine)) return error.InvalidRoutine;
        if (flags.unused != 0 or (flags.wait and !flags.@"extern")) return error.InvalidRoutine;
        if (!has_parameters(unit, routine.declaration, routine.parameters_count)) {
            return error.InvalidRoutine;
        }
    }
}

/// Whether the `count` declarations after `owner`'s are its parameters: none for no owner.
fn has_parameters(unit: *const Unit, owner: DeclarationIndex, count: u32) bool {
    if (owner.is_none()) return count == 0;
    const first = owner.to_int() + 1;
    assert(first <= unit.declarations.len);
    if (count > unit.declarations.len - first) return false;
    for (unit.declarations[first..][0..count]) |parameter| {
        if (parameter.kind_of() != .parameter or parameter.scope != owner) return false;
    }
    return true;
}

fn check_functions(unit: *const Unit) Fault!void {
    const arms = unit.tables.arms;
    for (arms) |arm| {
        if (arm.position.is_none() or arm.position.to_int() >= unit.positions.len) {
            return error.InvalidArm;
        }
    }
    var next: u32 = 0;
    for (unit.tables.functions) |function| {
        if (!declares(unit, function.declaration, .function)) return error.InvalidFunction;
        if (function.flags.unused != 0) return error.InvalidFunction;
        // Parameters stand in `( … )`.
        if (function.parameters_count > 0 and !function.flags.inputs) {
            return error.InvalidFunction;
        }
        if (!has_parameters(unit, function.declaration, function.parameters_count)) {
            return error.InvalidFunction;
        }
        if (function.arms.start != next or !function.arms.fits(arms.len)) {
            return error.InvalidFunction;
        }
        if (!function.flags.table and function.arms.count != 0) return error.InvalidFunction;
        next += function.arms.count;
    }
    if (next != arms.len) return error.InvalidFunction;
}

/// Every instruction, then every code range of every table.
fn check_code(unit: *const Unit, reference_operands: anytype) Fault!void {
    const opcodes = unit.tables.code_opcodes;
    const operands = unit.tables.code_operands;
    if (opcodes.len != operands.len) return error.InvalidCode;
    for (opcodes, operands) |byte, word| {
        const opcode = std.enums.fromInt(Opcode, byte) orelse return error.InvalidCode;
        const fits = if (unit_instructions.operand_kind(opcode) == .reference)
            reference_operands.reference_word_fits(opcode, word)
        else
            operand_fits(unit, opcode, word, opcodes.len);
        if (!fits) return error.InvalidCode;
    }
    inline for (unit_tables.tables) |table| {
        const Record = table.Element();
        if (@typeInfo(Record) == .@"struct") {
            for (@field(unit.tables, @tagName(table))) |record| {
                inline for (@typeInfo(Record).@"struct".field_names) |name| {
                    if (@FieldType(Record, name) == unit_tables.CodeRange) {
                        try check_code_range(unit, @field(record, name));
                    }
                }
            }
        }
    }
}

fn operand_fits(unit: *const Unit, opcode: Opcode, word: u32, code_length: usize) bool {
    assert(code_length <= std.math.maxInt(u32));
    return switch (unit_instructions.operand_kind(opcode)) {
        .none => word == 0,
        .integer, .decimal, .count => true,
        .string => word < unit.strings.count(),
        // The caller's to check (`check_with`).
        .reference => unreachable,
        .builtin => builtin: {
            const call: unit_instructions.BuiltinCall = @bitCast(word);
            break :builtin call.builtin < unit_builtins.builtins.len;
        },
        .target => word <= code_length,
        .message => word < unit.tables.messages.len and
            unit.tables.messages[word].kind_of() == message_kind_of(opcode),
        .ask => word < unit.tables.asks.len,
        .site => word < unit.tables.variation_sites.len,
    };
}

/// Each variation site: a variation's built-in, 1 to 16 choices, and no holder or one of
/// a holder's kinds.
fn check_sites(unit: *const Unit) Fault!void {
    for (unit.tables.variation_sites) |site| {
        if (!site.holder.is_none()) {
            if (site.holder.to_int() >= unit.declarations.len) return error.InvalidVariationSite;
            switch (unit.declarations[site.holder.to_int()].kind_of()) {
                .variable, .function, .routine, .character, .cue, .option => {},
                else => return error.InvalidVariationSite,
            }
        }
        if (site.builtin >= unit_builtins.builtins.len) return error.InvalidVariationSite;
        if (unit_builtins.builtins[site.builtin].class != .variation) {
            return error.InvalidVariationSite;
        }
        if (site.choices == 0 or site.choices > limits.choices_per_site_max) {
            return error.InvalidVariationSite;
        }
    }
}

/// The kind of message an opcode's operand names.
fn message_kind_of(opcode: Opcode) unit_tables.MessageKind {
    assert(unit_instructions.operand_kind(opcode) == .message);
    return switch (opcode) {
        .message, .say => .text,
        .tag => .tag,
        else => unreachable,
    };
}

/// A range inside the code, whose jumps go forward and stay inside it: to its end at most.
fn check_code_range(unit: *const Unit, range: unit_tables.CodeRange) Fault!void {
    const opcodes = unit.tables.code_opcodes;
    if (range.count == 0) {
        if (range.start != 0) return error.InvalidCode;
        return;
    }
    if (range.start > opcodes.len or range.count > opcodes.len - range.start) {
        return error.InvalidCode;
    }
    const end = range.start + range.count;
    for (range.start..end) |index| {
        const opcode = std.enums.fromInt(Opcode, opcodes[index]).?;
        if (opcode == .vary) try check_jump_table(unit, @intCast(index), end);
        if (unit_instructions.operand_kind(opcode) != .target) continue;
        const target = unit.tables.code_operands[index];
        if (target <= index or target > end) return error.InvalidCode;
    }
}

/// A `vary` at `index`: a jump for each of its site's choices and one more follow it, before
/// `end`.
fn check_jump_table(unit: *const Unit, index: u32, end: u32) Fault!void {
    const site = unit.tables.code_operands[index];
    assert(site < unit.tables.variation_sites.len);
    const choices = unit.tables.variation_sites[site].choices;
    if (choices + 1 >= end - index) return error.InvalidCode;
    for (unit.tables.code_opcodes[index + 1 ..][0 .. choices + 1]) |byte| {
        if (byte != @backingInt(Opcode.jump)) return error.InvalidCode;
    }
}

/// Whether `range` is inside `records` and each record's declaration stands in `owner`.
fn owns(
    unit: *const Unit,
    owner: DeclarationIndex,
    comptime Record: type,
    records: []const Record,
    range: unit_tables.Range,
) bool {
    if (!range.fits(records.len)) return false;
    for (records[range.start..][0..range.count]) |record| {
        if (!stands_in(unit, record.declaration, owner)) return false;
    }
    return true;
}

fn check_areas(unit: *const Unit) Fault!void {
    const tables = &unit.tables;
    for (tables.areas) |area| {
        const flags = area.flags;
        if (!declares(unit, area.declaration, .area)) return error.InvalidArea;
        if (flags.unused != 0) return error.InvalidArea;
        if (flags.event and (flags.bark or flags.shuffle)) return error.InvalidArea;
        const owner = area.declaration;
        const Variable = unit_tables.Variable;
        if (!owns(unit, owner, Variable, tables.variables, area.variables)) {
            return error.InvalidArea;
        }
        if (!owns(unit, owner, unit_tables.Cue, tables.cues, area.cues)) return error.InvalidArea;
    }
    const Area = unit_tables.Area;
    const Character = unit_tables.Character;
    if (!tiles(Area, tables.areas, "cues", Character, tables.characters, tables.cues.len)) {
        return error.InvalidCharacter;
    }
}

/// Characters and actors, each character's actor naming it back.
fn check_characters(unit: *const Unit) Fault!void {
    const tables = &unit.tables;
    for (tables.characters, 0..) |character, index| {
        const owner = character.declaration;
        if (!declares(unit, owner, .character)) return error.InvalidCharacter;
        if (character.actor != unit_tables.no_record) {
            if (character.actor >= tables.actors.len) return error.InvalidCharacter;
            const actor = tables.actors[character.actor];
            if (actor.character != index) return error.InvalidCharacter;
        }
        const variables = tables.variables;
        const fits = owns(unit, owner, unit_tables.Variable, variables, character.variables) and
            owns(unit, owner, unit_tables.Answer, tables.answers, character.answers) and
            owns(unit, owner, unit_tables.Cue, tables.cues, character.cues);
        if (!fits) return error.InvalidCharacter;
    }
    for (tables.actors, 0..) |actor, index| {
        if (!has_string(unit, actor.handle)) return error.InvalidActor;
        if (actor.character == unit_tables.no_record) {
            if (!declares(unit, actor.declaration, .prop)) return error.InvalidActor;
            continue;
        }
        if (actor.character >= tables.characters.len) return error.InvalidActor;
        const character = tables.characters[actor.character];
        if (character.actor != index) return error.InvalidActor;
        if (!declares(unit, actor.declaration, .actor)) return error.InvalidActor;
        if (!stands_in(unit, actor.declaration, character.declaration)) return error.InvalidActor;
    }
}

/// Whether `reference` is one of the unit's, of one of `forms`, or `none` when `optional`.
fn refers(
    unit: *const Unit,
    reference: unit_module.ReferenceIndex,
    forms: []const unit_module.ReferenceForm,
    optional: bool,
) bool {
    assert(forms.len > 0);
    if (reference.is_none()) return optional;
    if (reference.to_int() >= unit.references.len) return false;
    const form = unit.references[reference.to_int()].form_of();
    for (forms) |allowed| {
        if (form == allowed) return true;
    }
    return false;
}

fn check_answers(unit: *const Unit) Fault!void {
    const tables = &unit.tables;
    for (tables.answer_areas) |area| {
        if (!refers(unit, area, &.{.answer_area}, false)) return error.InvalidAnswer;
    }
    var next: u32 = 0;
    for (tables.answers) |answer| {
        if (!declares(unit, answer.declaration, .answer)) return error.InvalidAnswer;
        if (!refers(unit, answer.event, &.{.event}, false)) return error.InvalidAnswer;
        if (!refers(unit, answer.key, &.{ .answer_key, .item }, true)) return error.InvalidAnswer;
        if (!refers(unit, answer.key_item, &.{.item}, true)) return error.InvalidAnswer;
        if (answer.key.is_none() and !answer.key_item.is_none()) return error.InvalidAnswer;
        if (answer.areas.start != next or !answer.areas.fits(tables.answer_areas.len)) {
            return error.InvalidAnswer;
        }
        next += answer.areas.count;
    }
    if (next != tables.answer_areas.len) return error.InvalidAnswer;
}

fn has_string(unit: *const Unit, string: unit_module.StringId) bool {
    assert(unit.strings.ends.len <= std.math.maxInt(u32));
    return !string.is_none() and string.to_int() < unit.strings.count();
}

fn has_position(unit: *const Unit, position: unit_module.PositionIndex) bool {
    assert(unit.positions.len <= std.math.maxInt(u32));
    return !position.is_none() and position.to_int() < unit.positions.len;
}

/// Cues, options and asks, and the conditions the cues and options tile.
fn check_cues(unit: *const Unit) Fault!void {
    const tables = &unit.tables;
    for (tables.conditions) |condition| {
        if (!has_position(unit, condition.position)) return error.InvalidCondition;
        if (std.enums.fromInt(unit_tables.ConditionKind, condition.kind) == null) {
            return error.InvalidCondition;
        }
    }
    for (tables.cues) |cue| {
        const flags = cue.flags;
        if (!declares(unit, cue.declaration, .cue)) return error.InvalidCue;
        if (flags.unused != 0 or (flags.once and (flags.again or flags.side))) {
            return error.InvalidCue;
        }
    }
    for (tables.options) |option| {
        const flags = option.flags;
        if (!option.declaration.is_none() and !declares(unit, option.declaration, .option)) {
            return error.InvalidOption;
        }
        if (!has_position(unit, option.position)) return error.InvalidOption;
        if (flags.unused != 0 or (flags.once and flags.again)) return error.InvalidOption;
    }
    for (tables.asks) |ask| {
        if (!has_position(unit, ask.position)) return error.InvalidAsk;
    }
    const Cue = unit_tables.Cue;
    const Option = unit_tables.Option;
    const length = tables.conditions.len;
    if (!tiles(Cue, tables.cues, "conditions", Option, tables.options, length)) {
        return error.InvalidCondition;
    }
}

/// Each offer's kind and index, each option offered once and in order, and the menus of the
/// cues and asks tiling the offers.
fn check_offers(unit: *const Unit) Fault!void {
    const tables = &unit.tables;
    var options_offered: u32 = 0;
    for (tables.offers) |offer| {
        const kind = std.enums.fromInt(unit_tables.OfferKind, offer.kind) orelse {
            return error.InvalidOffer;
        };
        switch (kind) {
            .option => {
                if (offer.index != options_offered) return error.InvalidOffer;
                options_offered += 1;
            },
            .join => {
                if (offer.index >= unit.references.len) return error.InvalidOffer;
                const form = unit.references[offer.index].form_of();
                if (form != .with) return error.InvalidOffer;
            },
        }
    }
    if (options_offered != tables.options.len) return error.InvalidOffer;
    const length = tables.offers.len;
    if (!tiles(unit_tables.Cue, tables.cues, "offers", unit_tables.Ask, tables.asks, length)) {
        return error.InvalidOffer;
    }
}

/// Whether the ranges `field` of `first` and of `second`, each in its table's order, tile
/// records 0 to `length` between them. An empty range is `Range.empty`.
fn tiles(
    comptime First: type,
    first: []const First,
    comptime field: []const u8,
    comptime Second: type,
    second: []const Second,
    length: usize,
) bool {
    var first_at: usize = 0;
    var second_at: usize = 0;
    var next: u64 = 0;
    while (first_at < first.len or second_at < second.len) {
        const empty: unit_tables.Range = .empty;
        const a = if (first_at < first.len) @field(first[first_at], field) else empty;
        const b = if (second_at < second.len) @field(second[second_at], field) else empty;
        if (first_at < first.len and a.count == 0) {
            if (a.start != 0) return false;
            first_at += 1;
        } else if (second_at < second.len and b.count == 0) {
            if (b.start != 0) return false;
            second_at += 1;
        } else if (first_at < first.len and a.start == next) {
            next += a.count;
            first_at += 1;
        } else if (second_at < second.len and b.start == next) {
            next += b.count;
            second_at += 1;
        } else {
            return false;
        }
    }
    assert(first_at == first.len and second_at == second.len);
    return next == length;
}

/// Whether `message` is a message of `kind`, or `no_record` when `optional`.
fn is_message(unit: *const Unit, message: u32, kind: unit_tables.MessageKind, optional: bool) bool {
    if (message == unit_tables.no_record) return optional;
    if (message >= unit.tables.messages.len) return false;
    return unit.tables.messages[message].kind_of() == kind;
}

/// Whether each record's range `field`, an empty one `Range.empty`, follows the one before
/// it, from 0 to `length`.
fn follow(
    comptime Record: type,
    records: []const Record,
    comptime field: []const u8,
    length: usize,
) bool {
    var next: u64 = 0;
    for (records) |record| {
        const range: unit_tables.Range = @field(record, field);
        if (range.count == 0) {
            if (range.start != 0) return false;
            continue;
        }
        if (range.start != next) return false;
        next += range.count;
    }
    return next == length;
}

fn check_messages(unit: *const Unit) Fault!void {
    const tables = &unit.tables;
    for (tables.notes) |note| {
        if (!has_string(unit, note)) return error.InvalidMessage;
    }
    for (tables.messages) |message| {
        _ = std.enums.fromInt(unit_tables.MessageKind, message.kind) orelse {
            return error.InvalidMessage;
        };
    }
    for (tables.messages, 0..) |message, index| {
        if (!has_position(unit, message.position)) return error.InvalidMessage;
        if (!has_string(unit, message.tone)) return error.InvalidMessage;
        const spoken = !message.speaker.is_none();
        if (spoken and message.kind_of() != .text) return error.InvalidMessage;
        if (!refers(unit, message.speaker, &.{.speaker}, true)) return error.InvalidMessage;
        if (!spoken and message.tone != unit_module.empty_string) return error.InvalidMessage;
        if (!is_owner(unit, message.owner)) return error.InvalidMessage;
        const tags = message.tags;
        if (tags.count > 0) {
            if (message.kind_of() == .tag or tags.start != index + 1) return error.InvalidMessage;
            if (!tags.fits(tables.messages.len)) return error.InvalidMessage;
            for (tables.messages[tags.start..][0..tags.count]) |tag| {
                if (tag.kind_of() != .tag) return error.InvalidMessage;
            }
        } else if (tags.start != 0) return error.InvalidMessage;
        if (!message.pieces.fits(tables.message_pieces.len)) return error.InvalidMessage;
        const pieces = tables.message_pieces[message.pieces.start..][0..message.pieces.count];
        try check_pieces(unit, pieces);
    }
    const Message = unit_tables.Message;
    if (!follow(Message, tables.messages, "pieces", tables.message_pieces.len)) {
        return error.InvalidMessage;
    }
    if (!follow(Message, tables.messages, "notes", tables.notes.len)) return error.InvalidMessage;
}

/// Whether `owner` is a declaration that a line may be of, or `none`.
fn is_owner(unit: *const Unit, owner: DeclarationIndex) bool {
    if (owner.is_none()) return true;
    if (owner.to_int() >= unit.declarations.len) return false;
    return switch (unit.declarations[owner.to_int()].kind_of()) {
        .function, .routine, .character, .cue, .option => true,
        else => false,
    };
}

/// One message's pieces: each one's fields, and their nesting.
fn check_pieces(unit: *const Unit, pieces: []const unit_tables.MessagePiece) Fault!void {
    const depth_max = limits.inline_nesting_max;
    // Whether each open piece is a form, whose choices a separator divides.
    var forms: [depth_max]bool = undefined;
    var depth: u32 = 0;
    for (pieces, 0..) |piece, index| {
        const kind = std.enums.fromInt(unit_tables.PieceKind, piece.kind) orelse {
            return error.InvalidMessage;
        };
        if ((kind == .text) != (piece.text != unit_module.empty_string)) {
            return error.InvalidMessage;
        }
        if (!has_string(unit, piece.text)) return error.InvalidMessage;
        const coded = kind == .value or kind == .form_if or kind == .form_builtin;
        if (!coded and !piece.code.is_empty()) return error.InvalidMessage;
        var variation = false;
        if (kind == .form_builtin) {
            const call: unit_instructions.BuiltinCall = @bitCast(piece.builtin);
            if (call.builtin >= unit_builtins.builtins.len) return error.InvalidMessage;
            variation = unit_builtins.builtins[call.builtin].class == .variation;
            if (variation) {
                const sites = unit.tables.variation_sites;
                if (piece.site >= sites.len) return error.InvalidMessage;
                if (sites[piece.site].builtin != call.builtin) return error.InvalidMessage;
            }
        } else if (piece.builtin != 0) return error.InvalidMessage;
        if (!variation and piece.site != unit_tables.no_record) return error.InvalidMessage;
        switch (kind) {
            .text => {},
            .value, .form_if, .form_builtin, .broken => {
                if (depth == depth_max) return error.InvalidMessage;
                if (kind == .broken and unit.diagnostics.len == 0) return error.InvalidMessage;
                forms[depth] = kind != .value;
                depth += 1;
            },
            .separator => if (depth == 0 or !forms[depth - 1]) return error.InvalidMessage,
            .close => {
                if (depth == 0) return error.InvalidMessage;
                depth -= 1;
            },
            .glue => if (index + 1 != pieces.len) return error.InvalidMessage,
        }
    }
    if (depth != 0) return error.InvalidMessage;
}

/// Whether `declaration` is a declaration of `kind`. Only a unit with diagnostics has
/// records without one: a syntax error left their construct unnamed.
fn declares(unit: *const Unit, declaration: DeclarationIndex, kind: DeclarationKind) bool {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    if (declaration.is_none()) return unit.diagnostics.len > 0;
    if (declaration.to_int() >= unit.declarations.len) return false;
    return unit.declarations[declaration.to_int()].kind_of() == kind;
}

/// Whether `part`'s declaration stands in `owner`'s, when both have one. A part out of range
/// stands in none: its own table's check may come later (a character's answers).
fn stands_in(unit: *const Unit, part: DeclarationIndex, owner: DeclarationIndex) bool {
    if (part.is_none() or owner.is_none()) return true;
    assert(unit.declarations.len <= std.math.maxInt(u32));
    if (part.to_int() >= unit.declarations.len) return false;
    return unit.declarations[part.to_int()].scope == owner;
}

/// Each enum's items follow the ones of the enum before it, and every item is an enum's.
fn check_enums(unit: *const Unit) Fault!void {
    const items = unit.tables.items;
    for (items) |item| {
        if (!declares(unit, item.declaration, .item)) return error.InvalidItem;
    }
    var next: u32 = 0;
    for (unit.tables.enums) |enumeration| {
        if (!declares(unit, enumeration.declaration, .@"enum")) return error.InvalidEnum;
        if (enumeration.items.start != next) return error.InvalidEnum;
        if (!enumeration.items.fits(items.len)) return error.InvalidEnum;
        next += enumeration.items.count;
        const own = items[enumeration.items.start..next];
        for (own) |item| {
            if (!stands_in(unit, item.declaration, enumeration.declaration)) {
                return error.InvalidItem;
            }
        }
    }
    if (next != items.len) return error.InvalidEnum;
}
