//! Event data at the link (spec §3.6.5, §8.7.7, M3.2.3): a case of an enum schema's marked
//! union that carries a struct names the settings its event carries. Every area of a line
//! that answers the item, or its enum, declares a variable for each field, with a starting
//! value of the field's type; and each field holds a value a setting can: a number, a truth
//! value, a text or items. A starting value whose type the code doesn't settle is left to
//! the run, as story_types.zig leaves it. The sends of story tests are checked where those
//! are read.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_types = @import("story_types.zig");

const schema_module = kreate_data.schema;
const Schema = schema_module.Schema;
const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const Resolution = story_resolve.Resolution;
const Type = story_types.Type;
const File = story_files.File;
const Unit = unit_module.Unit;
const ReferenceIndex = unit_module.ReferenceIndex;
const none = story_tree.none;

const Checking = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    types: []const Type,
    schema: *const Schema,
    file: File,
    sink: *Sink,
};

/// A case that carries event data: its item and enum in the tree, and its struct.
const Case = struct {
    item: u32,
    enum_declaration: u32,
    /// The case, among the schema's members.
    member: u32,
    /// The struct it carries, among the schema's declarations.
    data: u32,
};

/// The bytes of memory `check` needs: a schema's buffers, for the longest enum schema.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = story_data.carve_schema(&carver, longest_enum_schema(imported));
    assert(carver.used > 0);
    return carver.used;
}

fn longest_enum_schema(imported: *const Imported) u32 {
    const files = imported.listing.files;
    var longest: u32 = 0;
    for (files) |file| {
        if (file.kind != .schema or !story_data.is_enum_schema(files, file)) continue;
        longest = @max(longest, @as(u32, @intCast(file.bytes.len)));
    }
    assert(longest <= std.math.maxInt(u32));
    return longest;
}

/// Checks every case of an enum schema that carries data, against the lines that answer it
/// in `imported`'s units and the types of their areas' variables, in `memory`,
/// `memory_bytes` long.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    types: []const Type,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) void {
    assert(types.len == tree.declarations.len);
    assert(memory.len >= memory_bytes(imported));
    var carver: Carver = .init(memory);
    const buffers = story_data.carve_schema(&carver, longest_enum_schema(imported));
    const files = imported.listing.files;
    for (files) |file| {
        if (file.kind != .schema or !story_data.is_enum_schema(files, file)) continue;
        var diagnostic: kreate_data.Diagnostic = .{};
        // One that doesn't parse, story_data.zig reported.
        const schema = schema_module.parse(file.bytes, buffers, file.path, false, &diagnostic) catch
            continue;
        const checking: *const Checking = &.{
            .imported = imported,
            .tree = tree,
            .resolved = resolved,
            .types = types,
            .schema = &schema,
            .file = file,
            .sink = sink,
        };
        for (schema.declarations, 0..) |declaration, index| {
            if (declaration.kind != .@"union" or declaration.marker.kind != .@"enum") continue;
            check_union(checking, @intCast(index));
        }
    }
}

/// Each case of the marked union `union_index` that carries a struct.
fn check_union(checking: *const Checking, union_index: u32) void {
    const schema = checking.schema;
    const tree = checking.tree;
    assert(schema.declarations[union_index].kind == .@"union");
    const enum_set = story_types.Reader.enum_set(tree, schema.declaration_name(union_index));
    // An enum that clashed with another name, story_data.zig reported.
    if (enum_set.kind != .set) return;
    const first = schema.declarations[union_index].first_member;
    for (schema.members_of(union_index), first..) |member, member_index| {
        if (member.type == schema_module.none) continue;
        const payload = schema.types[member.type];
        assert(payload.tag == .named and schema.declarations[payload.child].kind == .@"struct");
        const name = schema.member_name(@intCast(member_index));
        const item = find_item(tree, enum_set.index, name) orelse continue;
        const case: Case = .{
            .item = item,
            .enum_declaration = enum_set.index,
            .member = @intCast(member_index),
            .data = payload.child,
        };
        if (first_to_carry(schema, union_index, case)) check_fields(checking, case);
        check_lines(checking, case);
    }
}

