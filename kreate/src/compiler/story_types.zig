//! The types of the story's variables and functions (spec §6.3), worked out from their code
//! without evaluating it: a variable keeps its starting value's type, and a function has its
//! value's, or its table's when every arm agrees. Literals, items and sets give theirs, data
//! its schema's, and calls, built-ins and operators follow §6.4 and §7.
//!
//! A type the code doesn't settle is `unknown`, and a check that needs it is left to the
//! run: a parameter without a type, a function whose arms disagree, one that calls itself
//! while its type is being worked out, and a step into a variable's or a function's value
//! (M3.1.8). A walk with an explicit stack works out what a declaration's code reads before
//! the declaration itself.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_tables = @import("unit_tables.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_instructions = @import("unit_instructions.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");
const story_paths = @import("story_paths.zig");
const story_documents = @import("story_documents.zig");

const Carver = memory_carver.Carver;
const Imported = story_import.Imported;
const Unit = unit_module.Unit;
const CodeRange = unit_tables.CodeRange;
const Opcode = unit_instructions.Opcode;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const Facts = story_forms.Facts;
const PathEnd = story_paths.PathEnd;
const Documents = story_documents.Documents;
const none = story_tree.none;

pub const Type = struct {
    kind: Kind = .unknown,
    /// A set's enum, `none` for an empty set or one of several enums; a data value's file.
    index: u32 = none,
    /// A data value's type in its file's schema: a struct, a map or an array.
    schema_type: u32 = none,

    pub const Kind = enum(u8) { unknown, whole, decimal, truth, text, set, plural, data };

    pub const unknown: Type = .{};
    pub const whole: Type = .{ .kind = .whole };
    pub const decimal: Type = .{ .kind = .decimal };
    pub const truth: Type = .{ .kind = .truth };
    pub const text: Type = .{ .kind = .text };

    pub fn set(enum_declaration: u32) Type {
        return .{ .kind = .set, .index = enum_declaration };
    }

    /// A parameter's type (§4.5.8): its enum's items, what its word names, or unknown.
    pub fn of_parameter(facts: Facts) Type {
        assert(facts.parameter_enum == none or facts.parameter_word == .none);
        if (facts.parameter_enum != none) return .set(facts.parameter_enum);
        return switch (facts.parameter_word) {
            .none => .unknown,
            .int => .whole,
            .float => .decimal,
            .bool => .truth,
            .text => .text,
        };
    }

    fn eql(a: Type, b: Type) bool {
        return a.kind == b.kind and a.index == b.index and a.schema_type == b.schema_type;
    }

    pub fn is_number(the_type: Type) bool {
        return the_type.kind == .whole or the_type.kind == .decimal;
    }

    /// What two values of these types give together, where either may stand: a table's arms,
    /// a set's items.
    fn join(a: Type, b: Type) Type {
        if (a.eql(b)) return a;
        if (a.kind == .set and b.kind == .set) return .set(none);
        return .unknown;
    }
};

const State = enum(u8) { unvisited, in_progress, done };

const Frame = struct {
    declaration: u32,
    /// Whether what its code reads was pushed: the next pop works it out.
    expanded: bool,
};

const Buffers = struct {
    types: []Type,
    states: []State,
    /// Each variable's or function's record in its unit's table, else `none`.
    records: []u32,
    stack: []Frame,
    /// The types an instruction range leaves, as it is worked out.
    values: []Type,

    fn carve(carver: *Carver, declarations: u32, code_max: u32) Buffers {
        const buffers: Buffers = .{
            .types = carver.take(Type, declarations),
            .states = carver.take(State, declarations),
            .records = carver.take(u32, declarations),
            .stack = carver.take(Frame, declarations),
            .values = carver.take(Type, code_max),
        };
        assert(carver.counting or buffers.types.len == declarations);
        return buffers;
    }
};

/// The longest unit's code: no range pushes more values than it has instructions.
fn code_max_of(imported: *const Imported) u32 {
    var code_max: u32 = 1;
    for (0..imported.units.len) |index| {
        const code = imported.unit(@intCast(index)).tables.code_opcodes;
        code_max = @max(code_max, @as(u32, @intCast(code.len)));
    }
    assert(code_max >= 1);
    return code_max;
}

