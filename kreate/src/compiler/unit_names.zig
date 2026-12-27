//! The name rules one file decides (M2.3, spec §13.2.3.1, §13.2.3.5, §13.2.6): a name twice
//! in one scope, a name declared `true` or `false`, and an enum's duplicate values and too
//! many items. A name twice across a folder's files, and shadowing, are the linker's.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const ast = @import("ast.zig");
const unit_module = @import("unit.zig");
const unit_strings = @import("unit_strings.zig");

const Builder = unit_module.Builder;
const Declaration = unit_module.Declaration;
const DeclarationIndex = unit_module.DeclarationIndex;
const DeclarationKind = unit_module.DeclarationKind;
const Error = unit_module.Error;

/// The longest piece of a name a message quotes; a longer name is cut and ends in `...`.
pub const quoted_name_bytes_max = 64;

/// A diagnostic for a declaration named `true` or `false`, written without `@"…"`.
pub fn check_reserved(
    builder: *Builder,
    name_text: []const u8,
    position: unit_module.PositionIndex,
) Error!void {
    assert(name_text.len > 0);
    assert(position.to_int() < builder.positions_count);
    const word = for ([_][]const u8{ "true", "false" }) |word| {
        if (std.mem.eql(u8, name_text, word)) break word;
    } else return;
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const format = "a name can't be '{s}': write @\"{s}\" or another name";
    writer.print(format, .{ word, word }) catch unreachable;
    try builder.add_diagnostic(.reserved_name, position, writer.buffered());
}

/// What the duplicate table holds per slot: a declaration's index plus one, 0 when empty.
pub fn slots_for(declarations_max: u32) u32 {
    return unit_strings.slots_for(@max(declarations_max, 1));
}

/// The namespace of the enums and items, apart from every scope (spec §3.5.2).
const items_namespace: u32 = std.math.maxInt(u32) - 1;

/// A diagnostic for each declaration whose name an earlier one of its namespace has: its
/// scope's, or for enums and items the file's item namespace. Actors and answers name
/// nothing.
pub fn check_duplicates(builder: *Builder, slots: []u32) Error!void {
    const declarations = builder.buffers.declarations[0..builder.declarations_count];
    assert(slots.len >= slots_for(@intCast(declarations.len)));
    assert(std.math.isPowerOfTwo(slots.len));
    assert(declarations.len < items_namespace);
    @memset(slots, 0);
    const mask: u32 = @intCast(slots.len - 1);
    for (declarations, 0..) |declaration, index| {
        const namespace = namespace_of(declaration) orelse continue;
        var slot = slot_hash(namespace, declaration.name) & mask;
        // At most half the slots are full, so an empty one comes.
        var probes: u32 = 0;
        const first = while (slots[slot] != 0) : (slot = (slot + 1) & mask) {
            assert(probes < slots.len);
            probes += 1;
            const other = declarations[slots[slot] - 1];
            if (other.name == declaration.name and namespace_of(other).? == namespace) {
                break slots[slot] - 1;
            }
        } else null;
        if (first) |earlier| {
            try add_duplicate(builder, @intCast(index), earlier);
        } else {
            slots[slot] = @intCast(index + 1);
        }
    }
}

/// The first declaration of the folder's scope named `name`, from the table
/// `check_duplicates` filled.
pub fn find_in_folder(
    builder: *const Builder,
    slots: []const u32,
    name: unit_module.StringId,
) ?DeclarationIndex {
    assert(std.math.isPowerOfTwo(slots.len));
    const declarations = builder.buffers.declarations[0..builder.declarations_count];
    const folder: u32 = @backingInt(DeclarationIndex.none);
    const mask: u32 = @intCast(slots.len - 1);
    var slot = slot_hash(folder, name) & mask;
    var probes: u32 = 0;
    while (slots[slot] != 0) : (slot = (slot + 1) & mask) {
        assert(probes < slots.len);
        probes += 1;
        const declaration = declarations[slots[slot] - 1];
        if (declaration.name == name and namespace_of(declaration) == folder) {
            return .from_int(slots[slot] - 1);
        }
    }
    return null;
}

fn namespace_of(declaration: Declaration) ?u32 {
    return switch (declaration.kind_of()) {
        .actor, .answer => null,
        .@"enum", .item => items_namespace,
        // The folder's scope is `none`'s word, which no declaration's index is.
        else => @backingInt(declaration.scope),
    };
}

