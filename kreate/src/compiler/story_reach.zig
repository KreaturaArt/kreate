//! What a starting value may reach (spec §4.2.2, §13.2.3.8). A folder's or a character's
//! variable is worked out when a new story state is made, so its starting value may read
//! literals, items, sets, data and functions, but no state: not a variable, a history, an
//! extern function, a variation or a run built-in, directly or through the functions it calls.
//!
//! For each such variable a walk, with an explicit stack, follows its starting value's code
//! and the code of each function it calls, once per variable: a function's value, or its
//! table's conditions and values, and the code of its text line's slots.
//! The first thing it may not reach is reported at the variable, naming what and where.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_instructions = @import("unit_instructions.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");

const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Imported = story_import.Imported;
const Unit = unit_module.Unit;
const CodeRange = @import("unit_tables.zig").CodeRange;
const Opcode = unit_instructions.Opcode;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const none = story_tree.none;

/// The built-ins that read the run (§4.2.2), by id.
pub const run_builtins: [unit_builtins.builtins.len]bool = ids: {
    var result: [unit_builtins.builtins.len]bool = @splat(false);
    const names = [_][]const u8{
        "@turns",        "@times",  "@this_visit",  "@picks_since",
        "@choice_count", "@random", "@random_item",
    };
    for (names) |name| result[unit_builtins.ids.get(name).?] = true;
    break :ids result;
};

/// A code range to walk, in a unit, and the function it belongs to, or `none` for the
/// starting value itself.
const Frame = struct {
    unit: u32,
    code: CodeRange,
    function: u32,
};

/// What a walk found it may not reach.
const Reached = struct {
    what: enum { variable, history, extern_function, variation, run_builtin },
    /// The declaration, for a variable, a history or an extern function.
    declaration: u32 = none,
    builtin: u8 = 0,
    /// The function whose code reached it, or `none` for the starting value itself.
    function: u32,
};

const Buffers = struct {
    /// Each function declaration's record in its unit's `functions`, else `none`.
    records: []u32,
    /// The variable whose walk last visited each function: so each is visited once per walk.
    visited_by: []u32,
    /// The function, or `none` for the starting value, whose code first called each function.
    callers: []u32,
    stack: []Frame,

    fn carve(carver: *Carver, declarations: u32, frames: u32) Buffers {
        const buffers: Buffers = .{
            .records = carver.take(u32, declarations),
            .visited_by = carver.take(u32, declarations),
            .callers = carver.take(u32, declarations),
            .stack = carver.take(Frame, frames),
        };
        assert(carver.counting or buffers.stack.len == frames);
        return buffers;
    }
};

/// A starting value's frame, and each function's value, arms' and text line pieces', at most.
fn frames_max(imported: *const Imported) u32 {
    var frames: u32 = 1;
    for (0..imported.units.len) |index| {
        const tables = imported.unit(@intCast(index)).tables;
        frames += @intCast(tables.functions.len + 2 * tables.arms.len);
        frames += @intCast(tables.message_pieces.len);
    }
    assert(frames >= 1);
    return frames;
}

/// The bytes of memory `check` needs.
pub fn memory_bytes(imported: *const Imported, declarations: u32) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, declarations, frames_max(imported));
    assert(carver.used > 0);
    return carver.used;
}

const Context = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    buffers: Buffers,
    stack_count: u32 = 0,

    fn push(context: *Context, frame: Frame) void {
        assert(context.stack_count < context.buffers.stack.len);
        context.buffers.stack[context.stack_count] = frame;
        context.stack_count += 1;
    }

    /// Pushes the code of `function`, called from `caller`, unless this walk visited it.
    fn visit(context: *Context, variable: u32, function: u32, caller: u32) void {
        const buffers = context.buffers;
        if (buffers.visited_by[function] == variable) return;
        buffers.visited_by[function] = variable;
        buffers.callers[function] = caller;
        const unit = context.tree.declarations[function].unit;
        const tables = context.imported.unit(unit).tables;
        const record = tables.functions[buffers.records[function]];
        context.push(.{ .unit = unit, .code = record.value, .function = function });
        for (tables.arms[record.arms.start..][0..record.arms.count]) |arm| {
            context.push(.{ .unit = unit, .code = arm.condition, .function = function });
            context.push(.{ .unit = unit, .code = arm.value, .function = function });
        }
    }
};