/// The bytes of memory `work_out` needs.
pub fn memory_bytes(imported: *const Imported, declarations: u32) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, declarations, code_max_of(imported));
    assert(carver.used > 0);
    return carver.used;
}

const Context = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const Facts,
    documents: *const Documents,
    ends: []const PathEnd,
    buffers: Buffers,
    reader: Reader,
    stack_count: u32 = 0,
    values: Stack,
};

/// Each declaration's type, `unknown` but for variables, parameters and functions, in
/// `memory`, `memory_bytes` long for the tree's declarations.
pub fn work_out(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const Facts,
    documents: *const Documents,
    ends: []const PathEnd,
    memory: []align(memory_carver.alignment_max) u8,
) []const Type {
    const declarations: u32 = @intCast(tree.declarations.len);
    assert(memory.len >= memory_bytes(imported, declarations));
    assert(ends.len == resolved.resolutions.len);
    var carver: Carver = .init(memory);
    var context: Context = .{
        .imported = imported,
        .tree = tree,
        .resolved = resolved,
        .facts = facts,
        .documents = documents,
        .ends = ends,
        .buffers = .carve(&carver, declarations, code_max_of(imported)),
        .reader = undefined,
        .values = undefined,
    };
    context.reader = .{
        .imported = imported,
        .tree = tree,
        .resolved = resolved,
        .documents = documents,
        .ends = ends,
        .types = context.buffers.types,
    };
    const buffers = context.buffers;
    context.values = .{ .values = buffers.values };
    @memset(buffers.types, .unknown);
    @memset(buffers.states, .unvisited);
    add_records(imported, tree, buffers.records);
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .parameter) continue;
        buffers.types[index] = .of_parameter(facts[index]);
    }
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .variable and declaration.kind != .function) continue;
        if (buffers.states[index] != .unvisited) continue;
        walk(&context, @intCast(index));
    }
    return buffers.types;
}

/// Each variable's and function's record in its unit.
fn add_records(imported: *const Imported, tree: *const Tree, records: []u32) void {
    assert(records.len == tree.declarations.len);
    @memset(records, none);
    for (0..imported.units.len) |index| {
        const unit_index: u32 = @intCast(index);
        const tables = imported.unit(unit_index).tables;
        for (tables.variables, 0..) |variable, record| {
            records[tree.story_declaration(unit_index, variable.declaration.to_int())] =
                @intCast(record);
        }
        for (tables.functions, 0..) |function, record| {
            records[tree.story_declaration(unit_index, function.declaration.to_int())] =
                @intCast(record);
        }
    }
}

/// Works out `start`'s type, and before it the type of each variable and function its code
/// reads, depth first, with an explicit stack.
fn walk(context: *Context, start: u32) void {
    const buffers = context.buffers;
    context.stack_count = 0;
    buffers.states[start] = .in_progress;
    buffers.stack[0] = .{ .declaration = start, .expanded = false };
    context.stack_count = 1;
    var steps: u32 = 0;
    while (context.stack_count > 0) : (steps += 1) {
        // Each declaration is pushed once, and popped twice.
        assert(steps <= 2 * buffers.stack.len);
        const frame = &buffers.stack[context.stack_count - 1];
        if (!frame.expanded) {
            frame.expanded = true;
            push_reads(context, frame.declaration);
            continue;
        }
        context.stack_count -= 1;
        buffers.types[frame.declaration] = type_of_declaration(context, frame.declaration);
        buffers.states[frame.declaration] = .done;
    }
}

/// The code of a variable or a function: its value, or its table's arms.
const Ranges = struct {
    unit: u32,
    /// The value, or for a table its arms' records.
    value: CodeRange,
    arms: unit_tables.Range,
    table: bool,
};

fn ranges_of(context: *const Context, declaration: u32) Ranges {
    const unit = context.tree.declarations[declaration].unit;
    const tables = context.imported.unit(unit).tables;
    const record = context.buffers.records[declaration];
    assert(record != none);
    if (context.tree.declarations[declaration].kind == .variable) {
        return .{ .unit = unit, .value = tables.variables[record].value, .arms = .{
            .start = 0,
            .count = 0,
        }, .table = false };
    }
    const function = tables.functions[record];
    return .{
        .unit = unit,
        .value = function.value,
        .arms = function.arms,
        .table = function.flags.table,
    };
}

