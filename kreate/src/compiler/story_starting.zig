//! The starting values the shipped data gives (spec §4.2): each folder's and character's
//! variable worked out by the runtime's evaluator, on the linked story's code and the
//! documents as they ship. The run works them out again when a new story state is made, on
//! the data in place then; the linker works them out for its tests and dumps, so a sample's
//! golden shows what a new game starts with.
//!
//! `Env` is the evaluator's environment over the linked story (story_linked.zig): its code,
//! whose operands name targets, its strings, tables and paths, and the documents. A story
//! that links has no diagnostics, so its starting values read no state (story_reach.zig) and
//! its paths into data are there.
//!
//! With a language pack (`set_pack`), it reads the pack's story, whose strings, code and paths
//! are the story's and then the pack's. What it works out stays the source's: only a copy with
//! `is_printing`, which a printed line and the host's reads make, gives the translations
//! beside the texts (`values.Text`), and reads the data files that the language has of its own
//! (spec §10.1.7). There a data value is a node of the language's document; `printed` gives
//! that of one which the state holds, a node of the story's.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const runtime = @import("runtime");
const memory_carver = @import("memory_carver.zig");
const pack_image = @import("pack_image.zig");
const replaced_texts = @import("replaced_texts.zig");
const story_tree = @import("story_tree.zig");
const story_linked = @import("story_linked.zig");
const story_node_paths = @import("story_node_paths.zig");
const story_paths = @import("story_paths.zig");
const story_documents = @import("story_documents.zig");