fn slot_hash(namespace: u32, name: unit_module.StringId) u32 {
    const key = [2]u32{ namespace, name.to_int() };
    return @truncate(std.hash.Wyhash.hash(0, std.mem.asBytes(&key)));
}

fn add_duplicate(builder: *Builder, index: u32, first_index: u32) Error!void {
    assert(first_index < index);
    const declaration = builder.buffers.declarations[index];
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Every message fits: two names cut to `quoted_name_bytes_max` and a place.
    write_duplicate(&writer, builder, declaration, first_index) catch unreachable;
    try builder.add_diagnostic(.duplicate_name, declaration.position, writer.buffered());
}

/// `'look' is already declared in area 'harbour', at 12:9`, or for the item namespace
/// `'.lit' is already an item of enum 'Lamp', at 1:13` or `'.Lamp' is already an enum, …`.
fn write_duplicate(
    writer: *std.Io.Writer,
    builder: *const Builder,
    declaration: Declaration,
    first_index: u32,
) std.Io.Writer.Error!void {
    const declarations = builder.buffers.declarations;
    const first = declarations[first_index];
    const strings = builder.strings.strings();
    const name = strings.get(declaration.name);
    const kind = declaration.kind_of();
    if (kind == .@"enum" or kind == .item) {
        try write_quoted(writer, ".", name);
        if (first.kind_of() == .@"enum") {
            try writer.writeAll(" is already an enum");
        } else {
            try writer.writeAll(" is already an item of enum ");
            try write_quoted(writer, "", strings.get(declarations[first.scope.to_int()].name));
        }
    } else {
        try write_quoted(writer, "", name);
        try writer.writeAll(" is already declared in ");
        try write_scope(writer, builder, declaration.scope);
    }
    const place = builder.buffers.positions[first.position.to_int()];
    try writer.print(", at {d}:{d}", .{ place.line, place.column });
}

/// `this folder`, or the scope's kind and quoted name: `area 'harbour'`.
fn write_scope(
    writer: *std.Io.Writer,
    builder: *const Builder,
    scope: DeclarationIndex,
) std.Io.Writer.Error!void {
    if (scope.is_none()) return writer.writeAll("this folder");
    const declaration = builder.buffers.declarations[scope.to_int()];
    assert(scope.to_int() < builder.declarations_count);
    try writer.print("{t} ", .{declaration.kind_of()});
    try write_quoted(writer, "", builder.strings.strings().get(declaration.name));
}

/// `'name'`, after `prefix`, cut at a code point to `quoted_name_bytes_max` bytes.
pub fn write_quoted(
    writer: *std.Io.Writer,
    prefix: []const u8,
    name: []const u8,
) std.Io.Writer.Error!void {
    assert(prefix.len <= 1);
    if (name.len <= quoted_name_bytes_max) return writer.print("'{s}{s}'", .{ prefix, name });
    var cut: u32 = quoted_name_bytes_max - 3;
    // Back to the start of a code point: never more than 3 continuation bytes.
    while (cut > 0 and name[cut] & 0xc0 == 0x80) cut -= 1;
    assert(cut >= quoted_name_bytes_max - 6);
    try writer.print("'{s}{s}...'", .{ prefix, name[0..cut] });
}

