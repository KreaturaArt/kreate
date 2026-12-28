//! The starting values the shipped data gives (spec §4.2): each folder's and character's
//! variable worked out by the runtime's evaluator, on the units' code and the documents as
//! they ship. The run works them out again when a new story state is made, on the data in
//! place then; the linker works them out for its tests and dumps, so a sample's golden shows
//! what a new game starts with.
//!
//! `Env` is the evaluator's environment over the link: the units' code and strings, the
//! resolved references, and the documents. A story that reaches here has no diagnostics, so
//! its starting values read no state (story_reach.zig) and its paths into data are there.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const runtime = @import("runtime");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_paths = @import("story_paths.zig");
const story_documents = @import("story_documents.zig");

const values = runtime.values;
const operators = runtime.operators;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Error = evaluate.Error;
const Carver = memory_carver.Carver;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const PathEnd = story_paths.PathEnd;
const Documents = story_documents.Documents;
const Marker = kreate_data.schema.Marker;
const Document = kreate_data.document.Document;
const no_node = kreate_data.document.none;
const none = story_tree.none;

/// Words of heap and values of stack an evaluation has: ample for the samples, and an
/// evaluation that needs more fails with its limit's error, as at run time.
const heap_words = 16 * 1024;
const stack_values = 4 * 1024;

const Buffers = struct {
    item_starts: []u32,
    item_values: []i32,
    item_names: [][]const u8,
    enum_names: [][]const u8,
    /// Each enum's place among the enums, by declaration, else `none`; each item's place in
    /// its enum.
    enum_places: []u32,
    item_places: []u32,
    /// Each enum's declaration, by its place.
    enum_declarations: []u32,
    /// Each function's and variable's record in its unit, else `none`.
    records: []u32,
    heap: []u64,
    stack: []Value,
    ends: []u32,

    fn carve(carver: *Carver, tree: *const Tree) Buffers {
        var enums: u32 = 0;
        var items: u32 = 0;
        for (tree.declarations) |declaration| {
            if (declaration.kind == .@"enum") enums += 1;
            if (declaration.kind == .item) items += 1;
        }
        const declarations: u32 = @intCast(tree.declarations.len);
        const buffers: Buffers = .{
            .item_starts = carver.take(u32, enums + 1),
            .item_values = carver.take(i32, items),
            .item_names = carver.take([]const u8, items),
            .enum_names = carver.take([]const u8, enums),
            .enum_places = carver.take(u32, declarations),
            .item_places = carver.take(u32, declarations),
            .enum_declarations = carver.take(u32, enums),
            .records = carver.take(u32, declarations),
            .heap = carver.take(u64, heap_words),
            .stack = carver.take(Value, stack_values),
            .ends = carver.take(u32, stack_values),
        };
        assert(carver.counting or buffers.item_starts.len == enums + 1);
        return buffers;
    }
};

/// The bytes of memory `Env.init` needs.
pub fn memory_bytes(tree: *const Tree) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, tree);
    assert(carver.used > 0);
    return carver.used;
}

