//! Which enums' items each of a linked story's variables, parameters and functions may hold
//! (spec §10.1.5): what the tools need to know which items a line may print. The link's types
//! (story_types.zig) know less, as a game's link has neither the time nor the memory: there a
//! set of two enums is of none, and a parameter without a type is unknown. Here a parameter
//! holds what any call gives it, and a variable what any effect stores in it.
//!
//! The story's code is run over, as often as something new is found, with sets of enums in
//! the place of values: a set only grows, so it ends. What it finds is at least what a run can
//! do: a branch that never runs counts too. Only the tools run it: it allocates from an arena
//! its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const story_linked = @import("story_linked.zig");
const story_paths = @import("story_paths.zig");
const story_tree = @import("story_tree.zig");
const story_types = @import("story_types.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_tables = @import("unit_tables.zig");

const Linked = story_linked.Linked;
const Marker = kreate_data.schema.Marker;
const Opcode = unit_instructions.Opcode;
const Target = core.code.Target;
const CodeRange = unit_tables.CodeRange;
const PathEnd = story_paths.PathEnd;
const Type = story_types.Type;
const none = story_tree.none;

/// Enums, a bit each, by their place among the story's: `limits.enums_max` fit.
pub const Enums = u64;
comptime {
    assert(limits.enums_max <= @bitSizeOf(Enums));
}

/// What a value may be, as far as items go: a number, a truth value or a text is none.
pub const Value = struct {
    enums: Enums = 0,
    /// The places in the story's data it may be read from, each once.
    ends: []const PathEnd = &.{},
    /// The texts of the story's data it may be made of, each once.
    fields: []const Field = &.{},
    /// Whether it may be an item of an enum that nothing tells.
    is_unknown: bool = false,
    /// Whether it is a text: what `+` joins to it is one too.
    is_text: bool = false,
    /// The text or the item's name it is, for a step into data; else null.
    name: ?[]const u8 = null,

    pub const unknown: Value = .{ .is_unknown = true };
    const text: Value = .{ .is_text = true };
};

/// A field of the data that is marked as a text of the story's: in one entry, or in any.
pub const Field = struct {
    data_file: u32,
    /// Where its marker stands in the schema, which tells it from the others.
    marker: u32,
    /// Its value in the document, or `no_node` where a run tells which.
    node: u32,

    fn of(end: PathEnd) ?Field {
        assert(end.data_file != none);
        return switch (end.marker.kind) {
            .text, .plural, .template => .{
                .data_file = end.data_file,
                .marker = end.marker.start,
                .node = end.node,
            },
            .none, .area, .character, .@"enum", .item, .range => null,
        };
    }
};

pub const Flow = struct {
    arena: Allocator,
    linked: *const Linked,
    /// The declaration of each enum, by its bit.
    enum_declarations: []const u32,
    /// Each declaration's value; that of a variable, a parameter or a function is worked out.
    values: []Value,
    /// Whether a call gives the parameter a value.
    is_given: []bool,
    /// The declaration of the function or routine that each instruction is of, or `none`: a
    /// parameter is known by its place in that alone.
    callables: []const u32,
    stack: std.ArrayList(Value) = .empty,
    /// Whether a run over the code found something new.
    has_grown: bool = false,

    /// The bit of the enum `declaration`.
    pub fn bit(flow: *const Flow, declaration: u32) Enums {
        assert(flow.linked.tree.declarations[declaration].kind == .@"enum");
        const place = std.mem.indexOfScalar(u32, flow.enum_declarations, declaration).?;
        return @as(Enums, 1) << @intCast(place);
    }

    /// What the expression code `code` leaves.
    pub fn value_of(flow: *Flow, code: CodeRange) Allocator.Error!Value {
        const before = flow.stack.items.len;
        try flow.run_over(code);
        // A story that linked has an expression's code leave its value.
        assert(flow.stack.items.len > before);
        const result = flow.stack.items[flow.stack.items.len - 1];
        flow.stack.items.len = before;
        return result;
    }

    fn run_over(flow: *Flow, code: CodeRange) Allocator.Error!void {
        const tables = &flow.linked.tables;
        const opcodes = tables.code_opcodes[code.start..][0..code.count];
        const operands = tables.code_operands[code.start..][0..code.count];
        const callables = flow.callables[code.start..][0..code.count];
        for (opcodes, operands, callables) |opcode, operand, callable| {
            try flow.step(@fromBackingInt(@intCast(opcode)), operand, callable);
        }
    }

    fn push(flow: *Flow, value: Value) Allocator.Error!void {
        try flow.stack.append(flow.arena, value);
    }

    /// The top `count` values, or as many as there are: a line's slots stand before the rows
    /// that print it, so a run over the code may take values it holds deeper down.
    fn take(flow: *Flow, count: u32) []const Value {
        const taken = @min(count, flow.stack.items.len);
        const left = flow.stack.items.len - taken;
        // They are read before anything is pushed again.
        defer flow.stack.items.len = left;
        return flow.stack.items[left..];
    }

    fn step(
        flow: *Flow,
        opcode: Opcode,
        operand: u32,
        callable: u32,
    ) Allocator.Error!void {
        const linked = flow.linked;
        switch (opcode) {
            .integer, .decimal, .true, .false, .reference => try flow.push(.{}),
            .text => {
                const name = linked.strings.get(@fromBackingInt(operand));
                try flow.push(.{ .is_text = true, .name = name });
            },
            .set => try flow.push(try flow.join_all(flow.take(operand))),
            .message => {
                _ = flow.take(slots_of(linked, operand));
                try flow.push(.text);
            },
            .say, .tag => _ = flow.take(slots_of(linked, operand)),
            .load => try flow.push(try flow.load(@bitCast(operand), callable)),
            .call, .run => {
                try flow.give(@bitCast(operand));
                if (opcode == .call) try flow.push(try flow.load(@bitCast(operand), callable));
            },
            .builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(operand);
                try flow.push(try flow.builtin(call.builtin, flow.take(call.arguments)));
            },
            .run_builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(operand);
                _ = flow.take(call.arguments);
            },
            // Numbers and truth values.
            .negate, .not => {
                _ = flow.take(1);
                try flow.push(.{});
            },
            .multiply, .divide => {
                _ = flow.take(2);
                try flow.push(.{});
            },
            .equal, .not_equal, .less, .less_equal, .greater, .greater_equal, .has, .lacks => {
                _ = flow.take(2);
                try flow.push(.{});
            },
            .add, .subtract => {
                const operands = flow.take(2);
                const is_text = for (operands) |value| {
                    if (value.is_text) break true;
                } else false;
                const joined = try flow.join_all(operands);
                try flow.push(if (is_text)
                    .{ .is_text = true, .fields = joined.fields }
                else
                    joined);
            },
            .store, .setting => {
                const given = flow.take(1);
                const target: Target = @bitCast(operand);
                if (given.len == 0 or target.kind != .variable) return;
                const variable = linked.tables.variables[target.index];
                try flow.add(variable.declaration.to_int(), given[0]);
            },
            .jump_if_false_or_pop, .jump_if_true_or_pop, .jump_if_false => _ = flow.take(1),
            .jump, .go, .finish, .ask, .vary => {},
        }
    }

    /// Adds `value` to what `declaration` may hold.
    fn add(flow: *Flow, declaration: u32, value: Value) Allocator.Error!void {
        assert(flow.values.len == flow.linked.tree.declarations.len);
        const held = &flow.values[declaration];
        const joined = try flow.join(held.*, value);
        const is_new = joined.enums != held.enums or joined.ends.len != held.ends.len or
            joined.is_unknown != held.is_unknown or joined.fields.len != held.fields.len;
        const is_text = held.is_text;
        held.* = joined;
        held.is_text = is_text;
        flow.has_grown = flow.has_grown or is_new;
    }

    /// Gives the arguments of a call of `target` to its parameters.
    fn give(flow: *Flow, target: Target) Allocator.Error!void {
        const linked = flow.linked;
        // A path starts with the function it calls.
        const called = if (target.kind == .path) linked.paths[target.index].start else target;
        const tables = &linked.tables;
        const callee, const count = switch (called.kind) {
            .function => .{
                tables.functions[called.index].declaration.to_int(),
                tables.functions[called.index].parameters_count,
            },
            .routine => .{
                tables.routines[called.index].declaration.to_int(),
                tables.routines[called.index].parameters_count,
            },
            else => return,
        };
        for (flow.take(count), callee + 1..) |argument, parameter| {
            assert(linked.tree.declarations[parameter].kind == .parameter);
            // A typed one takes only values of its type.
            if (linked.parameter_types[parameter].kind_of() != .unknown) continue;
            flow.has_grown = flow.has_grown or !flow.is_given[parameter];
            flow.is_given[parameter] = true;
            try flow.add(@intCast(parameter), argument);
        }
    }

    /// What `target`, read as a value in the code of `callable`, gives.
    fn load(flow: *Flow, target: Target, callable: u32) Allocator.Error!Value {
        const linked = flow.linked;
        if (target.kind != .path) return flow.held_by(target, callable);
        const path = linked.paths[target.index];
        assert(path.start.kind != .path);
        if (path.end.data_file != none) return flow.value_at(path.end);
        var value = try flow.held_by(path.start, callable);
        const steps = linked.path_steps[path.steps.start..][0..path.steps.count];
        for (steps) |name| {
            const key: Value = .{ .name = linked.strings.get(name) };
            value = try flow.step_into(value, &key);
        }
        return value;
    }

    /// What the thing `target` names holds.
    fn held_by(flow: *Flow, target: Target, callable: u32) Allocator.Error!Value {
        const linked = flow.linked;
        const tables = &linked.tables;
        const declarations = linked.tree.declarations;
        return switch (target.kind) {
            .variable => flow.values[tables.variables[target.index].declaration.to_int()],
            .function => flow.values[tables.functions[target.index].declaration.to_int()],
            .parameter => parameter: {
                const declaration = callable + 1 + target.index;
                assert(declarations[declaration].scope == callable);
                break :parameter flow.values[declaration];
            },
            .item => .{
                .enums = flow.bit(declarations[target.index].scope),
                .name = linked.strings.get(declarations[target.index].name),
            },
            .@"enum" => .{ .enums = flow.bit(target.index) },
            .data_file => flow.value_at(.{
                .data_file = target.index,
                .type = linked.documents.reads[target.index].?.schema.root_type,
                .marker = linked.documents.reads[target.index].?.schema.root_marker,
            }),
            // A history is a truth value, and the rest are none.
            else => .{},
        };
    }

    /// The value that a place in the data has.
    fn value_at(flow: *Flow, end: PathEnd) Allocator.Error!Value {
        const linked = flow.linked;
        const the_type = story_types.type_at(&linked.tree, &linked.documents, end);
        const fields: []const Field = if (Field.of(end)) |field|
            try flow.arena.dupe(Field, &.{field})
        else
            &.{};
        switch (the_type.kind) {
            .unknown => return .unknown,
            .whole, .decimal, .truth => return .{},
            .text => return .{ .is_text = true, .fields = fields },
            .set => return .{ .enums = flow.bit(the_type.index) },
            .plural, .data => {},
        }
        const ends = try flow.arena.alloc(PathEnd, 1);
        ends[0] = .{ .data_file = end.data_file, .type = end.type, .marker = end.marker };
        return .{ .ends = ends, .fields = fields };
    }

    /// What `@field` gives for `key` in `value`, wherever `value` may stand.
    fn step_into(flow: *Flow, value: Value, key: *const Value) Allocator.Error!Value {
        const linked = flow.linked;
        var result: Value = .{ .is_unknown = value.is_unknown };
        for (value.ends) |end| result = try flow.join(result, try flow.step_from(end, key));
        // An item keys the entry of its enum's map.
        for (flow.enum_declarations) |declaration| {
            if (value.enums & flow.bit(declaration) == 0) continue;
            const map = linked.documents.keyed_map(declaration) orelse continue;
            const entry: PathEnd = .{ .data_file = map.data_file, .type = map.entry_type };
            result = try flow.join(result, try flow.step_from(entry, key));
        }
        return result;
    }

    fn step_from(flow: *Flow, end: PathEnd, key: *const Value) Allocator.Error!Value {
        const schema = &flow.linked.documents.reads[end.data_file].?.schema;
        const found = schema.types[end.type];
        switch (found.tag) {
            .slice, .map => return flow.value_at(.{
                .data_file = end.data_file,
                .type = found.child,
                .marker = end.marker,
            }),
            .named => {},
            // It has no fields: an error at run.
            .any, .bytes, .int, .float, .bool => return .{},
        }
        if (schema.declarations[found.child].kind == .@"union") return .{};
        var result: Value = .{};
        const first = schema.declarations[found.child].first_member;
        for (schema.members_of(found.child), first..) |member, index| {
            // A key that isn't written out may be any field's.
            if (key.name) |name| {
                if (!std.mem.eql(u8, schema.member_name(@intCast(index)), name)) continue;
            }
            result = try flow.join(result, try flow.value_at(.{
                .data_file = end.data_file,
                .type = member.type,
                .marker = member.marker,
            }));
        }
        return result;
    }

    fn builtin(flow: *Flow, id: u8, arguments: []const Value) Allocator.Error!Value {
        const found = core.builtins.builtins[id];
        // A variation's or a form's code stands in a line's pieces: no value to follow.
        if (found.class != .value or arguments.len == 0) return .{};
        if (std.mem.eql(u8, found.name, "@field")) {
            var value = arguments[0];
            for (arguments[1..]) |*key| value = try flow.step_into(value, key);
            return value;
        }
        const results = story_types.type_of_builtin(id, &.{Type.set(0)});
        return switch (results.kind) {
            // It gives items of the set it takes.
            .set => .{ .enums = arguments[0].enums, .is_unknown = arguments[0].is_unknown },
            // `@plural_of` gives a form of its list.
            .text => .{ .is_text = true, .fields = (try flow.join_all(arguments)).fields },
            else => .{},
        };
    }

    fn join_all(flow: *Flow, values: []const Value) Allocator.Error!Value {
        var result: Value = .{};
        for (values) |value| result = try flow.join(result, value);
        result.name = null;
        return result;
    }

    /// What is `left` or `right`.
    fn join(flow: *Flow, left: Value, right: Value) Allocator.Error!Value {
        var ends: std.ArrayList(PathEnd) = .empty;
        for (right.ends) |end| {
            if (!has_end(left.ends, end)) try ends.append(flow.arena, end);
        }
        if (ends.items.len > 0) try ends.appendSlice(flow.arena, left.ends);
        var fields: std.ArrayList(Field) = .empty;
        for (right.fields) |field| {
            if (!has_field(left.fields, field)) try fields.append(flow.arena, field);
        }
        if (fields.items.len > 0) try fields.appendSlice(flow.arena, left.fields);
        return .{
            .enums = left.enums | right.enums,
            .ends = if (ends.items.len > 0) ends.items else left.ends,
            .fields = if (fields.items.len > 0) fields.items else left.fields,
            .is_unknown = left.is_unknown or right.is_unknown,
        };
    }
};