/// The item `name` of the enum `enum_declaration`, if the tree has it.
fn find_item(tree: *const Tree, enum_declaration: u32, name: []const u8) ?u32 {
    assert(tree.declarations[enum_declaration].kind == .@"enum");
    const id = tree.find_string(name) orelse return null;
    const found = tree.find(.items, id) orelse return null;
    if (found.kind != .declaration) return null;
    const declaration = tree.declarations[found.index];
    if (declaration.kind != .item or declaration.scope != enum_declaration) return null;
    return found.index;
}

/// Whether no case before `case` in its union carries the same struct: its fields are
/// told once.
fn first_to_carry(schema: *const Schema, union_index: u32, case: Case) bool {
    const first = schema.declarations[union_index].first_member;
    assert(case.member >= first);
    for (schema.members[first..case.member]) |member| {
        if (member.type == schema_module.none) continue;
        if (schema.types[member.type].child == case.data) return false;
    }
    return true;
}

/// Each field of the case's struct holds a value a setting can.
fn check_fields(checking: *const Checking, case: Case) void {
    const schema = checking.schema;
    const first = schema.declarations[case.data].first_member;
    if (schema.declarations[case.data].member_count > limits.settings_per_event_max) {
        const message = "event data holds at most 16 settings";
        const declaration = schema.declarations[case.data];
        const place = story_data.place_of(schema.source, declaration.name_start);
        checking.sink.add(checking.file.path, .limit, place, message);
    }
    for (schema.members_of(case.data), first..) |member, member_index| {
        if (field_type(checking, @intCast(member_index)) != null) continue;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        writer.writeAll("a setting holds a number, truth value, text or item, not ") catch
            unreachable;
        unit_names.write_quoted(&writer, "", schema.member_name(@intCast(member_index))) catch
            unreachable;
        const place = story_data.place_of(schema.source, member.name_start);
        checking.sink.add(checking.file.path, .data, place, writer.buffered());
    }
}

/// The type a setting of the field `member` has (§3.6.4), `unknown` where its marker names
/// no enum, or null for a field no setting can hold.
fn field_type(checking: *const Checking, member: u32) ?Type {
    return setting_type(checking.schema, checking.tree, member);
}

fn setting_type(schema: *const Schema, tree: *const Tree, member: u32) ?Type {
    const field = schema.members[member];
    const found = schema.types[field.type];
    const marker = field.marker;
    return switch (found.tag) {
        .int => .whole,
        .float => .decimal,
        .bool => .truth,
        .bytes => if (marker.kind == .none or marker.kind == .text) .text else null,
        .any, .slice => if (marker.kind == .item)
            story_types.Reader.enum_set(tree, marker.name)
        else
            null,
        .map => null,
        .named => named: {
            const declaration = schema.declarations[found.child];
            const marked = declaration.kind == .@"union" and declaration.marker.kind == .@"enum";
            if (!marked) break :named null;
            const name = schema.declaration_name(found.child);
            break :named story_types.Reader.enum_set(tree, name);
        },
    };
}

/// A setting an item's event carries (§3.6.5): its item, its name, a slice of its schema's
/// bytes, and its type, or null for a field no setting can hold, which the link reported.
pub const Field = struct {
    item: u32,
    name: []const u8,
    type: ?Type,
    /// A list of items (`[]any`), not one.
    many: bool,
    /// The event may leave it out.
    optional: bool,
};