/// Pushes each variable and function `declaration`'s code reads that no walk visited.
fn push_reads(context: *Context, declaration: u32) void {
    const ranges = ranges_of(context, declaration);
    const unit = context.imported.unit(ranges.unit);
    push_range_reads(context, &unit, ranges.unit, ranges.value);
    for (unit.tables.arms[ranges.arms.start..][0..ranges.arms.count]) |arm| {
        push_range_reads(context, &unit, ranges.unit, arm.value);
    }
}

fn push_range_reads(context: *Context, unit: *const Unit, unit_index: u32, code: CodeRange) void {
    const buffers = context.buffers;
    const opcodes = unit.tables.code_opcodes[code.start..][0..code.count];
    const operands = unit.tables.code_operands[code.start..][0..code.count];
    for (opcodes, operands) |opcode_byte, operand| {
        const opcode: Opcode = @fromBackingInt(@intCast(opcode_byte));
        if (opcode != .load and opcode != .call) continue;
        const resolution = context.resolved.resolution(unit_index, operand);
        if (resolution.kind != .declaration) continue;
        const kind = context.tree.declarations[resolution.index].kind;
        if (kind != .variable and kind != .function) continue;
        if (buffers.states[resolution.index] != .unvisited) continue;
        buffers.states[resolution.index] = .in_progress;
        assert(context.stack_count < buffers.stack.len);
        buffers.stack[context.stack_count] = .{
            .declaration = resolution.index,
            .expanded = false,
        };
        context.stack_count += 1;
    }
}

/// A variable's or a function's type, once what its code reads is worked out: what reads
/// something still in progress (a cycle) reads `unknown`.
fn type_of_declaration(context: *Context, declaration: u32) Type {
    const ranges = ranges_of(context, declaration);
    const unit = context.imported.unit(ranges.unit);
    if (!ranges.table) return type_of_range(context, &unit, ranges.unit, ranges.value);
    var result: ?Type = null;
    for (unit.tables.arms[ranges.arms.start..][0..ranges.arms.count]) |arm| {
        const arm_type = type_of_range(context, &unit, ranges.unit, arm.value);
        result = if (result) |so_far| so_far.join(arm_type) else arm_type;
    }
    return result orelse .unknown;
}

/// The type the expression code `code` leaves.
fn type_of_range(context: *Context, unit: *const Unit, unit_index: u32, code: CodeRange) Type {
    context.values.count = 0;
    const opcodes = unit.tables.code_opcodes[code.start..][0..code.count];
    const operands = unit.tables.code_operands[code.start..][0..code.count];
    for (opcodes, operands) |opcode_byte, operand| {
        step(context, unit, unit_index, @fromBackingInt(@intCast(opcode_byte)), operand);
    }
    // A unit without diagnostics has an expression's code leave one value.
    if (context.values.count != 1) return .unknown;
    return context.values.pop();
}

fn step(context: *Context, unit: *const Unit, unit_index: u32, opcode: Opcode, operand: u32) void {
    switch (opcode) {
        .load => context.values.push(context.reader.load(unit_index, operand)),
        .call => {
            context.values.drop(unit.references[operand].detail);
            context.values.push(context.reader.load(unit_index, operand));
        },
        else => context.values.apply(opcode, operand),
    }
}