pub const Env = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    documents: *const Documents,
    ends: []const PathEnd,
    buffers: Buffers,
    enums_table: values.Enums,

    /// The environment, in `memory`, `memory_bytes(tree)` long.
    pub fn init(
        imported: *const Imported,
        tree: *const Tree,
        resolved: *const Resolved,
        documents: *const Documents,
        ends: []const PathEnd,
        memory: []align(memory_carver.alignment_max) u8,
    ) Env {
        assert(memory.len >= memory_bytes(tree));
        assert(ends.len == resolved.resolutions.len);
        var carver: Carver = .init(memory);
        const buffers: Buffers = .carve(&carver, tree);
        add_enums(imported, tree, buffers);
        add_records(imported, tree, buffers.records);
        return .{
            .imported = imported,
            .tree = tree,
            .resolved = resolved,
            .documents = documents,
            .ends = ends,
            .buffers = buffers,
            .enums_table = .{
                .item_starts = buffers.item_starts,
                .item_values = buffers.item_values,
                .item_names = buffers.item_names,
                .enum_names = buffers.enum_names,
            },
        };
    }

    pub fn code(env: *const Env, source: u32) evaluate.Code {
        const tables = env.imported.unit(source).tables;
        return .{ .opcodes = tables.code_opcodes, .operands = tables.code_operands };
    }

    pub fn text(env: *const Env, source: u32, string: u32) []const u8 {
        return env.imported.unit(source).strings.get(@fromBackingInt(string));
    }

    pub fn load(env: *const Env, source: u32, reference: u32, heap: *Heap) Error!evaluate.Load {
        const resolution = env.resolved.resolution(source, reference);
        const unit = env.imported.unit(source);
        const has_fields = resolution.names_taken < unit.references[reference].names_count;
        // A starting value reads no folder, event or state: the reach rule saw to it.
        if (resolution.kind == .data_file) {
            return .{ .value = try env.end_value(source, reference, heap) };
        }
        assert(resolution.kind == .declaration);
        const declaration = env.tree.declarations[resolution.index];
        switch (declaration.kind) {
            .parameter => {
                const function = declaration.scope;
                assert(env.tree.declarations[function].kind == .function);
                const place = resolution.index - function - 1;
                return .{ .parameter = .{ .place = place, .fields = has_fields } };
            },
            .function => {
                // A step into a function's value waits for types (M3.1.8).
                if (has_fields) return error.DataMissing;
                return .{ .call = env.callable_of(resolution.index) };
            },
            .item => {
                if (has_fields) return .{ .value = try env.end_value(source, reference, heap) };
                return .{ .value = try env.item_value(resolution.index, heap) };
            },
            .@"enum" => {
                const place = env.buffers.enum_places[resolution.index];
                return .{ .value = try values.all_items(heap, &env.enums_table, place) };
            },
            else => unreachable,
        }
    }

    /// A typed parameter's path past its name: its item's entry, then each field.
    pub fn fields(
        env: *const Env,
        source: u32,
        reference: u32,
        base: Value,
        heap: *Heap,
    ) Error!Value {
        const resolution = env.resolved.resolution(source, reference);
        const unit = env.imported.unit(source);
        const path = unit.references[reference];
        var value = base;
        var position = resolution.names_taken;
        while (position < path.names_count) : (position += 1) {
            const local = unit.reference_names[path.names_start + position];
            const name = env.tree.strings.get(env.tree.story_string(source, local));
            value = try env.step(value, name, heap);
        }
        return value;
    }

    pub fn callable(env: *const Env, source: u32, reference: u32) ?evaluate.Callable {
        const resolution = env.resolved.resolution(source, reference);
        assert(resolution.kind == .declaration);
        const function = resolution.index;
        const unit = env.tree.declarations[function].unit;
        const record = env.imported.unit(unit).tables.functions[env.buffers.records[function]];
        if (record.flags.@"extern") return null;
        return env.callable_of(function);
    }

    pub fn arguments(env: *const Env, source: u32, reference: u32) u32 {
        return env.imported.unit(source).references[reference].detail;
    }

    pub fn call_extern(
        env: *const Env,
        source: u32,
        reference: u32,
        arguments_given: []const Value,
        heap: *Heap,
    ) Error!Value {
        _ = .{ env, source, reference, arguments_given, heap };
        // A starting value calls no extern function: the reach rule saw to it.
        unreachable;
    }

    pub fn arm(env: *const Env, source: u32, index: u32) evaluate.Arm {
        const found = env.imported.unit(source).tables.arms[index];
        return .{
            .condition = .{ .start = found.condition.start, .count = found.condition.count },
            .value = .{ .start = found.value.start, .count = found.value.count },
        };
    }

    pub fn pieces(env: *const Env, source: u32, message: u32) evaluate.Range {
        const range = env.imported.unit(source).tables.messages[message].pieces;
        return .{ .start = range.start, .count = range.count };
    }

    pub fn piece(env: *const Env, source: u32, index: u32) evaluate.Piece {
        const unit = env.imported.unit(source);
        const found = unit.tables.message_pieces[index];
        const kind: evaluate.Piece.Kind = switch (found.kind_of()) {
            inline else => |tag| @field(evaluate.Piece.Kind, @tagName(tag)),
        };
        return .{
            .kind = kind,
            .text = unit.strings.get(found.text),
            .code = .{ .start = found.code.start, .count = found.code.count },
            .builtin = @bitCast(found.builtin),
        };
    }

    pub fn enums(env: *const Env) *const values.Enums {
        return &env.enums_table;
    }

    pub fn format(env: *const Env) operators.Format {
        _ = env;
        return .{};
    }

    /// English: `one` for 1, else `other` (§10.1.2). The source language is English.
    pub fn plural_choice(env: *const Env, number: Value) Error!u32 {
        _ = env;
        return switch (number) {
            .whole => |whole| if (whole == 1) 0 else 1,
            .decimal => 1,
            else => error.TypeMismatch,
        };
    }

    /// `@field`, `@count` of data and `@plural_of`; a starting value reaches no other.
    pub fn builtin(env: *const Env, id: u8, given: []const Value, heap: *Heap) Error!Value {
        const name = @import("core").builtins.builtins[id].name;
        if (std.mem.eql(u8, name, "@field")) {
            var value = given[0];
            for (given[1..]) |key| value = try env.step_by_key(value, key, heap);
            return value;
        }
        if (std.mem.eql(u8, name, "@count")) {
            const data = switch (given[0]) {
                .data => |data| data,
                else => return error.TypeMismatch,
            };
            const document = &env.documents.reads[data.data_file].?.document;
            return .{ .whole = @intCast(document.node(data.node).child_count) };
        }
        assert(std.mem.eql(u8, name, "@plural_of"));
        const forms = switch (given[1]) {
            .plural => |plural| plural,
            else => return error.TypeMismatch,
        };
        const document = &env.documents.reads[forms.data_file].?.document;
        const array = document.node(forms.node);
        if (array.child_count == 0) return heap.add_text("");
        const choice = @min(try env.plural_choice(given[0]), array.child_count - 1);
        const form = nth_child(document, forms.node, choice);
        return env.text_of_node(document, form, heap);
    }

    fn callable_of(env: *const Env, function: u32) evaluate.Callable {
        const unit = env.tree.declarations[function].unit;
        const record = env.imported.unit(unit).tables.functions[env.buffers.records[function]];
        return .{
            .source = unit,
            .parameters = record.parameters_count,
            .table = record.flags.table,
            .value = .{ .start = record.value.start, .count = record.value.count },
            .arms = .{ .start = record.arms.start, .count = record.arms.count },
        };
    }

    /// The one-item set of the item declared at `declaration`.
    fn item_value(env: *const Env, declaration: u32, heap: *Heap) Error!Value {
        const scope = env.tree.declarations[declaration].scope;
        const place = env.buffers.enum_places[scope];
        return values.item(heap, &env.enums_table, place, env.buffers.item_places[declaration]);
    }

    /// The shipped value where a reference's path into data ends.
    fn end_value(env: *const Env, source: u32, reference: u32, heap: *Heap) Error!Value {
        const end = env.ends[env.resolved.unit_reference_starts[source] + reference];
        // A data file's or an item's path was followed in the shipped document.
        assert(end.data_file != none and end.node != no_node);
        return env.node_value(end.data_file, end.type, end.node, end.marker, heap);
    }

    /// The value at `node` of a data file's document, of schema type `type`.
    fn node_value(
        env: *const Env,
        data_file: u32,
        type_index: u32,
        node: u32,
        marker: Marker,
        heap: *Heap,
    ) Error!Value {
        const read = &env.documents.reads[data_file].?;
        const document = &read.document;
        const found = document.node(node);
        if (found.tag == .null) return error.DataNull;
        const expected = read.schema.types[type_index];
        const data: Value = .{
            .data = .{ .data_file = data_file, .node = node, .type = type_index },
        };
        switch (expected.tag) {
            .int => {
                const integer = kreate_data.values.parse_integer(document.text(node)).?;
                return .{ .whole = std.math.cast(i32, integer) orelse return error.OutOfRange };
            },
            .float => {
                const float = kreate_data.values.parse_float(document.text(node));
                return .{ .decimal = @floatCast(float) };
            },
            .bool => return .{ .truth = found.tag == .true },
            .bytes => return env.text_of_node(document, node, heap),
            .any => return env.item_by_name(marker.name, document.name(node), heap),
            .map => return data,
            .slice => return if (marker.kind == .plural) .{ .plural = data.data } else data,
            .named => {
                const declaration = read.schema.declarations[expected.child];
                if (declaration.kind != .@"union") return data;
                const enum_name = read.schema.declaration_name(expected.child);
                return env.item_by_name(enum_name, document.name(node), heap);
            },
        }
    }

    fn text_of_node(
        env: *const Env,
        document: *const Document,
        node: u32,
        heap: *Heap,
    ) Error!Value {
        _ = env;
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const found = document.node(node);
        // The check found every string short enough.
        const span = document.text(node);
        const decoded = kreate_data.values.decode_string(found.tag, span, &buffer) catch
            unreachable;
        return heap.add_text(decoded);
    }

    /// The item `item_name` of the enum `enum_name`, as a one-item set: data names one.
    fn item_by_name(
        env: *const Env,
        enum_name: []const u8,
        item_name: []const u8,
        heap: *Heap,
    ) Error!Value {
        const tree = env.tree;
        // The check and the tree found the enum and its item.
        const enum_found = tree.find(.items, tree.find_string(enum_name).?).?;
        const item_found = tree.find(.items, tree.find_string(item_name).?).?;
        assert(tree.declarations[item_found.index].scope == enum_found.index);
        return env.item_value(item_found.index, heap);
    }

    /// The entry of a one-item set's item, in its enum's keyed map.
    fn item_entry(env: *const Env, set: values.Set, heap: *Heap) Error!values.Node {
        const context: operators.Context = .{ .heap = heap, .enums = &env.enums_table };
        if (operators.count(context, set) != 1) return error.DataMissing;
        const member = operators.lowest_highest(context, set).?.lowest;
        const enum_declaration = env.buffers.enum_declarations[member.enum_index];
        const map = env.documents.keyed_map(enum_declaration) orelse return error.DataMissing;
        const start = env.enums_table.item_starts[member.enum_index];
        const name = env.enums_table.item_names[start + member.place];
        const node = env.documents.entry(env.tree, map, name) orelse return error.DataMissing;
        return .{ .data_file = map.data_file, .node = node, .type = map.entry_type };
    }

    /// A step by `name` into a data value, or into an item's entry first.
    fn step(env: *const Env, value: Value, name: []const u8, heap: *Heap) Error!Value {
        const data = switch (value) {
            .data => |data| data,
            .set => |set| try env.item_entry(set, heap),
            else => return error.TypeMismatch,
        };
        const read = &env.documents.reads[data.data_file].?;
        const expected = read.schema.types[data.type];
        switch (expected.tag) {
            .named => {
                const member = read.schema.find_member(expected.child, name) orelse
                    return error.DataMissing;
                const node = story_paths.field_value(&read.document, data.node, name);
                if (node == no_node) return error.DataNull;
                const field = read.schema.members[member];
                return env.node_value(data.data_file, field.type, node, field.marker, heap);
            },
            .map => {
                const node = story_paths.entry_value(&read.document, data.node, name);
                if (node == no_node) return error.DataMissing;
                return env.node_value(data.data_file, expected.child, node, .{}, heap);
            },
            else => return error.DataMissing,
        }
    }

    /// `@field`'s key: a text or an item names a field or an entry, a whole number an
    /// array's element (§3.6.2).
    fn step_by_key(env: *const Env, value: Value, key: Value, heap: *Heap) Error!Value {
        switch (key) {
            .text => |key_text| return env.step(value, heap.text_bytes(key_text), heap),
            .set => |set| {
                const context: operators.Context = .{ .heap = heap, .enums = &env.enums_table };
                if (operators.count(context, set) != 1) return error.NotOneItem;
                const member = operators.lowest_highest(context, set).?.lowest;
                const start = env.enums_table.item_starts[member.enum_index];
                return env.step(value, env.enums_table.item_names[start + member.place], heap);
            },
            .whole => |index| {
                const data = switch (value) {
                    .data => |data| data,
                    else => return error.TypeMismatch,
                };
                const read = &env.documents.reads[data.data_file].?;
                const expected = read.schema.types[data.type];
                if (expected.tag != .slice) return error.DataMissing;
                const array = read.document.node(data.node);
                if (index < 0 or index >= array.child_count) return error.DataMissing;
                const node = nth_child(&read.document, data.node, @intCast(index));
                return env.node_value(data.data_file, expected.child, node, .{}, heap);
            },
            else => return error.TypeMismatch,
        }
    }
};