/// The settings every item's event carries, in `fields`, which holds `count_fields`' many,
/// with `memory`, `memory_bytes` long, as scratch; with no `fields`, only their count.
pub fn collect_fields(
    imported: *const Imported,
    tree: *const Tree,
    memory: []align(memory_carver.alignment_max) u8,
    fields: ?[]Field,
) u32 {
    assert(memory.len >= memory_bytes(imported));
    var carver: Carver = .init(memory);
    const buffers = story_data.carve_schema(&carver, longest_enum_schema(imported));
    const files = imported.listing.files;
    var count: u32 = 0;
    for (files) |file| {
        if (file.kind != .schema or !story_data.is_enum_schema(files, file)) continue;
        var diagnostic: kreate_data.Diagnostic = .{};
        const schema = schema_module.parse(file.bytes, buffers, file.path, false, &diagnostic) catch
            continue;
        for (schema.declarations, 0..) |declaration, index| {
            if (declaration.kind != .@"union" or declaration.marker.kind != .@"enum") continue;
            count = collect_union(&schema, tree, @intCast(index), fields, count);
        }
    }
    assert(fields == null or count <= fields.?.len);
    return count;
}

fn collect_union(
    schema: *const Schema,
    tree: *const Tree,
    union_index: u32,
    fields: ?[]Field,
    count_before: u32,
) u32 {
    var count = count_before;
    const enum_set = story_types.Reader.enum_set(tree, schema.declaration_name(union_index));
    if (enum_set.kind != .set) return count;
    const first = schema.declarations[union_index].first_member;
    for (schema.members_of(union_index), first..) |member, member_index| {
        if (member.type == schema_module.none) continue;
        const data = schema.types[member.type].child;
        const name = schema.member_name(@intCast(member_index));
        const item = find_item(tree, enum_set.index, name) orelse continue;
        const data_first = schema.declarations[data].first_member;
        for (schema.members_of(data), data_first..) |field, field_index| {
            if (fields) |out| out[count] = .{
                .item = item,
                .name = schema.member_name(@intCast(field_index)),
                .type = setting_type(schema, tree, @intCast(field_index)),
                .many = schema.types[field.type].tag == .slice,
                .optional = schema.types[field.type].optional,
            };
            count += 1;
        }
    }
    return count;
}

/// Each `on happen` or `on use` line keyed with the case's item or its enum, and each area
/// it names.
fn check_lines(checking: *const Checking, case: Case) void {
    const imported = checking.imported;
    for (0..imported.units.len) |unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        for (unit.tables.answers) |answer| {
            if (!answers(checking, @intCast(unit_index), answer, case)) continue;
            const local = answer.declaration.to_int();
            const declaration = checking.tree.story_declaration(@intCast(unit_index), local);
            const file = checking.tree.declarations[declaration].file;
            const path = imported.listing.files[file].path;
            const areas = unit.tables.answer_areas[answer.areas.start..][0..answer.areas.count];
            for (areas) |area| {
                check_area(checking, &unit, @intCast(unit_index), path, area, case);
            }
        }
    }
}

/// Whether `answer` is a `happen` or `use` line keyed with the case's item or with its enum.
fn answers(
    checking: *const Checking,
    unit: u32,
    answer: unit_module.unit_tables.Answer,
    case: Case,
) bool {
    const event = checking.resolved.resolution(unit, answer.event.to_int());
    if (event.kind != .event) return false;
    const happen = event.index == @backingInt(story_resolve.Event.happen);
    if (!happen and event.index != @backingInt(story_resolve.Event.use)) return false;
    // `(board, .lantern)` has the item after the prop or the character.
    const reference = if (answer.key_item.is_none()) answer.key else answer.key_item;
    if (reference.is_none()) return false;
    const key = checking.resolved.resolution(unit, reference.to_int());
    if (key.kind != .declaration) return false;
    return key.index == case.item or key.index == case.enum_declaration;
}

