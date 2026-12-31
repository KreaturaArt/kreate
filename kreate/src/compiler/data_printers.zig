//! Which lines print a text of the story's data (spec §10.3.4): a text line, or a text
//! template, prints the field of one entry that it names, `cards.moth.name`, or that of any
//! entry, `card.name`. What a value may be read from is followed through variables, parameters
//! and functions (item_flow.zig), so a line is told that may print the text, and no line that
//! only compares it.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const item_flow = @import("item_flow.zig");
const text_template = @import("text_template.zig");
const translation_units = @import("translation_units.zig");

const Field = item_flow.Field;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const no_node = @import("kreate_data").document.none;
const none = translation_units.none;

/// A unit, by its place in `Units.list`, and a field that it prints.
const Print = struct { unit: u32, field: Field };

pub const Printers = struct {
    /// In the units' order.
    prints: []const Print,

    /// The units that may print `unit`, by their places, in order.
    pub fn of(
        printers: *const Printers,
        arena: Allocator,
        unit: *const Unit,
    ) Allocator.Error![]const u32 {
        var found: std.ArrayList(u32) = .empty;
        // No story reads a tool file's.
        if (unit.data_file == none) return found.items;
        assert(unit.node != none and unit.marker != none);
        for (printers.prints) |*print| {
            const field = &print.field;
            if (field.data_file != unit.data_file or field.marker != unit.marker) continue;
            if (field.node != no_node and field.node != unit.node) continue;
            const last = if (found.items.len == 0) none else found.items[found.items.len - 1];
            if (last != print.unit) try found.append(arena, print.unit);
        }
        return found.items;
    }
};

/// What the lines and the text templates of `units` print of the data.
pub fn collect(arena: Allocator, units: *const Units) Allocator.Error!Printers {
    const tables = &units.linked.tables;
    var flow = try item_flow.work_out(arena, units.linked);
    var prints: std.ArrayList(Print) = .empty;
    for (units.list, 0..) |*unit, index| {
        const place: u32 = @intCast(index);
        if (unit.kind == .template and unit.data_file != none) {
            try add_template(arena, units, place, &prints);
        }
        if (unit.message == none) continue;
        const range = tables.messages[unit.message].pieces;
        for (tables.message_pieces[range.start..][0..range.count]) |piece| {
            if (piece.kind_of() != .value) continue;
            const value = try flow.value_of(piece.code);
            for (value.fields) |field| {
                try prints.append(arena, .{ .unit = place, .field = field });
            }
        }
    }
    return .{ .prints = prints.items };
}

/// Adds what the text template at `place` prints: fields of its slots' items.
fn add_template(
    arena: Allocator,
    units: *const Units,
    place: u32,
    prints: *std.ArrayList(Print),
) Allocator.Error!void {
    const linked = units.linked;
    const unit = &units.list[place];
    const slots: text_template.Slots = .{
        .tree = &linked.tree,
        .documents = &linked.documents,
        .data_file = unit.data_file,
        .declaration = unit.slots_declaration,
    };
    var fault: text_template.Fault = .{};
    var line: text_template.Line = undefined;
    var lines: text_template.Lines = .{ .text = unit.forms[0] };
    while (lines.next()) |span| {
        // The link checked the template.
        line.scan(unit.forms[0], span, &fault) catch unreachable;
        for (line.pieces) |piece| {
            if (piece.tag != .expression_head) continue;
            const head = text_template.read_head(&slots, &line, piece, &fault) catch unreachable;
            const step = switch (head) {
                .step => |step| step,
                .plural_of => |found| found.step,
                else => continue,
            };
            const schema = &linked.documents.reads[step.map.data_file].?.schema;
            try prints.append(arena, .{ .unit = place, .field = .{
                .data_file = step.map.data_file,
                .marker = schema.members[step.member].marker.start,
                .node = no_node,
            } });
        }
    }
}