const values = runtime.values;
const operators = runtime.operators;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Error = evaluate.Error;
const Carver = memory_carver.Carver;
const Pack = pack_image.Pack;
const Tree = story_tree.Tree;
const Linked = story_linked.Linked;
const Target = @import("core").code.Target;
const Language = @import("core").Language;
const Documents = story_documents.Documents;
const Read = @import("story_data.zig").Read;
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
    /// Each item's name in the pack's language, or its identifier.
    item_names_translated: [][]const u8,
    enum_names: [][]const u8,
    /// Each enum's place among the enums, by declaration, else `none`; each item's place in
    /// its enum.
    enum_places: []u32,
    item_places: []u32,
    /// Each enum's declaration, by its place.
    enum_declarations: []u32,
    /// Each variable's record, else `none`.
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
            .item_names_translated = carver.take([]const u8, items),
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
    /// The story, or with a pack the pack's.
    linked: *const Linked,
    /// The story, whose lines are the source language's.
    source: *const Linked,
    pack: ?*const Pack = null,
    /// Whether what is worked out is to be printed, or shown by the host, in the pack's
    /// language.
    is_printing: bool = false,
    tree: *const Tree,
    /// The documents as they ship, but for those the host replaced (§3.6.9).
    documents: Documents,
    /// By data file, the translations that came with the host's document of it, or nothing where
    /// no host replaces one.
    data_packs: []const replaced_texts.DataPacks = &.{},
    /// Whether one is replaced: then a path is followed anew, as its shipped end is stale.
    replaced: bool = false,
    buffers: Buffers,
    enums_table: values.Enums,
    /// The story's source language (§10.1.5).
    language: Language,

    /// The environment, in `memory`, `memory_bytes(tree)` long.
    pub fn init(linked: *const Linked, memory: []align(memory_carver.alignment_max) u8) Env {
        const tree = &linked.tree;
        assert(memory.len >= memory_bytes(tree));
        assert(linked.targets.len == linked.references.len);
        var carver: Carver = .init(memory);
        const buffers: Buffers = .carve(&carver, tree);
        add_enums(linked, buffers);
        add_records(linked, buffers.records);
        return .{
            .linked = linked,
            .source = linked,
            .tree = tree,
            .documents = linked.documents,
            .buffers = buffers,
            .enums_table = .{
                .item_starts = buffers.item_starts,
                .item_values = buffers.item_values,
                .item_names = buffers.item_names,
                .enum_names = buffers.enum_names,
            },
            .language = linked.source_language(),
        };
    }

    /// Reads the pack `pack` of the source story, or none.
    pub fn set_pack(env: *Env, pack: ?*const Pack) void {
        assert(!env.is_printing);
        env.pack = pack;
        env.linked = if (pack) |own| &own.linked else env.source;
        const buffers = &env.buffers;
        const item_names = buffers.item_names_translated;
        @memcpy(item_names, buffers.item_names);
        const own = pack orelse return;
        for (env.tree.declarations, 0..) |declaration, index| {
            if (declaration.kind != .item) continue;
            const name = own.item_name(@intCast(index)) orelse continue;
            const start = buffers.item_starts[buffers.enum_places[declaration.scope]];
            item_names[start + buffers.item_places[index]] = name;
        }
    }

    /// The environment that gives the pack's texts beside the source's, if there is a pack.
    pub fn printing(env: *const Env) Env {
        var copy = env.*;
        copy.is_printing = env.pack != null;
        return copy;
    }

    /// Data file `data_file` as it is read now: the host's document of it (§3.6.9), or while
    /// printing the language's, or the story's.
    fn read_of(env: *const Env, data_file: u32) *const Read {
        const own = &env.documents.reads[data_file].?;
        if (!env.is_printing) return own;
        const shipped = &env.source.documents.reads[data_file].?;
        if (own.document.nodes.ptr != shipped.document.nodes.ptr) return own;
        return if (env.pack.?.data[data_file]) |*overlay| overlay else own;
    }

    /// Whether some data file reads as another document than the story's.
    fn has_other_data(env: *const Env) bool {
        return env.replaced or (env.is_printing and env.pack.?.parts.overlays.len > 0);
    }

    /// `value`, which the state or the host holds, as it is read while printing: data of a file
    /// that the language has of its own is the value at the same place there.
    pub fn printed(env: *const Env, value: Value) Error!Value {
        return env.moved(value, .into_language);
    }

    /// The other way, for a value that a printed line gives the host.
    pub fn unprinted(env: *const Env, value: Value) Error!Value {
        return env.moved(value, .from_language);
    }

    fn moved(
        env: *const Env,
        value: Value,
        direction: enum { into_language, from_language },
    ) Error!Value {
        if (!env.is_printing) return value;
        var data = switch (value) {
            .data, .plural => |data| data,
            else => return value,
        };
        const own = &env.documents.reads[data.data_file].?;
        const printed_read = env.read_of(data.data_file);
        if (printed_read == own) return value;
        const from, const into = switch (direction) {
            .into_language => .{ own, printed_read },
            .from_language => .{ printed_read, own },
        };
        data.node = story_node_paths.find_same(from, data.node, data.type, into) orelse
            return error.DataMissing;
        return if (value == .data) .{ .data = data } else .{ .plural = data };
    }

    pub fn code(env: *const Env) evaluate.Code {
        const tables = &env.linked.tables;
        return .{ .opcodes = tables.code_opcodes, .operands = tables.code_operands };
    }

    pub fn text(env: *const Env, string: u32) []const u8 {
        return env.linked.strings.get(@fromBackingInt(string));
    }

    pub fn load(env: *const Env, operand: u32, heap: *Heap) Error!evaluate.Load {
        const target: Target = @bitCast(operand);
        // A starting value reads no folder, event or state: the reach rule saw to it.
        switch (target.kind) {
            .path => {
                const path = env.linked.paths[target.index];
                switch (path.start.kind) {
                    .parameter => return .{ .parameter = .{
                        .place = path.start.index,
                        .fields = path.steps.count > 0,
                    } },
                    // A step into a function's value is the run's to try.
                    .function => return error.DataMissing,
                    .data_file, .item => {},
                    else => unreachable,
                }
                if (env.has_other_data()) return .{ .value = try env.follow(&path, heap) };
                // A data file's or an item's path was followed in the shipped document.
                const end = path.end;
                assert(end.data_file != none);
                const node = end.node;
                // An optional field that is left out is null (node_value).
                const value = try env.node_value(end.data_file, end.type, node, end.marker, heap);
                return .{ .value = value };
            },
            .parameter => return .{ .parameter = .{ .place = target.index, .fields = false } },
            .function => return .{ .call = env.callable_of(target.index) },
            .item => return .{ .value = try env.item_value(target.index, heap) },
            .@"enum" => {
                const place = env.buffers.enum_places[target.index];
                return .{ .value = try values.all_items(heap, &env.enums_table, place) };
            },
            else => unreachable,
        }
    }

    /// The value at the end of a data file's or an item's path in the documents as they are:
    /// another than the story's may lack an entry, or hold another item to step through.
    fn follow(env: *const Env, path: *const story_linked.Path, heap: *Heap) Error!Value {
        assert(env.has_other_data());
        var value = switch (path.start.kind) {
            .data_file => try env.data_file_value(path.start.index, heap),
            .item => try env.item_value(path.start.index, heap),
            else => unreachable,
        };
        for (env.linked.path_steps[path.steps.start..][0..path.steps.count]) |step_name| {
            value = try env.step(value, env.linked.strings.get(step_name), heap);
        }
        return value;
    }

    /// A typed parameter's path past its name: its item's entry, then each field.
    pub fn fields(env: *const Env, operand: u32, base: Value, heap: *Heap) Error!Value {
        const target: Target = @bitCast(operand);
        assert(target.kind == .path);
        const path = env.linked.paths[target.index];
        var value = base;
        for (env.linked.path_steps[path.steps.start..][0..path.steps.count]) |step_name| {
            value = try env.step(value, env.linked.strings.get(step_name), heap);
        }
        return value;
    }

    pub fn callable(env: *const Env, operand: u32) ?evaluate.Callable {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function);
        const record = env.linked.tables.functions[target.index];
        if (record.flags.@"extern") return null;
        return env.callable_of(target.index);
    }

    pub fn arguments(env: *const Env, operand: u32) u32 {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function);
        return env.linked.tables.functions[target.index].parameters_count;
    }

    /// The call's arguments are of its function's parameters' types (§4.5.8).
    pub fn check_arguments(
        env: *const Env,
        operand: u32,
        given: []const Value,
        heap: *const Heap,
    ) Error!void {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function);
        const function = env.linked.tables.functions[target.index];
        return env.check_parameters(function.declaration.to_int(), given, heap);
    }

    /// Each of `given` is of the type of its parameter, if it has one: a function's or a
    /// routine's, the declaration `owner`. One of an enum is one item of it, and a whole
    /// number is in its range.
    pub fn check_parameters(
        env: *const Env,
        owner: u32,
        given: []const Value,
        heap: *const Heap,
    ) Error!void {
        const parameters = env.linked.parameter_types[owner + 1 ..][0..given.len];
        for (parameters, given, owner + 1..) |parameter, value, declaration| {
            assert(env.tree.declarations[declaration].kind == .parameter);
            const fits = switch (parameter.kind_of()) {
                .unknown => true,
                .whole => value == .whole,
                .decimal => value == .decimal,
                .truth => value == .truth,
                .text => value == .text,
                .set => value == .set and values.place_of_item(
                    heap,
                    value.set,
                    env.buffers.enum_places[parameter.enum_declaration],
                ) != null,
                // No parameter's type (`ParameterType.fits`).
                .plural, .data => unreachable,
            };
            if (!fits) return error.TypeMismatch;
            if (value == .whole and !parameter.range.contains(value.whole)) {
                return error.OutOfRange;
            }
        }
    }

    pub fn call_extern(
        env: *const Env,
        operand: u32,
        arguments_given: []const Value,
        heap: *Heap,
    ) Error!?Value {
        _ = .{ env, operand, arguments_given, heap };
        // A starting value calls no extern function: the reach rule saw to it.
        unreachable;
    }

    pub fn fallback(env: *const Env, operand: u32) evaluate.Callable {
        _ = .{ env, operand };
        // A starting value calls no extern function: the reach rule saw to it.
        unreachable;
    }

    pub fn arm(env: *const Env, index: u32) evaluate.Arm {
        const found = env.linked.tables.arms[index];
        return .{
            .condition = .{ .start = found.condition.start, .count = found.condition.count },
            .value = .{ .start = found.value.start, .count = found.value.count },
        };
    }

    /// The language of message `message`'s translation, for a line that is printed, or null.
    pub fn translation(env: *const Env, message: u32) ?Language {
        if (!env.is_printing) return null;
        return env.pack.?.language_of(message);
    }

    /// The story whose messages are the lines in `language`, null for the source's.
    pub fn lines_of(env: *const Env, language: ?Language) *const Linked {
        assert(language == null or env.pack != null);
        return if (language == null) env.source else env.linked;
    }

    pub fn pieces(env: *const Env, message: u32, language: ?Language) evaluate.Range {
        const range = env.lines_of(language).tables.messages[message].pieces;
        return .{ .start = range.start, .count = range.count };
    }

    pub fn piece(env: *const Env, index: u32, language: ?Language) evaluate.Piece {
        const found = env.lines_of(language).tables.message_pieces[index];
        const kind: evaluate.Piece.Kind = switch (found.kind_of()) {
            inline else => |tag| @field(evaluate.Piece.Kind, @tagName(tag)),
        };
        return .{
            .kind = kind,
            .text = env.linked.strings.get(found.text),
            .code = .{ .start = found.code.start, .count = found.code.count },
            .builtin = @bitCast(found.builtin),
        };
    }

    pub fn enums(env: *const Env) *const values.Enums {
        return &env.enums_table;
    }

    /// How a line in `language` prints its values: null for the source's.
    pub fn format(env: *const Env, language: ?Language) operators.Format {
        var result: operators.Format = .of(language orelse env.language);
        if (language == null) return result;
        assert(env.pack != null);
        result.item_names = env.buffers.item_names_translated;
        result.is_translated = true;
        return result;
    }

    /// The choice of `{@plural(n): …}` for `number` in a line in `language`, and the form of a
    /// plural text (§10.1.2): null for the source's.
    pub fn plural_choice(env: *const Env, number: Value, language: ?Language) Error!u32 {
        return operators.plural_form_index(language orelse env.language, number);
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
            const document = &env.read_of(data.data_file).document;
            return .{ .whole = @intCast(document.node(data.node).child_count) };
        }
        assert(std.mem.eql(u8, name, "@plural_of"));
        const forms = switch (given[1]) {
            .plural => |plural| plural,
            else => return error.TypeMismatch,
        };
        return env.plural_form(given[0], forms, heap);
    }

    /// The form of the plural text `forms` for `number` (§3.6.7); the last, for one it lacks.
    pub fn plural_form(
        env: *const Env,
        number: Value,
        forms: values.Node,
        heap: *Heap,
    ) Error!Value {
        const document = &env.read_of(forms.data_file).document;
        const array = document.node(forms.node);
        if (array.child_count == 0) return heap.add_text("");
        const choice = @min(try env.plural_choice(number, null), array.child_count - 1);
        const form = nth_child(document, forms.node, choice);
        const text_found = try text_of_node(document, form, heap);
        const found = env.data_translation(forms.data_file, forms.node) orelse return text_found;
        const own_choice = try env.plural_choice(number, found.language);
        const added = try heap.add_text(found.form(own_choice));
        return heap.with_translation(text_found.text, added.text);
    }

    /// The translation of the marked text at `node` of a data file, or null for one that
    /// prints as the document has it. It stays as long as the pack does.
    pub fn text_translation(env: *const Env, data_file: u32, node: u32) ?[]const u8 {
        const found = env.data_translation(data_file, node) orelse return null;
        return found.form(0);
    }

    /// The translation of the marked data at `node`, for a line that is printed, or null. A
    /// file that the language has of its own holds none.
    fn data_translation(env: *const Env, data_file: u32, node: u32) ?replaced_texts.Translation {
        if (!env.is_printing) return null;
        return replaced_texts.translation_of(env.pack.?, &.{
            .linked = env.source,
            .data_file = data_file,
            .read = env.read_of(data_file),
            .node = node,
            .data_packs = env.data_packs_of(data_file),
        });
    }

    /// What the host gave with its document of the data file.
    pub fn data_packs_of(env: *const Env, data_file: u32) replaced_texts.DataPacks {
        return if (env.data_packs.len == 0) &.{} else env.data_packs[data_file];
    }

    /// The function of the record `function`.
    pub fn callable_of(env: *const Env, function: u32) evaluate.Callable {
        const record = env.linked.tables.functions[function];
        return .{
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

    /// The value at `node` of a data file's document, of schema type `type`.
    fn node_value(
        env: *const Env,
        data_file: u32,
        type_index: u32,
        node: u32,
        marker: Marker,
        heap: *Heap,
    ) Error!Value {
        const read = env.read_of(data_file);
        const document = &read.document;
        const expected = read.schema.types[type_index];
        // An optional field left out is null, and reading it fails, but for a `?any` item: it
        // holds no item, the empty set (§3.6.4).
        const is_item_or_none = expected.tag == .any and expected.optional and
            marker.kind == .item;
        if (node == no_node or document.node(node).tag == .null) {
            if (is_item_or_none) return values.empty_set(heap);
            return error.DataNull;
        }
        const found = document.node(node);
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
            .bytes => {
                if (marker.kind == .template) return error.TextTemplate;
                const text_found = try text_of_node(document, node, heap);
                const translated = env.data_translation(data_file, node) orelse return text_found;
                const added = try heap.add_text(translated.form(0));
                return heap.with_translation(text_found.text, added.text);
            },
            // A plain `any` and an unmarked union's case are no values (§3.6.4).
            .any => {
                if (marker.kind != .item) return error.DataMissing;
                return env.item_by_name(marker.name, document.name(node), heap);
            },
            .map => return data,
            .slice => return switch (marker.kind) {
                .plural => .{ .plural = data.data },
                .item => env.items_of(document, node, marker.name, heap),
                else => data,
            },
            .named => {
                const declaration = read.schema.declarations[expected.child];
                if (declaration.kind != .@"union") return data;
                if (declaration.marker.kind != .@"enum") return error.DataMissing;
                const enum_name = read.schema.declaration_name(expected.child);
                return env.item_by_name(enum_name, document.name(node), heap);
            },
        }
    }

    /// The value of data file `data_file`: its document's root (§3.6.2).
    pub fn data_file_value(env: *const Env, data_file: u32, heap: *Heap) Error!Value {
        assert(data_file < env.documents.reads.len);
        if (env.documents.reads[data_file] == null) return error.DataMissing;
        const read = env.read_of(data_file);
        const schema = &read.schema;
        const root = Document.root;
        return env.node_value(data_file, schema.root_type, root, schema.root_marker, heap);
    }

    fn text_of_node(document: *const Document, node: u32, heap: *Heap) Error!Value {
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

    /// The set of the items the array at `node` lists, each of the enum `enum_name`.
    fn items_of(
        env: *const Env,
        document: *const Document,
        node: u32,
        enum_name: []const u8,
        heap: *Heap,
    ) Error!Value {
        const tree = env.tree;
        const array = document.node(node);
        assert(array.tag == .array);
        if (array.child_count == 0) return values.empty_set(heap);
        // The check and the tree found the enum and its items.
        const enum_index = tree.find(.items, tree.find_string(enum_name).?).?.index;
        const place = env.buffers.enum_places[enum_index];
        var builder: values.SetBuilder = .init(heap);
        const bitmap = try builder.part(place, env.enums_table.words(place));
        var child = array.first_child;
        for (0..array.child_count) |_| {
            const found = tree.find(.items, tree.find_string(document.name(child)).?).?;
            assert(tree.declarations[found.index].scope == enum_index);
            const item_place = env.buffers.item_places[found.index];
            bitmap[item_place / 64] |= @as(u64, 1) << @intCast(item_place % 64);
            child = document.node(child).next_sibling;
        }
        assert(child == no_node);
        return builder.finish();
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
        const map_read = env.read_of(map.data_file);
        const node = Documents.entry_in(map_read, env.tree, map, name) orelse
            return error.DataMissing;
        return .{ .data_file = map.data_file, .node = node, .type = map.entry_type };
    }

    /// A step by `name` into a data value, or into an item's entry first.
    pub fn step(env: *const Env, value: Value, name: []const u8, heap: *Heap) Error!Value {
        const at = try env.reach(value, name, heap);
        return env.node_value(at.data_file, at.type, at.node, at.marker, heap);
    }

    /// Where a data file's value stands, by its node, its schema type and its field's marker.
    const Reached = struct { data_file: u32, type: u32, node: u32, marker: Marker = .{} };

    fn reach(env: *const Env, value: Value, name: []const u8, heap: *Heap) Error!Reached {
        const data = switch (value) {
            .data => |data| data,
            .set => |set| try env.item_entry(set, heap),
            else => return error.TypeMismatch,
        };
        const read = env.read_of(data.data_file);
        const expected = read.schema.types[data.type];
        switch (expected.tag) {
            .named => {
                const member = read.schema.find_member(expected.child, name) orelse
                    return error.DataMissing;
                const node = story_paths.member_value(read, data.node, member);
                const field = read.schema.members[member];
                // An optional field that is left out is null, but for a `?any` item: node_value
                // gives it the empty set.
                const found = read.schema.types[field.type];
                const is_item = found.tag == .any and field.marker.kind == .item;
                if (node == no_node and !is_item) return error.DataNull;
                return .{
                    .data_file = data.data_file,
                    .type = field.type,
                    .node = node,
                    .marker = field.marker,
                };
            },
            .map => {
                const node = story_paths.entry_value(&read.document, data.node, name);
                if (node == no_node) return error.DataMissing;
                return .{ .data_file = data.data_file, .type = expected.child, .node = node };
            },
            else => return error.DataMissing,
        }
    }

    /// `@field`'s key: a text or an item names a field or an entry, a whole number an
    /// array's element (§3.6.2). A path for the host is no value (§3.6.4), though the host
    /// reads it, by `step`.
    pub fn step_by_key(env: *const Env, value: Value, key: Value, heap: *Heap) Error!Value {
        switch (key) {
            .text => |key_text| {
                const at = try env.reach(value, heap.text_bytes(key_text), heap);
                const kind = at.marker.kind;
                const for_host = kind == .area or kind == .character or kind == .template;
                if (for_host) return error.DataMissing;
                return env.node_value(at.data_file, at.type, at.node, at.marker, heap);
            },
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
                const read = env.read_of(data.data_file);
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
fn add_enums(linked: *const Linked, buffers: Buffers) void {
    const tree = &linked.tree;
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
    for (linked.tables.items) |found| {
        const index = found.declaration.to_int();
        const slot = buffers.item_starts[buffers.enum_places[tree.declarations[index].scope]] +
            buffers.item_places[index];
        buffers.item_values[slot] = found.value;
    }
    assert(buffers.item_starts[enums] == buffers.item_values.len);
}

/// Each variable's record, by its declaration.
fn add_records(linked: *const Linked, records: []u32) void {
    assert(records.len == linked.tree.declarations.len);
    @memset(records, none);
    for (linked.tables.variables, 0..) |variable, record| {
        records[variable.declaration.to_int()] = @intCast(record);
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
        const record = env.linked.tables.variables[env.buffers.records[index]];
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
        const value = evaluator.run(range) catch |failure| {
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