/// The `index`th child of a container.
fn nth_child(document: *const Document, node: u32, index: u32) u32 {
    const found = document.node(node);
    assert(index < found.child_count);
    var child = found.first_child;
    for (0..index) |_| child = document.node(child).next_sibling;
    return child;
}

/// Each enum's place and items, each item's place and value, in the tree's order. A data
/// enum's items are numbered from 1, as a script's without values (§4.3.1).
fn add_enums(imported: *const Imported, tree: *const Tree, buffers: Buffers) void {
    @memset(buffers.enum_places, none);
    @memset(buffers.item_places, none);
    var enums: u32 = 0;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        buffers.enum_places[index] = enums;
        buffers.enum_declarations[enums] = @intCast(index);
        buffers.enum_names[enums] = tree.strings.get(declaration.name);
        enums += 1;
    }
    // Counted per enum in the slot after its own, then summed into starts.
    @memset(buffers.item_starts, 0);
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .item) continue;
        const place = buffers.enum_places[declaration.scope];
        buffers.item_places[index] = buffers.item_starts[place + 1];
        buffers.item_starts[place + 1] += 1;
    }
    for (1..buffers.item_starts.len) |place| {
        buffers.item_starts[place] += buffers.item_starts[place - 1];
    }
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .item) continue;
        const slot = buffers.item_starts[buffers.enum_places[declaration.scope]] +
            buffers.item_places[index];
        buffers.item_names[slot] = tree.strings.get(declaration.name);
        buffers.item_values[slot] = @intCast(buffers.item_places[index] + 1);
    }
    for (0..imported.units.len) |unit| {
        for (imported.unit(@intCast(unit)).tables.items) |found| {
            const index = tree.story_declaration(@intCast(unit), found.declaration.to_int());
            const slot = buffers.item_starts[buffers.enum_places[tree.declarations[index].scope]] +
                buffers.item_places[index];
            buffers.item_values[slot] = found.value;
        }
    }
    assert(buffers.item_starts[enums] == buffers.item_values.len);
}

