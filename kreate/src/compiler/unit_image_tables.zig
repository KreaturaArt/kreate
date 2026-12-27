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
};

pub fn check(unit: *const Unit) Fault!void {
    assert(unit.declarations.len <= std.math.maxInt(u32));
    for (unit.tables.variables) |variable| {
        if (!declares(unit, variable.declaration, .variable)) return error.InvalidVariable;
        if (!variable.value.is_empty()) return error.InvalidVariable;
    }
    try check_enums(unit);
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
