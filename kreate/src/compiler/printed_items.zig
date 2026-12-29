//! The items whose names a story shows (spec §10.1.5): an item prints as its identifier in
//! the source language, and as its name in another. A line may print an item of some enums
//! only (item_flow.zig), and the items of those are units of the catalogs, without a line ID:
//! an item's is its path, `item.Tide.high`. So the keys of cards and the names of events, which
//! no line prints, are nobody's to translate.
//!
//! Where nothing tells the enum of a value that a line prints, an item prints its identifier
//! in every language.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const item_flow = @import("item_flow.zig");
const translation_units = @import("translation_units.zig");

const Enums = item_flow.Enums;
const Flow = item_flow.Flow;
const Units = translation_units.Units;

pub const Item = struct {
    /// `item.Tide.high`.
    path: []const u8,
    /// Its declaration, and its enum's.
    declaration: u32,
    enum_declaration: u32,
    /// The units, by their place in `Units.list`, that may print it.
    units: []const u32,
};

pub const Printed = struct {
    /// Sorted by path.
    items: []const Item,
    /// The units, by their place in `Units.list`, that print a value which may be an item of
    /// an enum that nothing tells.
    unknown: []const u32,
};

/// The items that the lines of `units` may print.
pub fn collect(arena: Allocator, units: *const Units) Allocator.Error!Printed {
    const linked = units.linked;
    var flow = try item_flow.work_out(arena, linked);
    // By the enums' bits.
    var printers: [@bitSizeOf(Enums)]std.ArrayList(u32) = @splat(.empty);
    var unknown: std.ArrayList(u32) = .empty;
    for (units.list, 0..) |*unit, index| {
        if (unit.message == translation_units.none) continue;
        const value = try printed_by(&flow, unit.message);
        for (&printers, 0..) |*printer, bit| {
            if (value.enums >> @intCast(bit) & 1 == 0) continue;
            try printer.append(arena, @intCast(index));
        }
        if (value.is_unknown) try unknown.append(arena, @intCast(index));
    }
    var items: std.ArrayList(Item) = .empty;
    const tree = &linked.tree;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .item) continue;
        const printer = printers[@ctz(flow.bit(declaration.scope))];
        if (printer.items.len == 0) continue;
        const enum_name = tree.strings.get(tree.declarations[declaration.scope].name);
        const name = tree.strings.get(declaration.name);
        try items.append(arena, .{
            .path = try std.fmt.allocPrint(arena, "item.{s}.{s}", .{ enum_name, name }),
            .declaration = @intCast(index),
            .enum_declaration = declaration.scope,
            .units = printer.items,
        });
    }
    assert(unknown.items.len <= units.list.len);
    std.mem.sort(Item, items.items, {}, path_less);
    return .{ .items = items.items, .unknown = unknown.items };
}

/// All that the values in the line `message` may be.
fn printed_by(flow: *Flow, message: u32) Allocator.Error!item_flow.Value {
    const tables = &flow.linked.tables;
    const range = tables.messages[message].pieces;
    var result: item_flow.Value = .{};
    for (tables.message_pieces[range.start..][0..range.count]) |piece| {
        if (piece.kind_of() != .value) continue;
        const value = try flow.value_of(piece.code);
        result.enums |= value.enums;
        result.is_unknown = result.is_unknown or value.is_unknown;
    }
    return result;
}

fn path_less(_: void, left: Item, right: Item) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}