fn add_records(imported: *const Imported, tree: *const Tree, records: []u32) void {
    assert(records.len == tree.declarations.len);
    @memset(records, none);
    for (0..imported.units.len) |index| {
        const unit: u32 = @intCast(index);
        const tables = imported.unit(unit).tables;
        for (tables.functions, 0..) |function, record| {
            records[tree.story_declaration(unit, function.declaration.to_int())] = @intCast(record);
        }
        for (tables.variables, 0..) |variable, record| {
            records[tree.story_declaration(unit, variable.declaration.to_int())] = @intCast(record);
        }
    }
}

/// Each folder's and character's variable and the value its starting value gives on the
/// shipped data, or the run-time error it meets, a line each: `coins 7`, `title "Day 3."`.
pub fn write(env: *Env, writer: *std.Io.Writer) !void {
    const tree = env.tree;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .variable) continue;
        const scoped = declaration.scope != none;
        if (scoped and tree.declarations[declaration.scope].kind != .character) continue;
        const unit = env.imported.unit(declaration.unit);
        const record = unit.tables.variables[env.buffers.records[index]];
        var heap: Heap = .{ .words = env.buffers.heap };
        var evaluator: evaluate.Evaluator(Env) = .init(
            env,
            &heap,
            env.buffers.stack,
            env.buffers.ends,
            limits.evaluation_steps_per_starting_value_max,
        );
        try writer.print("{s} ", .{tree.strings.get(declaration.name)});
        const range: evaluate.Range = .{ .start = record.value.start, .count = record.value.count };
        const value = evaluator.run(declaration.unit, range) catch |failure| {
            try writer.print("error {t}\n", .{failure});
            continue;
        };
        try write_shown(env, &heap, writer, value);
        try writer.writeAll("\n");
    }
}

fn write_shown(env: *const Env, heap: *Heap, writer: *std.Io.Writer, value: Value) !void {
    const context: operators.Context = .{ .heap = heap, .enums = &env.enums_table };
    switch (value) {
        .text => |text| try writer.print("\"{s}\"", .{heap.text_bytes(text)}),
        .set => {
            try writer.writeAll("[");
            try operators.write_value(context, writer, value);
            try writer.writeAll("]");
        },
        .data => |data| try writer.print("data {s}", .{
            env.tree.strings.get(env.tree.data_files[data.data_file].name),
        }),
        .plural => try writer.writeAll("plural"),
        .reference => unreachable,
        else => try operators.write_value(context, writer, value),
    }
}