fn has_end(ends: []const PathEnd, wanted: PathEnd) bool {
    for (ends) |end| {
        if (end.data_file != wanted.data_file or end.type != wanted.type) continue;
        if (std.mem.eql(u8, end.marker.name, wanted.marker.name)) return true;
    }
    return false;
}

fn has_field(fields: []const Field, wanted: Field) bool {
    return for (fields) |field| {
        if (std.meta.eql(field, wanted)) break true;
    } else false;
}

/// How many values a message's slots leave: one per value or `if`, a form's arguments.
fn slots_of(linked: *const Linked, message: u32) u32 {
    const range = linked.tables.messages[message].pieces;
    var slots: u32 = 0;
    for (linked.tables.message_pieces[range.start..][0..range.count]) |piece| {
        switch (piece.kind_of()) {
            .value, .form_if => slots += 1,
            .form_builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(piece.builtin);
                slots += call.arguments;
            },
            .text, .broken, .separator, .close, .glue => {},
        }
    }
    assert(slots <= linked.tables.code_opcodes.len);
    return slots;
}

/// Works out what each declaration of `linked` may hold.
pub fn work_out(arena: Allocator, linked: *const Linked) Allocator.Error!Flow {
    const declarations = linked.tree.declarations;
    var enums: std.ArrayList(u32) = .empty;
    for (declarations, 0..) |declaration, index| {
        if (declaration.kind == .@"enum") try enums.append(arena, @intCast(index));
    }
    assert(enums.items.len <= limits.enums_max);
    var flow: Flow = .{
        .arena = arena,
        .linked = linked,
        .enum_declarations = enums.items,
        .values = try arena.alloc(Value, declarations.len),
        .is_given = try arena.alloc(bool, declarations.len),
        .callables = try callables_of(arena, linked),
    };
    @memset(flow.is_given, false);
    start_from_types(&flow);
    try settle(&flow);
    // What the host gives: nothing in the story tells it.
    for (declarations, linked.parameter_types, flow.is_given, 0..) |found, the_type, given, index| {
        if (found.kind != .parameter or the_type.kind_of() != .unknown or given) continue;
        try flow.add(@intCast(index), .unknown);
    }
    for (linked.tables.functions, linked.function_kinds) |function, kind| {
        const declaration = function.declaration.to_int();
        const is_set = kind == .set and flow.values[declaration].enums == 0;
        if (!function.flags.@"extern" or !(is_set or kind == .unknown)) continue;
        try flow.add(declaration, .unknown);
    }
    try settle(&flow);
    return flow;
}

