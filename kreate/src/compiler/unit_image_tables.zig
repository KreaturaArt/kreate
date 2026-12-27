//! `unit_image.load`'s checks of the structure tables (unit_tables.zig): every index in range
//! and of the kind its slot takes, every range inside its table, each part in its owner, and
//! every code range empty until the code section exists.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const Unit = unit_module.Unit;
const DeclarationIndex = unit_module.DeclarationIndex;
const DeclarationKind = unit_module.DeclarationKind;

pub const Fault = error{
    /// A declaration that isn't a variable, or a starting value's code out of range.
    InvalidVariable,
    /// A declaration that isn't an enum, or items that don't follow the enum before.
    InvalidEnum,
    /// A declaration that isn't an item of its enum.
    InvalidItem,
    /// A declaration that isn't a function, unknown flags, parameters that don't follow it,
    /// arms without a table or that don't follow the function before, or code.
    InvalidFunction,
    /// A position out of range, or code.
    InvalidArm,
    /// A declaration that isn't a routine, unknown flags, `@wait` without `extern`,
    /// parameters that don't follow it, or code.
    InvalidRoutine,
    /// A declaration that isn't a cue, unknown or clashing flags, or code.
    InvalidCue,
    /// A declaration that isn't an option, a position out of range, unknown or clashing
    /// flags, or code.
    InvalidOption,
    /// A position out of range.
    InvalidAsk,
    /// An unknown kind, options not offered once each in order, a join that isn't a `with`
    /// reference, or menus that don't tile the offers.
    InvalidOffer,
    /// A position out of range, an unknown kind, code, or ranges that don't tile the
    /// conditions.
    InvalidCondition,
    /// A declaration that isn't an area, unknown or clashing flags, or variables or cues
    /// out of range or of another owner.
    InvalidArea,
    /// A declaration that isn't a character, code, an actor that isn't its own, or
    /// variables, answers or cues out of range or of another owner; or cues the areas and
    /// characters don't tile.
    InvalidCharacter,
    /// A declaration of another kind than its character says, a handle out of range, or a
    /// character whose actor it isn't.
    InvalidActor,
    /// A declaration that isn't an answer, a reference out of range or of another form, or
    /// areas that don't follow the answer before.
    InvalidAnswer,
    /// A position out of range, or code.
    InvalidStoryTag,
};

pub fn check(unit: *const Unit) Fault!void {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    for (unit.tables.variables) |variable| {
        if (!declares(unit, variable.declaration, .variable)) return error.InvalidVariable;
        if (!variable.value.is_empty()) return error.InvalidVariable;
    }
    try check_enums(unit);
    try check_functions(unit);
    try check_cues(unit);
    try check_offers(unit);
    try check_areas(unit);
    try check_characters(unit);
    try check_answers(unit);
    for (unit.tables.story_tags) |tag| {
        if (!has_position(unit, tag.position) or !tag.text.is_empty()) {
            return error.InvalidStoryTag;
        }
    }
    for (unit.tables.routines) |routine| {
        const flags = routine.flags;
        if (!declares(unit, routine.declaration, .routine)) return error.InvalidRoutine;
        if (flags.unused != 0 or (flags.wait and !flags.@"extern")) return error.InvalidRoutine;
        if (!has_parameters(unit, routine.declaration, routine.parameters_count)) {
            return error.InvalidRoutine;
        }
        if (!routine.body.is_empty()) return error.InvalidRoutine;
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
        if (!arm.condition.is_empty() or !arm.value.is_empty()) return error.InvalidArm;
    }
    var next: u32 = 0;
    for (unit.tables.functions) |function| {
        if (!declares(unit, function.declaration, .function)) return error.InvalidFunction;
        if (function.flags.unused != 0) return error.InvalidFunction;
        if (!has_parameters(unit, function.declaration, function.parameters_count)) {
            return error.InvalidFunction;
        }
        if (!function.value.is_empty()) return error.InvalidFunction;
        if (function.arms.start != next or !function.arms.fits(arms.len)) {
            return error.InvalidFunction;
        }
        if (!function.flags.table and function.arms.count != 0) return error.InvalidFunction;
        next += function.arms.count;
    }
    if (next != arms.len) return error.InvalidFunction;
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
        if (!character.name.is_empty()) return error.InvalidCharacter;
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
        if (actor.handle.is_none() or actor.handle.to_int() >= unit.strings.count()) {
            return error.InvalidActor;
        }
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
        if (!condition.code.is_empty()) return error.InvalidCondition;
    }
    for (tables.cues) |cue| {
        const flags = cue.flags;
        if (!declares(unit, cue.declaration, .cue)) return error.InvalidCue;
        if (flags.unused != 0 or (flags.once and (flags.again or flags.side))) {
            return error.InvalidCue;
        }
        if (!cue.rows.is_empty()) return error.InvalidCue;
    }
    for (tables.options) |option| {
        const flags = option.flags;
        if (!option.declaration.is_none() and !declares(unit, option.declaration, .option)) {
            return error.InvalidOption;
        }
        if (!has_position(unit, option.position)) return error.InvalidOption;
        if (flags.unused != 0 or (flags.once and flags.again)) return error.InvalidOption;
        const code_empty = option.title.is_empty() and option.refusal.is_empty() and
            option.rows.is_empty();
        if (!code_empty) return error.InvalidOption;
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

/// Whether `declaration` is a declaration of `kind`. Only a unit with diagnostics has
/// records without one: a syntax error left their construct unnamed.
fn declares(unit: *const Unit, declaration: DeclarationIndex, kind: DeclarationKind) bool {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    if (declaration.is_none()) return unit.diagnostics.len > 0;
    if (declaration.to_int() >= unit.declarations.len) return false;
    return unit.declarations[declaration.to_int()].kind_of() == kind;
}

/// Whether `part`'s declaration stands in `owner`'s, when both have one.
fn stands_in(unit: *const Unit, part: DeclarationIndex, owner: DeclarationIndex) bool {
    if (part.is_none() or owner.is_none()) return true;
    assert(part.to_int() < unit.declarations.len);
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