/// The area `area` names declares a variable for each field of the case's struct, of the
/// field's type.
fn check_area(
    checking: *const Checking,
    unit: *const Unit,
    unit_index: u32,
    path: []const u8,
    area: ReferenceIndex,
    case: Case,
) void {
    const tree = checking.tree;
    const schema = checking.schema;
    const found = checking.resolved.resolution(unit_index, area.to_int());
    if (found.kind != .declaration or tree.declarations[found.index].kind != .area) return;
    const namespace = tree.declaration_namespace(found.index);
    const first = schema.declarations[case.data].first_member;
    for (schema.members_of(case.data), first..) |_, member_index| {
        const expected = field_type(checking, @intCast(member_index)) orelse continue;
        const name = schema.member_name(@intCast(member_index));
        const variable = find_variable(tree, namespace, name) orelse {
            const position = unit.position(unit.references[area.to_int()].position);
            const place: Place = .{ .line = position.line, .column = position.column };
            report_missing(checking, path, place, case, name, found.index);
            continue;
        };
        const actual = checking.types[variable];
        if (fits(expected, actual)) continue;
        report_type(checking, variable, case, expected, actual);
    }
}

/// The variable `name` of the area whose names are `namespace`, if it declares one.
fn find_variable(tree: *const Tree, namespace: story_tree.Namespace, name: []const u8) ?u32 {
    const id = tree.find_string(name) orelse return null;
    const found = tree.find(namespace, id) orelse return null;
    if (found.kind != .declaration) return null;
    if (tree.declarations[found.index].kind != .variable) return null;
    return found.index;
}

/// Whether a starting value of type `actual` takes a setting of type `expected`: a type
/// either side leaves open is the run's to check, and an empty set takes any items.
fn fits(expected: Type, actual: Type) bool {
    if (expected.kind == .unknown or actual.kind == .unknown) return true;
    if (expected.kind != actual.kind) return false;
    if (expected.kind != .set) return true;
    return expected.index == actual.index or actual.index == none;
}

/// `'.node_entered' carries 'kind': the area 'arrival' declares no such variable`.
fn report_missing(
    checking: *const Checking,
    path: []const u8,
    place: Place,
    case: Case,
    name: []const u8,
    area: u32,
) void {
    const tree = checking.tree;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Three names, cut, and a few words fit.
    unit_names.write_quoted(&writer, ".", tree.strings.get(tree.declarations[case.item].name)) catch
        unreachable;
    writer.writeAll(" carries ") catch unreachable;
    unit_names.write_quoted(&writer, "", name) catch unreachable;
    writer.writeAll(": the area ") catch unreachable;
    unit_names.write_quoted(&writer, "", tree.strings.get(tree.declarations[area].name)) catch
        unreachable;
    writer.writeAll(" declares no such variable") catch unreachable;
    checking.sink.add(path, .answer, place, writer.buffered());
}

/// `'kind' starts as a whole number; '.node_entered' carries items of 'NodeKind'`, at
/// the variable.
fn report_type(
    checking: *const Checking,
    variable: u32,
    case: Case,
    expected: Type,
    actual: Type,
) void {
    const tree = checking.tree;
    const declaration = tree.declarations[variable];
    assert(declaration.kind == .variable);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Three names, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", tree.strings.get(declaration.name)) catch unreachable;
    writer.writeAll(" starts as ") catch unreachable;
    write_type(&writer, tree, actual);
    writer.writeAll("; ") catch unreachable;
    unit_names.write_quoted(&writer, ".", tree.strings.get(tree.declarations[case.item].name)) catch
        unreachable;
    writer.writeAll(" carries ") catch unreachable;
    write_type(&writer, tree, expected);
    const path = checking.imported.listing.files[declaration.file].path;
    checking.sink.add(path, .answer, declaration.place, writer.buffered());
}

/// `a whole number`, `items of 'NodeKind'`.
fn write_type(writer: *std.Io.Writer, tree: *const Tree, the_type: Type) void {
    assert(the_type.kind != .unknown);
    const words = switch (the_type.kind) {
        .whole => "a whole number",
        .decimal => "a decimal",
        .truth => "a truth value",
        .text => "a text",
        .plural => "a plural text",
        .data => "a data value",
        .set => "items",
        .unknown => unreachable,
    };
    writer.writeAll(words) catch unreachable;
    if (the_type.kind != .set or the_type.index == none) return;
    writer.writeAll(" of ") catch unreachable;
    const name = tree.strings.get(tree.declarations[the_type.index].name);
    unit_names.write_quoted(writer, "", name) catch unreachable;
}