/// Reports each folder or character variable whose starting value reaches what it may not,
/// in `memory`, `memory_bytes` long for the tree's declarations.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) void {
    const declarations: u32 = @intCast(tree.declarations.len);
    assert(memory.len >= memory_bytes(imported, declarations));
    var carver: Carver = .init(memory);
    var context: Context = .{
        .imported = imported,
        .tree = tree,
        .resolved = resolved,
        .buffers = .carve(&carver, declarations, frames_max(imported)),
    };
    @memset(context.buffers.records, none);
    @memset(context.buffers.visited_by, none);
    for (0..imported.units.len) |index| {
        const unit_index: u32 = @intCast(index);
        for (imported.unit(unit_index).tables.functions, 0..) |function, record| {
            const declaration = tree.story_declaration(unit_index, function.declaration.to_int());
            context.buffers.records[declaration] = @intCast(record);
        }
    }
    for (0..imported.units.len) |index| {
        const unit_index: u32 = @intCast(index);
        for (imported.unit(unit_index).tables.variables) |variable| {
            const declaration = tree.story_declaration(unit_index, variable.declaration.to_int());
            if (!is_state_variable(tree, declaration)) continue;
            context.stack_count = 0;
            context.push(.{ .unit = unit_index, .code = variable.value, .function = none });
            const reached = walk(&context, declaration) orelse continue;
            report(&context, sink, declaration, reached);
        }
    }
}

/// Whether `declaration` is a folder's or a character's variable: not an area's.
fn is_state_variable(tree: *const Tree, declaration: u32) bool {
    const variable = tree.declarations[declaration];
    assert(variable.kind == .variable);
    if (variable.scope == none) return true;
    return tree.declarations[variable.scope].kind == .character;
}

/// Walks the frames on the stack, and the functions they call, until one reaches what a
/// starting value may not: that, or null.
fn walk(context: *Context, variable: u32) ?Reached {
    var frames: u32 = 0;
    while (context.stack_count > 0) : (frames += 1) {
        // Each function's frames are pushed once a walk.
        assert(frames < context.buffers.stack.len);
        context.stack_count -= 1;
        const frame = context.buffers.stack[context.stack_count];
        const unit = context.imported.unit(frame.unit);
        const opcodes = unit.tables.code_opcodes[frame.code.start..][0..frame.code.count];
        const operands = unit.tables.code_operands[frame.code.start..][0..frame.code.count];
        for (opcodes, operands) |opcode_byte, operand| {
            const opcode: Opcode = @fromBackingInt(@intCast(opcode_byte));
            if (step(context, variable, &unit, frame, opcode, operand)) |reached| return reached;
        }
    }
    return null;
}

/// One instruction of a walk: what it reaches that a starting value may not, if anything.
/// A function it calls is pushed to be walked in turn.
fn step(
    context: *Context,
    variable: u32,
    unit: *const Unit,
    frame: Frame,
    opcode: Opcode,
    operand: u32,
) ?Reached {
    const tree = context.tree;
    switch (opcode) {
        .load, .call => {
            const resolution = context.resolved.resolution(frame.unit, operand);
            if (resolution.kind != .declaration) return null;
            const declaration = tree.declarations[resolution.index];
            const reached: Reached = .{
                .what = .variable,
                .declaration = resolution.index,
                .function = frame.function,
            };
            switch (declaration.kind) {
                .variable => return reached,
                .cue, .option, .area => {
                    var history = reached;
                    history.what = .history;
                    return history;
                },
                .function => {},
                else => return null,
            }
            const tables = context.imported.unit(declaration.unit).tables;
            const record = tables.functions[context.buffers.records[resolution.index]];
            if (record.flags.@"extern") {
                var extern_function = reached;
                extern_function.what = .extern_function;
                return extern_function;
            }
            context.visit(variable, resolution.index, frame.function);
            return null;
        },
        .builtin => {
            const call: unit_instructions.BuiltinCall = @bitCast(operand);
            if (!run_builtins[call.builtin]) return null;
            return .{ .what = .run_builtin, .builtin = call.builtin, .function = frame.function };
        },
        .message => {
            const message = unit.tables.messages[operand];
            const range = message.pieces;
            const pieces = unit.tables.message_pieces[range.start..][0..range.count];
            for (pieces) |piece| {
                if (piece.code.count > 0) {
                    var slot = frame;
                    slot.code = piece.code;
                    context.push(slot);
                }
                if (piece.kind_of() != .form_builtin) continue;
                const call: unit_instructions.BuiltinCall = @bitCast(piece.builtin);
                if (unit_builtins.builtins[call.builtin].class != .variation) continue;
                return .{ .what = .variation, .builtin = call.builtin, .function = frame.function };
            }
            return null;
        },
        else => return null,
    }
}