/// The function or routine that each instruction stands in.
fn callables_of(arena: Allocator, linked: *const Linked) Allocator.Error![]const u32 {
    const tables = &linked.tables;
    const callables = try arena.alloc(u32, tables.code_opcodes.len);
    @memset(callables, none);
    for (tables.functions) |function| {
        const declaration = function.declaration.to_int();
        @memset(callables[function.value.start..][0..function.value.count], declaration);
        for (tables.arms[function.arms.start..][0..function.arms.count]) |arm| {
            @memset(callables[arm.condition.start..][0..arm.condition.count], declaration);
            @memset(callables[arm.value.start..][0..arm.value.count], declaration);
        }
    }
    for (tables.routines) |routine| {
        const declaration = routine.declaration.to_int();
        @memset(callables[routine.body.start..][0..routine.body.count], declaration);
    }
    // A text's slots stand before the code that prints it.
    for (tables.messages) |message| {
        if (message.owner.is_none()) continue;
        const kind = linked.tree.declarations[message.owner.to_int()].kind;
        if (kind != .function and kind != .routine) continue;
        for (tables.message_pieces[message.pieces.start..][0..message.pieces.count]) |piece| {
            @memset(callables[piece.code.start..][0..piece.code.count], message.owner.to_int());
        }
    }
    return callables;
}