/// The types an expression's code leaves, as it is worked out.
pub const Stack = struct {
    values: []Type,
    count: u32 = 0,

    pub fn push(stack: *Stack, the_type: Type) void {
        assert(stack.count < stack.values.len);
        stack.values[stack.count] = the_type;
        stack.count += 1;
    }

    pub fn pop(stack: *Stack) Type {
        // A unit without diagnostics has code that leaves what it takes.
        assert(stack.count > 0);
        stack.count -= 1;
        return stack.values[stack.count];
    }

    pub fn drop(stack: *Stack, count: u32) void {
        assert(count <= stack.count);
        stack.count -= count;
    }

    /// One instruction, but a `load` or a `call`, whose names the caller looks up.
    pub fn apply(stack: *Stack, opcode: Opcode, operand: u32) void {
        switch (opcode) {
            .integer => stack.push(.whole),
            .decimal => stack.push(.decimal),
            .text => stack.push(.text),
            .true, .false => stack.push(.truth),
            .set => {
                var result: Type = .set(none);
                for (0..operand) |item| {
                    const item_type = stack.pop();
                    result = if (item == 0) item_type else result.join(item_type);
                }
                stack.push(if (result.kind == .set) result else .unknown);
            },
            // A text line: its slots' code is its pieces', worked out as it prints.
            .message => stack.push(.text),
            // A cue, option, area or folder, for the built-in that takes it.
            .reference => stack.push(.unknown),
            .builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(operand);
                assert(call.arguments <= stack.count);
                const first = stack.count - call.arguments;
                const arguments = stack.values[first..stack.count];
                const result = type_of_builtin(call.builtin, arguments);
                stack.drop(call.arguments);
                stack.push(result);
            },
            .negate => {
                const value = stack.pop();
                stack.push(if (value.is_number()) value else .unknown);
            },
            .not => {
                _ = stack.pop();
                stack.push(.truth);
            },
            .multiply, .divide, .add, .subtract => {
                const right = stack.pop();
                const left = stack.pop();
                stack.push(type_of_arithmetic(opcode, left, right));
            },
            .equal, .not_equal, .less, .less_equal, .greater, .greater_equal, .has, .lacks => {
                stack.drop(2);
                stack.push(.truth);
            },
            // `and`, `or`: the left operand is popped here, and the right one's type left.
            .jump_if_false_or_pop, .jump_if_true_or_pop => _ = stack.pop(),
            // The caller's, and rows' instructions stand in no expression.
            else => unreachable,
        }
    }
};

/// What the types of values read are worked out from: the link so far, and the types of
/// variables, parameters and functions worked out yet.
pub const Reader = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    documents: *const Documents,
    ends: []const PathEnd,
    types: []const Type,

    /// What a reference read as a value gives: a variable's or a function's type, a parameter's,
    /// an item's or an enum's set, a history's truth value, or where its path into data ends.
    pub fn load(reader: *const Reader, unit_index: u32, local: u32) Type {
        const resolution = reader.resolved.resolution(unit_index, local);
        const unit = reader.imported.unit(unit_index);
        const fields = resolution.names_taken < unit.references[local].names_count;
        const path_end = reader.ends[reader.resolved.unit_reference_starts[unit_index] + local];
        switch (resolution.kind) {
            .data_file => return reader.end(path_end),
            .declaration => {},
            else => return .unknown,
        }
        const tree = reader.tree;
        const declaration = tree.declarations[resolution.index];
        if (fields) {
            if (declaration.kind == .item or declaration.kind == .parameter) {
                return reader.end(path_end);
            }
            return .unknown;
        }
        return switch (declaration.kind) {
            .variable, .function, .parameter => reader.types[resolution.index],
            .item => .set(declaration.scope),
            .@"enum" => .set(resolution.index),
            .cue, .option, .area => .truth,
            else => .unknown,
        };
    }

    /// The type of the value where a path into data ends.
    pub fn end(reader: *const Reader, path_end: PathEnd) Type {
        return type_at(reader.tree, reader.documents, path_end);
    }

    /// The set of the enum named `name`, which a data marker or a marked union names.
    pub fn enum_set(tree: *const Tree, name: []const u8) Type {
        const id = tree.find_string(name) orelse return .unknown;
        const found = tree.find(.items, id) orelse return .unknown;
        if (found.kind != .declaration) return .unknown;
        if (tree.declarations[found.index].kind != .@"enum") return .unknown;
        return .set(found.index);
    }
};