/// `'coins' calls 'price_of', which reads the variable 'day' (market.krt:42)`, at `coins`;
/// through more functions, `'coins' calls 'total', and so 'price_of', which …`.
fn report(context: *const Context, sink: *Sink, variable: u32, reached: Reached) void {
    const tree = context.tree;
    const files = context.imported.listing.files;
    // Four names, each cut, a path and a few words fit; the message is cut after.
    var buffer: [4 * story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    write_name(&writer, tree, variable) catch unreachable;
    if (reached.function != none) {
        var first = reached.function;
        var links: u32 = 0;
        while (context.buffers.callers[first] != none) : (links += 1) {
            // Each function's caller was visited before it, so the chain ends.
            assert(links < tree.declarations.len);
            first = context.buffers.callers[first];
        }
        writer.writeAll(" calls ") catch unreachable;
        write_name(&writer, tree, first) catch unreachable;
        if (first != reached.function) {
            writer.writeAll(", and so ") catch unreachable;
            write_name(&writer, tree, reached.function) catch unreachable;
        }
        writer.writeAll(", which") catch unreachable;
    }
    write_reached(&writer, context, reached) catch unreachable;
    const declaration = tree.declarations[variable];
    const path = files[declaration.file].path;
    sink.add(path, .starting_value, declaration.place, cut(writer.buffered()));
}

fn write_reached(
    writer: *std.Io.Writer,
    context: *const Context,
    reached: Reached,
) std.Io.Writer.Error!void {
    const tree = context.tree;
    switch (reached.what) {
        .variable => try writer.writeAll(" reads the variable "),
        .history => try writer.print(
            " reads the history of the {t} ",
            .{tree.declarations[reached.declaration].kind},
        ),
        .extern_function => try writer.writeAll(" calls the extern function "),
        .variation, .run_builtin => {
            const noun = if (reached.what == .variation) "variation" else "run built-in";
            try writer.print(" uses the {s} ", .{noun});
            const name = unit_builtins.builtins[reached.builtin].name;
            return unit_names.write_quoted(writer, "", name);
        },
    }
    try write_name(writer, tree, reached.declaration);
    const declaration = tree.declarations[reached.declaration];
    try writer.writeAll(" (");
    try story_tree.write_path(writer, context.imported.listing.files[declaration.file].path);
    try writer.print(":{d})", .{declaration.place.line});
}

fn write_name(writer: *std.Io.Writer, tree: *const Tree, declaration: u32) !void {
    assert(declaration < tree.declarations.len);
    try unit_names.write_quoted(writer, "", tree.strings.get(tree.declarations[declaration].name));
}

/// `text`, cut at a code point to a diagnostic's length.
fn cut(text: []const u8) []const u8 {
    if (text.len <= story_diagnostics.message_bytes_max) return text;
    var end: u32 = story_diagnostics.message_bytes_max;
    // Back to the start of a code point: never more than 3 continuation bytes.
    while (text[end] & 0xc0 == 0x80) end -= 1;
    assert(end + 3 >= story_diagnostics.message_bytes_max);
    return text[0..end];
}