/// Gives each declaration what the link knows of it.
fn start_from_types(flow: *Flow) void {
    const linked = flow.linked;
    const tables = &linked.tables;
    @memset(flow.values, .{});
    for (flow.values, linked.parameter_types, linked.tree.declarations) |*value, the_type, found| {
        if (found.kind != .parameter) continue;
        if (the_type.kind_of() == .set) value.enums = flow.bit(the_type.enum_declaration);
        value.is_text = the_type.kind_of() == .text;
    }
    for (tables.variables, linked.variable_kinds) |variable, kind| {
        flow.values[variable.declaration.to_int()].is_text = kind == .text;
    }
    for (tables.functions, linked.function_kinds) |function, kind| {
        flow.values[function.declaration.to_int()].is_text = kind == .text;
    }
}

/// Runs over the code until nothing new is found.
fn settle(flow: *Flow) Allocator.Error!void {
    const tables = &flow.linked.tables;
    assert(flow.stack.items.len == 0);
    const all: CodeRange = .{ .start = 0, .count = @intCast(tables.code_opcodes.len) };
    // Each run but the last adds an enum, a place in the data or a mark to a declaration.
    const runs_max = std.math.maxInt(u32);
    for (0..runs_max) |_| {
        flow.has_grown = false;
        try flow.run_over(all);
        flow.stack.clearRetainingCapacity();
        for (tables.variables) |variable| {
            try flow.add(variable.declaration.to_int(), try flow.value_of(variable.value));
        }
        for (tables.functions) |function| {
            const declaration = function.declaration.to_int();
            if (!function.flags.table) {
                try flow.add(declaration, try flow.value_of(function.value));
                continue;
            }
            for (tables.arms[function.arms.start..][0..function.arms.count]) |arm| {
                try flow.add(declaration, try flow.value_of(arm.value));
            }
        }
        if (!flow.has_grown) return;
    }
    unreachable;
}