/// The type of the value where a path into data ends, by its schema type and marker.
pub fn type_at(tree: *const Tree, documents: *const Documents, path_end: PathEnd) Type {
    if (path_end.data_file == none) return .unknown;
    const schema = &documents.reads[path_end.data_file].?.schema;
    const found = schema.types[path_end.type];
    return switch (found.tag) {
        .int => .whole,
        .float => .decimal,
        .bool => .truth,
        .bytes => .text,
        .any => Reader.enum_set(tree, path_end.marker.name),
        .slice => switch (path_end.marker.kind) {
            // A plural's forms are an array of texts, read whole by `@plural_of` (§3.6.7).
            .plural => .{ .kind = .plural },
            // A list of items is their set (§3.6.4).
            .item => Reader.enum_set(tree, path_end.marker.name),
            else => .{
                .kind = .data,
                .index = path_end.data_file,
                .schema_type = path_end.type,
            },
        },
        .map => .{ .kind = .data, .index = path_end.data_file, .schema_type = path_end.type },
        .named => named: {
            const declaration = schema.declarations[found.child];
            if (declaration.kind == .@"union") {
                // A path ends on a marked union only: its cases are an enum's items.
                break :named Reader.enum_set(tree, schema.declaration_name(found.child));
            }
            break :named .{
                .kind = .data,
                .index = path_end.data_file,
                .schema_type = path_end.type,
            };
        },
    };
}

/// `+ - * /` (§6.4): numbers, text joined with anything, and sets with sets or numbers.
pub fn type_of_arithmetic(opcode: Opcode, left: Type, right: Type) Type {
    if (left.is_number() and right.is_number()) {
        return if (left.kind == .whole and right.kind == .whole) .whole else .decimal;
    }
    if (opcode == .add and (left.kind == .text or right.kind == .text)) return .text;
    if (opcode != .add and opcode != .subtract) return .unknown;
    if (left.kind == .set and right.kind == .set) return left.join(right);
    if (left.kind == .set and right.kind == .whole) return left;
    return .unknown;
}

/// A built-in value's type (§7), from its arguments' where it follows them.
pub fn type_of_builtin(builtin: u8, arguments: []const Type) Type {
    const name = unit_builtins.builtins[builtin].name;
    const Result = enum { whole, decimal, text, numbers, first_set, unknown };
    const results = std.StaticStringMap(Result).initComptime(.{
        .{ "@turns", .whole },       .{ "@choice_count", .whole },
        .{ "@random", .whole },      .{ "@min", .numbers },
        .{ "@max", .numbers },       .{ "@mod", .whole },
        .{ "@int", .whole },         .{ "@floor", .decimal },
        .{ "@float", .decimal },     .{ "@count", .whole },
        .{ "@lowest", .first_set },  .{ "@highest", .first_set },
        .{ "@range", .first_set },   .{ "@random_item", .first_set },
        .{ "@value", .whole },       .{ "@item", .first_set },
        .{ "@times", .whole },       .{ "@this_visit", .whole },
        .{ "@picks_since", .whole }, .{ "@plural_of", .text },
        .{ "@field", .unknown },
    });
    // A unit without diagnostics calls only built-in values in expressions.
    return switch (results.get(name).?) {
        .whole => .whole,
        .decimal => .decimal,
        .text => .text,
        .unknown => .unknown,
        .numbers => numbers: {
            var result: Type = .whole;
            for (arguments) |argument| {
                if (!argument.is_number()) break :numbers .unknown;
                if (argument.kind == .decimal) result = .decimal;
            }
            break :numbers result;
        },
        .first_set => if (arguments.len > 0 and arguments[0].kind == .set)
            arguments[0]
        else
            .unknown,
    };
}

/// `whole`, `set Spice`, `data cards.ziggy`, for dumps and tests.
pub fn write(writer: *std.Io.Writer, tree: *const Tree, the_type: Type) !void {
    try writer.writeAll(@tagName(the_type.kind));
    switch (the_type.kind) {
        .set => if (the_type.index != none) {
            const name = tree.strings.get(tree.declarations[the_type.index].name);
            try writer.print(" {s}", .{name});
        },
        .data => {
            const name = tree.strings.get(tree.data_files[the_type.index].name);
            try writer.print(" {s} type {d}", .{ name, the_type.schema_type });
        },
        else => assert(the_type.index == none),
    }
}