/// For each enum the walk declared: a diagnostic when it has more than
/// `limits.items_per_enum_max` items, and one for each item whose value an earlier item of
/// it has. Items without a value count on from the item before, from 1 (spec §4.3.1).
pub fn check_enums(
    tree: *const ast.Ast,
    node_declarations: []const DeclarationIndex,
    builder: *Builder,
) Error!void {
    assert(node_declarations.len >= tree.node_tags.len);
    for (tree.node_tags, 0..) |tag, index| {
        if (tag != .@"enum") continue;
        const declared = node_declarations[index];
        if (declared.is_none()) continue;
        const items = tree.list(tree.node_data[index].lhs);
        if (items.len > limits.items_per_enum_max) {
            const declaration = builder.buffers.declarations[declared.to_int()];
            var buffer: [unit_module.message_bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            write_too_many(&writer, builder.strings.strings().get(declaration.name)) catch
                unreachable;
            try builder.add_diagnostic(.too_many_items, declaration.position, writer.buffered());
        }
        try check_values(tree, node_declarations, builder, items);
    }
}

fn write_too_many(writer: *std.Io.Writer, name: []const u8) std.Io.Writer.Error!void {
    try writer.writeAll("enum ");
    try write_quoted(writer, "", name);
    try writer.print(" has more than {d} items", .{limits.items_per_enum_max});
}

/// The values of one enum's first `limits.items_per_enum_max` items, in a table that holds
/// each value with the item it first belongs to.
fn check_values(
    tree: *const ast.Ast,
    node_declarations: []const DeclarationIndex,
    builder: *Builder,
    items: []const ast.NodeIndex,
) Error!void {
    const Slot = struct { value: i32, item: DeclarationIndex };
    const slots_count = 2 * limits.items_per_enum_max;
    var slots: [slots_count]Slot = @splat(.{ .value = 0, .item = .none });
    var value: ?i32 = 0;
    for (items[0..@min(items.len, limits.items_per_enum_max)]) |item| {
        const counted = value != null;
        value = item_value(tree, item, value);
        const declared = node_declarations[item];
        if (declared.is_none()) continue;
        const known = value orelse {
            // A value out of range stops the count until the next written value.
            const written = tree.node_data[item].lhs != ast.none;
            if (written or counted) try add_out_of_range(builder, declared);
            continue;
        };
        var slot: u32 = @truncate(std.hash.Wyhash.hash(0, std.mem.asBytes(&known)));
        slot %= slots_count;
        var probes: u32 = 0;
        while (!slots[slot].item.is_none() and slots[slot].value != known) {
            assert(probes < slots_count);
            probes += 1;
            slot = (slot + 1) % slots_count;
        }
        if (slots[slot].item.is_none()) {
            slots[slot] = .{ .value = known, .item = declared };
        } else {
            try add_repeated_value(builder, declared, slots[slot].item, known);
        }
    }
}

/// An item's value: `= [-] INT`, or the one before it (`previous`) plus one, the first item
/// counting from 0. Null when it isn't a whole number (32 bits, spec §6.3) or `previous`
/// wasn't.
pub fn item_value(tree: *const ast.Ast, item: ast.NodeIndex, previous: ?i32) ?i32 {
    const node = tree.node(item);
    assert(node.tag == .enum_item);
    if (node.data.lhs == ast.none) {
        const before = previous orelse return null;
        return std.math.add(i32, before, 1) catch null;
    }
    const digits = tree.token_text(node.data.lhs);
    const magnitude = std.fmt.parseInt(i64, digits, 10) catch return null;
    const value = if (node.data.rhs == ast.none) magnitude else -magnitude;
    return std.math.cast(i32, value);
}

fn add_out_of_range(builder: *Builder, item: DeclarationIndex) Error!void {
    const declaration = builder.buffers.declarations[item.to_int()];
    assert(declaration.kind_of() == .item);
    const message = std.fmt.comptimePrint("an item's value is a whole number, from {d} to {d}", .{
        std.math.minInt(i32),
        std.math.maxInt(i32),
    });
    try builder.add_diagnostic(.limit, declaration.position, message);
}

fn add_repeated_value(
    builder: *Builder,
    item: DeclarationIndex,
    first: DeclarationIndex,
    value: i32,
) Error!void {
    assert(first.to_int() < item.to_int());
    const declarations = builder.buffers.declarations;
    const strings = builder.strings.strings();
    const declaration = declarations[item.to_int()];
    const earlier = declarations[first.to_int()];
    const place = builder.buffers.positions[earlier.position.to_int()];
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const name = strings.get(declaration.name);
    write_repeated(&writer, name, strings.get(earlier.name), value, place) catch unreachable;
    try builder.add_diagnostic(.duplicate_item_value, declaration.position, writer.buffered());
}

fn write_repeated(
    writer: *std.Io.Writer,
    name: []const u8,
    earlier: []const u8,
    value: i32,
    place: unit_module.Position,
) std.Io.Writer.Error!void {
    try write_quoted(writer, ".", name);
    try writer.print(" has the value {d}, as ", .{value});
    try write_quoted(writer, ".", earlier);
    try writer.print(" has, at {d}:{d}", .{ place.line, place.column });
}
