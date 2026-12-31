//! The checks that need a value's type (spec §3.6.2, §3.6.7, §4.5.8, §6.4): `@field`'s keys,
//! the arguments of typed parameters, the uses of plural texts, and what operators, conditions,
//! variables and built-ins take.
//!
//! Each unit's code is scanned once, a value per stack slot: its type (story_types.zig), the
//! literal it is, if one, and the reference it was read through, for a diagnostic's place. An
//! expression's code stands together, so its operands are on top when its instruction comes.
//!
//! - **`@field` keys:** a literal key, a text or an item, names a field the struct has or an
//!   entry the shipped map has; a whole number steps into an array. A key whose type is an
//!   enum is proven to find an entry when the struct has a field for every item, or the map's
//!   shipped keys are every item; one that can't be proven is left to the run (§13.3.7). What
//!   it leads to has a type all the same where all that it may find have one, so the literal
//!   keys after it are checked too.
//! - **Typed parameters:** a value passed to a parameter typed `.Enum` holds an item of that
//!   enum, when its type is known. A literal item is the form check's (story_forms.zig).
//! - **Plural texts:** only `@plural_of` reads one: a line doesn't print it, `+` doesn't join
//!   it, and nothing compares it.
//! - **Operands:** what an operator, a condition, a variable or a built-in can't take
//!   (story_operands.zig), and a constant that divides by zero or gives a built-in no range. A
//!   report stands at the operand, or where what takes it does when that is a literal.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_instructions = @import("unit_instructions.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");
const story_paths = @import("story_paths.zig");
const story_data = @import("story_data.zig");
const story_suggestions = @import("story_suggestions.zig");
const tokenizer_module = @import("tokenizer.zig");
const story_types = @import("story_types.zig");
const story_operands = @import("story_operands.zig");
const story_code_ends = @import("story_code_ends.zig");
const story_documents = @import("story_documents.zig");

const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const Imported = story_import.Imported;
const Unit = unit_module.Unit;
const Opcode = unit_instructions.Opcode;
const Tree = story_tree.Tree;
const Facts = story_forms.Facts;
const Type = story_types.Type;
const End = story_code_ends.End;
const Takes = story_operands.Takes;
const write_type = story_operands.write_type;
const Cursor = story_paths.Cursor;
const Nearest = core.nearest.Nearest;
const Span = story_suggestions.Span;
const PathEnd = story_paths.PathEnd;
const no_node = kreate_data.document.none;
const none = story_tree.none;

/// What the scan knows of a value on the stack.
const Value = struct {
    type: Type = .unknown,
    constant: Constant = .none,
    /// The unit's reference it was read through, or `none`.
    origin: u32 = none,
    /// The reference it was worked out from, for a report's place: `origin`, else that of the
    /// first argument that has one.
    near: u32 = none,
    /// How many `@field` calls stand around `near`, each the first argument of the next, in the
    /// expression whose value this is; null where another call does.
    calls: ?u32 = 0,
    /// Where a path into data ends, for a data value or one of its scalars.
    end: PathEnd = .{},
};

const Constant = union(enum) {
    none,
    text: u32,
    whole: i32,
    /// An item's declaration.
    item: u32,
    decimal: f32,

    fn is_zero(constant: Constant) bool {
        return switch (constant) {
            .whole => |whole| whole == 0,
            .decimal => |decimal| decimal == 0,
            .none, .text, .item => false,
        };
    }
};

/// A fault of literals alone, which have no place of their own: it waits for the next that is
/// known, that of what takes their value.
const Pending = struct {
    bytes: [story_diagnostics.message_bytes_max]u8,
    count: u32,
    /// The word its row starts with, for a row whose code names no place: the next one known is
    /// in a row after it.
    row_word: []const u8 = "",
};

/// A literal key of a `@field`, a text, for a tool that asks what stands at it.
pub const Key = struct {
    /// The first of the unit's references in the call, and how many `@field` calls stand around
    /// it inside this one, each the first argument of the next.
    reference: u32,
    calls: u32,
    /// Its place among the call's arguments, from 1.
    place: u32,
    name: []const u8,
    /// What it leads to, or null where only the run knows.
    cursor: ?Cursor,
};

/// Where the literal key `key` stands, with its quotes; null for one written with escapes, or
/// in a call that isn't found.
pub fn key_span(unit: *const Unit, source: []const u8, key: Key) ?Span {
    const start = argument_start(unit, source, key.reference, key.calls, key.place) orelse
        return null;
    return text_span(source, start, key.name);
}

/// Where the text `text` stands in quotes at byte `start` of a script, as it is.
fn text_span(source: []const u8, start: u32, text: []const u8) ?Span {
    var tokenizer: tokenizer_module.Tokenizer = .init_at(source, start);
    const token = tokenizer.next();
    if (token.tag != .string) return null;
    assert(token.end - token.start >= 2);
    const written = source[token.start + 1 .. token.end - 1];
    if (!std.mem.eql(u8, written, text)) return null;
    return .{ .start = token.start, .end = token.end };
}

/// Where argument `place`, not the first, starts of the call that `calls` others, each the first
/// argument of the next, part from its first reference. Null if other calls stand between.
fn argument_start(
    unit: *const Unit,
    source: []const u8,
    reference: u32,
    calls: u32,
    place: u32,
) ?u32 {
    assert(place > 0);
    const start = unit.position(unit.references[reference].position).offset;
    var tokenizer: tokenizer_module.Tokenizer = .init_at(source, start);
    const depth_of_call = -@as(i64, calls);
    var depth: i64 = 0;
    var commas: u32 = 0;
    // Each turn takes a token, of a byte at least.
    for (start..source.len) |_| {
        const token = tokenizer.next();
        switch (token.tag) {
            .paren_left => depth += 1,
            .paren_right => depth -= 1,
            .comma => if (depth == depth_of_call) {
                commas += 1;
                if (commas == place) return tokenizer.next().start;
            },
            .end_of_file => return null,
            else => {},
        }
        if (depth < depth_of_call) return null;
    }
    return null;
}

/// The longest unit's code: no scan pushes more values than it has instructions.
fn code_max_of(imported: *const Imported) u32 {
    var code_max: u32 = 1;
    for (0..imported.units.len) |index| {
        const code = imported.unit(@intCast(index)).tables.code_opcodes;
        code_max = @max(code_max, @as(u32, @intCast(code.len)));
    }
    assert(code_max >= 1);
    return code_max;
}

/// The bytes of memory `check` needs.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    const code_max = code_max_of(imported);
    _ = carver.take(Value, code_max);
    _ = carver.take(End, code_max + 1);
    assert(carver.used > 0);
    return carver.used;
}

const Context = struct {
    reader: *const story_types.Reader,
    facts: []const Facts,
    sink: *Sink,
    unit: Unit,
    unit_index: u32,
    path: []const u8,
    source: []const u8,
    stack: []Value,
    count: u32 = 0,
    /// What takes each expression's value, by where its code ends.
    ends: []End,
    pending: ?Pending = null,
    /// Takes the literal keys, with room for every text of the code, if a tool asks.
    keys: ?*std.ArrayList(Key) = null,

    fn push(context: *Context, value: Value) void {
        assert(context.count < context.stack.len);
        context.stack[context.count] = value;
        context.count += 1;
    }

    /// The top `count` values, or as many as there are: a line's slots stand before the rows
    /// that print it, so a scan may meet a pop of values it holds deeper down.
    fn take(context: *Context, count: u32) []const Value {
        const taken = @min(count, context.count);
        context.count -= taken;
        return context.stack[context.count..][0..taken];
    }

    fn tree(context: *const Context) *const Tree {
        return context.reader.tree;
    }

    fn report_code(
        context: *Context,
        reference: u32,
        code: story_diagnostics.Code,
        message: []const u8,
    ) void {
        assert(message.len > 0);
        const position = context.unit.position(context.unit.references[reference].position);
        const place: Place = .{ .line = position.line, .column = position.column };
        context.sink.add(context.path, code, place, message);
    }

    /// Reports what can't be taken, at the reference `near`, or where the next place is known.
    fn fault(context: *Context, near: u32, message: []const u8) void {
        assert(message.len > 0);
        if (near != none) return context.report_code(near, .operand_type, cut(message));
        // The next that would wait too is found once this one is mended.
        if (context.pending != null) return;
        const kept = cut(message);
        context.pending = .{ .bytes = undefined, .count = @intCast(kept.len) };
        @memcpy(context.pending.?.bytes[0..kept.len], kept);
    }

    /// Reports the fault that waits for a place, if one does: at `position`, or at the row
    /// before it that the fault says.
    fn place_pending(context: *Context, position: unit_module.PositionIndex) void {
        const pending = context.pending orelse return;
        const offset = context.unit.position(position).offset;
        const start = if (pending.row_word.len > 0)
            row_before(context.source, offset, pending.row_word) orelse offset
        else
            offset;
        const place = story_data.place_of(context.source, start);
        context.sink.add(context.path, .operand_type, place, pending.bytes[0..pending.count]);
        context.pending = null;
    }

    fn place_at_reference(context: *Context, reference: u32) void {
        context.place_pending(context.unit.references[reference].position);
    }

    /// `'first'`, `middle`, `'second'`, then `tail`, at a key, if its place is known.
    fn report(
        context: *Context,
        place: KeyPlace,
        first: []const u8,
        middle: []const u8,
        second: []const u8,
        tail: []const u8,
        nearest: ?*const Nearest,
    ) void {
        const start = place.start orelse start: {
            if (place.reference == none) return;
            const position = context.unit.references[place.reference].position;
            break :start context.unit.position(position).offset;
        };
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // Two names, cut, and a few words fit.
        unit_names.write_quoted(&writer, "", first) catch unreachable;
        writer.writeAll(middle) catch unreachable;
        if (second.len > 0) unit_names.write_quoted(&writer, "", second) catch unreachable;
        writer.writeAll(tail) catch unreachable;
        var nearly: ?story_diagnostics.Edit = null;
        // The name alone, without its quotes: a name that is close is none without a letter.
        if (nearest) |it| if (text_span(context.source, start, it.word)) |span| {
            if (it.word.len > 0) nearly = story_suggestions.edit_at(it, context.path, .{
                .start = span.start + 1,
                .end = span.end - 1,
            });
        };
        context.sink.put(.{
            .path = context.path,
            .code = .data,
            .place = story_data.place_of(context.source, start),
            .message = writer.buffered(),
            .nearly = nearly,
        });
    }
};

/// Checks every unit's `@field` keys, typed arguments, plural texts and operands, in
/// `memory`, `memory_bytes(imported)` long.
pub fn check(
    imported: *const Imported,
    reader: *const story_types.Reader,
    facts: []const Facts,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) void {
    assert(memory.len >= memory_bytes(imported));
    assert(facts.len == reader.tree.declarations.len);
    var carver: Carver = .init(memory);
    const code_max = code_max_of(imported);
    const stack = carver.take(Value, code_max);
    const ends = carver.take(End, code_max + 1);
    for (0..imported.units.len) |unit_index| {
        const file = imported.units[unit_index].file;
        const unit = imported.unit(@intCast(unit_index));
        var context: Context = .{
            .reader = reader,
            .facts = facts,
            .sink = sink,
            .unit = unit,
            .unit_index = @intCast(unit_index),
            .path = imported.listing.files[file].path,
            .source = imported.listing.files[file].bytes,
            .stack = stack,
            .ends = ends[0 .. unit.tables.code_opcodes.len + 1],
        };
        scan(&context);
    }
}

/// The literal keys of the `@field` calls of unit `unit_index`, whose story linked: then its
/// check reports nothing to `sink`.
pub fn keys_in(
    arena: std.mem.Allocator,
    reader: *const story_types.Reader,
    facts: []const Facts,
    unit_index: u32,
    sink: *Sink,
) std.mem.Allocator.Error![]const Key {
    assert(facts.len == reader.tree.declarations.len);
    const imported = reader.imported;
    const unit = imported.unit(unit_index);
    var texts_count: u32 = 0;
    for (unit.tables.code_opcodes) |opcode| {
        texts_count += @intFromBool(opcode == @backingInt(Opcode.text));
    }
    if (texts_count == 0) return &.{};
    var keys: std.ArrayList(Key) = try .initCapacity(arena, texts_count);
    const file = imported.listing.files[imported.units[unit_index].file];
    var context: Context = .{
        .reader = reader,
        .facts = facts,
        .sink = sink,
        .unit = unit,
        .unit_index = unit_index,
        .path = file.path,
        .source = file.bytes,
        .stack = try arena.alloc(Value, unit.tables.code_opcodes.len),
        .ends = try arena.alloc(End, unit.tables.code_opcodes.len + 1),
        .keys = &keys,
    };
    const total_before = sink.total();
    scan(&context);
    assert(sink.total() == total_before);
    return keys.items;
}

fn scan(context: *Context) void {
    assert(context.count == 0 and context.pending == null);
    const tables = context.unit.tables;
    story_code_ends.find(&context.unit, context.ends);
    for (tables.code_opcodes, tables.code_operands, 0..) |opcode, operand, index| {
        step(context, @fromBackingInt(@intCast(opcode)), operand);
        check_end(context, @intCast(index + 1));
    }
    const pending = context.pending orelse return;
    // The file's last row names no place, and nothing stands after it.
    const start = row_before(context.source, @intCast(context.source.len), pending.row_word);
    const place = if (start) |offset| story_data.place_of(context.source, offset) else null;
    context.sink.add(context.path, .operand_type, place, pending.bytes[0..pending.count]);
}

fn step(context: *Context, opcode: Opcode, operand: u32) void {
    switch (opcode) {
        .integer => context.push(.{ .type = .whole, .constant = .{ .whole = @bitCast(operand) } }),
        .decimal => context.push(.{
            .type = .decimal,
            .constant = .{ .decimal = @bitCast(operand) },
        }),
        .text => context.push(.{ .type = .text, .constant = .{ .text = operand } }),
        .true, .false => context.push(.{ .type = .truth }),
        .set => {
            const items = context.take(operand);
            for (items) |item| check_item(context, item);
            context.push(.{ .type = .set(none), .near = near_of(items), .calls = null });
        },
        .message => {
            _ = context.take(message_slots(&context.unit, operand));
            context.push(.{ .type = .text });
        },
        .load => {
            context.place_at_reference(operand);
            context.push(value_of(context, operand));
        },
        .reference => context.push(.{ .origin = operand, .near = operand }),
        .call, .run => {
            context.place_at_reference(operand);
            const arguments = context.take(context.unit.references[operand].detail);
            check_arguments(context, operand, arguments);
            if (opcode == .call) {
                const result = context.reader.load(context.unit_index, operand);
                context.push(.{ .type = result, .origin = operand, .near = operand });
            }
        },
        .builtin => {
            const call: unit_instructions.BuiltinCall = @bitCast(operand);
            const arguments = context.take(call.arguments);
            check_builtin(context, call.builtin, arguments);
            context.push(builtin(context, call.builtin, arguments));
        },
        .negate, .not => push_unary(context, opcode),
        .multiply, .divide, .add, .subtract => push_arithmetic(context, opcode),
        .equal, .not_equal, .less, .less_equal, .greater, .greater_equal, .has, .lacks => {
            const operands = context.take(2);
            check_plurals(context, operands, "compared");
            check_operands(context, opcode, operands);
            context.push(.{ .type = .truth, .near = near_of(operands), .calls = null });
        },
        .jump_if_false_or_pop, .jump_if_true_or_pop => {
            const operator: story_code_ends.Operator =
                if (opcode == .jump_if_false_or_pop) .@"and" else .@"or";
            for (context.take(1)) |left| check_taken(context, @tagName(operator), .truth, left);
            assert(context.ends.len > operand);
            context.ends[operand].operator = operator;
        },
        .say, .tag, .run_builtin, .store, .setting, .go, .ask => step_row(context, opcode, operand),
        .jump_if_false, .jump, .finish, .vary => step_row(context, opcode, operand),
    }
}

/// An instruction of a row, which leaves no value: it is a place for a fault that waits.
fn step_row(context: *Context, opcode: Opcode, operand: u32) void {
    switch (opcode) {
        .say, .tag => {
            _ = context.take(message_slots(&context.unit, operand));
            context.place_pending(context.unit.tables.messages[operand].position);
        },
        .run_builtin => {
            const call: unit_instructions.BuiltinCall = @bitCast(operand);
            check_builtin(context, call.builtin, context.take(call.arguments));
            name_row(context, core.builtins.builtins[call.builtin].name);
        },
        .jump_if_false => {
            for (context.take(1)) |condition| check_taken(context, "if", .truth, condition);
            name_row(context, "if");
        },
        .store, .setting => {
            context.place_at_reference(operand);
            for (context.take(1)) |value| check_stored(context, operand, value);
        },
        .go => context.place_at_reference(operand),
        .ask => context.place_pending(context.unit.tables.asks[operand].position),
        .jump, .finish, .vary => {},
        // An expression's.
        else => unreachable,
    }
}

/// The reference the first of `values` that has one was worked out from.
fn near_of(values: []const Value) u32 {
    for (values) |value| if (value.near != none) return value.near;
    return none;
}

/// A fault that waits is of the row whose code ends here, which starts with `word`.
fn name_row(context: *Context, word: []const u8) void {
    assert(word.len > 0);
    const pending = if (context.pending) |*pending| pending else return;
    if (pending.row_word.len == 0) pending.row_word = word;
}

/// Where the last row before byte `before` that starts with `word` does, or with `else` and
/// `word`. One that is on the line of `before` itself has its `:` before it.
fn row_before(source: []const u8, before: u32, word: []const u8) ?u32 {
    assert(before <= source.len);
    if (word.len == 0) return null;
    var end = before;
    // Each turn takes a line.
    for (0..source.len + 1) |turn| {
        const start = if (std.mem.lastIndexOfScalar(u8, source[0..end], '\n')) |at| at + 1 else 0;
        const line = std.mem.trimStart(u8, source[start..end], " ");
        const row = if (std.mem.startsWith(u8, line, "else ")) line["else ".len..] else line;
        const is_whole = turn > 0 or before == source.len or
            std.mem.indexOfScalar(u8, line, ':') != null;
        if (is_whole and std.mem.startsWith(u8, row, word)) {
            return @intCast(end - row.len);
        }
        if (start == 0) return null;
        end = @intCast(start - 1);
    }
    unreachable;
}

/// `-x` and `not x`.
fn push_unary(context: *Context, opcode: Opcode) void {
    const takes: Takes = if (opcode == .not) .truth else .number;
    const word = if (opcode == .not) "not" else "-";
    const operands = context.take(1);
    for (operands) |operand| check_taken(context, word, takes, operand);
    const known = operands.len == 1 and takes.may_take(operands[0].type);
    const result: Type = if (known) operands[0].type else .unknown;
    context.push(.{
        .type = if (opcode == .not) .truth else result,
        .near = near_of(operands),
        .calls = null,
    });
}

fn push_arithmetic(context: *Context, opcode: Opcode) void {
    const operands = context.take(2);
    // Only `+` joins texts: the other operators take no text at all (§6.4).
    if (opcode == .add) check_plurals(context, operands, "joined");
    check_operands(context, opcode, operands);
    const result: Type = if (operands.len == 2)
        story_types.type_of_arithmetic(opcode, operands[0].type, operands[1].type)
    else
        .unknown;
    context.push(.{ .type = result, .near = near_of(operands), .calls = null });
}

/// What takes the value of an expression whose code ends at `code_end`: `and` or `or`, for
/// their right operand, then a condition, a line or a declaration.
fn check_end(context: *Context, code_end: u32) void {
    const end = context.ends[code_end];
    if (end.operator != .none and context.count > 0) {
        const right = &context.stack[context.count - 1];
        check_taken(context, @tagName(end.operator), .truth, right.*);
        if (right.type.kind != .unknown) right.type = .truth;
    }
    if (end.use == .none) return;
    assert(context.count > 0);
    const value = context.stack[context.count - 1];
    switch (end.use) {
        .none => unreachable,
        .value => {},
        .needs, .wants, .@"if" => check_taken(context, @tagName(end.use), .truth, value),
        .printed => {
            check_plurals(context, &.{value}, "printed");
            if (value.type.kind == .data) {
                context.fault(value.near, "a line prints no data: print a value in it");
            }
        },
        .form => {
            assert(end.form.arguments <= context.count);
            const first = context.count - end.form.arguments;
            check_builtin(context, end.form.builtin, context.stack[first..context.count]);
        },
    }
    context.place_pending(end.position);
}

/// Reports a value that `word`, an operator, a condition or a built-in, can't take.
fn check_taken(context: *Context, word: []const u8, takes: Takes, value: Value) void {
    if (takes.may_take(value.type)) return;
    var buffer: [2 * story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    story_operands.write_taken(&writer, context.tree(), word, takes, value.type) catch
        unreachable;
    context.fault(value.near, writer.buffered());
}

/// Reports an item of `[a, b]` that is none, nor a set.
fn check_item(context: *Context, item: Value) void {
    if (Takes.set.may_take(item.type)) return;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A few words fit: no set, whose enum has a name, comes here.
    writer.writeAll("a set holds items, not ") catch unreachable;
    write_type(&writer, context.tree(), item.type) catch unreachable;
    context.fault(item.near, writer.buffered());
}

/// Reports two operands that can't stand together, or a division by a literal zero.
fn check_operands(context: *Context, opcode: Opcode, operands: []const Value) void {
    if (operands.len != 2) return;
    const left = operands[0];
    const right = operands[1];
    if (story_operands.may_stand(opcode, left.type, right.type)) {
        if (opcode != .divide or !right.constant.is_zero()) return;
        return context.fault(left.near, "'/' divides by zero");
    }
    // A plural text was reported where it is joined or compared.
    const only_plural = opcode != .multiply and opcode != .divide and opcode != .subtract;
    if (only_plural and (left.type.kind == .plural or right.type.kind == .plural)) return;
    var buffer: [2 * story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // Two names, cut, and a few words fit.
    story_operands.write_operands(&writer, context.tree(), opcode, left.type, right.type) catch
        unreachable;
    context.fault(near_of(operands), writer.buffered());
}

/// Reports a built-in's arguments that it can't take: of another type, a literal divisor of
/// `@mod` that isn't above zero, or literals of `@random` between which no number is.
fn check_builtin(context: *Context, id: u8, arguments: []const Value) void {
    const name = core.builtins.builtins[id].name;
    const takes = story_operands.arguments_of(name);
    // A count that doesn't match was reported at the call.
    if (takes.len != arguments.len) return;
    for (takes, arguments) |argument_takes, argument| {
        check_taken(context, name, argument_takes, argument);
    }
    if (arguments.len != 2 or arguments[1].constant != .whole) return;
    const second = arguments[1].constant.whole;
    if (std.mem.eql(u8, name, "@mod") and second <= 0) {
        return context.fault(arguments[0].near, "'@mod' takes a divisor above zero");
    }
    if (!std.mem.eql(u8, name, "@random") or arguments[0].constant != .whole) return;
    const first = arguments[0].constant.whole;
    if (first <= second) return;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    const message = std.fmt.bufPrint(
        &buffer,
        "'@random' takes the lower number first: none is from {d} to {d}",
        .{ first, second },
    ) catch unreachable;
    context.fault(none, message);
}

/// Reports a value of another type than the variable's it is set to, which keeps its starting
/// value's (§6.3).
fn check_stored(context: *Context, reference: u32, value: Value) void {
    const resolution = context.reader.resolved.resolution(context.unit_index, reference);
    if (resolution.kind != .declaration) return;
    if (context.tree().declarations[resolution.index].kind != .variable) return;
    if (resolution.names_taken < context.unit.references[reference].names_count) return;
    const held = context.reader.types[resolution.index];
    if (held.kind == .unknown or value.type.kind == .unknown) return;
    if (held.kind == value.type.kind) return;
    var buffer: [4 * story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A path and a name, each cut, and a few words fit.
    write_path(context, &writer, reference) catch unreachable;
    writer.writeAll(" holds ") catch unreachable;
    write_type(&writer, context.tree(), held) catch unreachable;
    writer.writeAll(", not ") catch unreachable;
    write_type(&writer, context.tree(), value.type) catch unreachable;
    context.fault(if (value.near != none) value.near else reference, writer.buffered());
}

/// Reports each of `operands` that is a plural text: only `@plural_of` reads one (§3.6.7).
fn check_plurals(context: *Context, operands: []const Value, comptime use: []const u8) void {
    assert(operands.len <= 2);
    for (operands) |operand| {
        if (operand.type.kind != .plural) continue;
        // A variable, a parameter, a path or a call gives it, or `@field`, from one of those.
        assert(operand.near != none);
        const tail = "a plural text, not " ++ use ++ ": use '@plural_of'";
        var buffer: [4 * story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A path, its names cut, and a few words fit; the message is cut after.
        if (operand.origin == none) {
            writer.writeAll("'@field' gives ") catch unreachable;
        } else {
            write_path(context, &writer, operand.origin) catch unreachable;
            const form = context.unit.references[operand.origin].form_of();
            writer.writeAll(if (form == .call) " gives " else " is ") catch unreachable;
        }
        writer.writeAll(tail) catch unreachable;
        context.report_code(operand.near, .data, cut(writer.buffered()));
    }
}

/// How many values a message's slots leave: one per value or `if`, a form's arguments.
fn message_slots(unit: *const Unit, message_index: u32) u32 {
    const range = unit.tables.messages[message_index].pieces;
    var slots: u32 = 0;
    for (unit.tables.message_pieces[range.start..][0..range.count]) |piece| {
        switch (piece.kind_of()) {
            .value, .form_if => slots += 1,
            .form_builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(piece.builtin);
                slots += call.arguments;
            },
            .text, .broken, .separator, .close, .glue => {},
        }
    }
    assert(slots <= unit.tables.code_opcodes.len);
    return slots;
}

/// What a reference read as a value gives, with the item it is, if one, and where its path
/// into data ends.
fn value_of(context: *const Context, reference: u32) Value {
    const reader = context.reader;
    const resolution = reader.resolved.resolution(context.unit_index, reference);
    var value: Value = .{
        .type = reader.load(context.unit_index, reference),
        .origin = reference,
        .near = reference,
    };
    const fields = resolution.names_taken < context.unit.references[reference].names_count;
    if (resolution.kind == .declaration and !fields) {
        if (context.tree().declarations[resolution.index].kind == .item) {
            value.constant = .{ .item = resolution.index };
        }
    }
    const end = reader.ends[reader.resolved.unit_reference_starts[context.unit_index] + reference];
    if (end.data_file != none) value.end = end;
    return value;
}

/// A value passed to a typed parameter is of its type, an item of its enum or a number, truth
/// value or text (§4.5.8), when its type is known and it is no literal item, which the form
/// check saw. A literal number is in the parameter's range.
fn check_arguments(context: *Context, reference: u32, arguments: []const Value) void {
    const tree = context.tree();
    const resolution = context.reader.resolved.resolution(context.unit_index, reference);
    if (resolution.kind != .declaration) return;
    const callee = resolution.index;
    const kind = tree.declarations[callee].kind;
    if (kind != .function and kind != .routine) return;
    // A count that doesn't match was reported at the call.
    if (arguments.len != context.facts[callee].parameters) return;
    for (arguments, 0..) |argument, position| {
        const parameter = callee + 1 + @as(u32, @intCast(position));
        assert(tree.declarations[parameter].kind == .parameter);
        const expected: Type = .of_parameter(context.facts[parameter]);
        if (expected.kind == .unknown) continue;
        if (is_item_literal(context, argument)) continue;
        const given = argument.type;
        if (given.kind == .unknown) continue;
        if (given.kind == expected.kind) {
            if (given.kind == .whole) check_range(context, reference, argument, parameter);
            if (given.kind != .set) continue;
            if (given.index == expected.index or given.index == none) continue;
        }
        report_argument(context, reference, argument, expected, parameter);
    }
}

/// Reports a literal outside its parameter's range (§4.5.8.4), at the call: `the value for
/// 'amount' is 1000, not from 1 to 999`.
fn check_range(context: *Context, call: u32, argument: Value, parameter: u32) void {
    if (argument.constant != .whole) return;
    const range = context.facts[parameter].parameter_range;
    if (range.contains(argument.constant.whole)) return;
    const tree = context.tree();
    var buffer: [2 * story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const parameter_name = tree.strings.get(tree.declarations[parameter].name);
    // A name, cut, three numbers and a few words fit.
    writer.writeAll("the value for ") catch unreachable;
    unit_names.write_quoted(&writer, "", parameter_name) catch unreachable;
    writer.print(" is {d}, not from {d} to {d}", .{
        argument.constant.whole, range.first, range.last,
    }) catch unreachable;
    context.report_code(call, .argument_type, cut(writer.buffered()));
}

/// Whether an argument is written `.x` or `.Enum`, without fields: the form check saw it.
fn is_item_literal(context: *const Context, argument: Value) bool {
    if (argument.origin == none) return argument.constant == .item;
    const reference = context.unit.references[argument.origin];
    if (reference.form_of() != .item) return false;
    const resolution =
        context.reader.resolved.resolution(context.unit_index, argument.origin);
    assert(resolution.names_taken <= reference.names_count);
    return resolution.names_taken == reference.names_count;
}

/// `'kind' holds an item of 'Mood', not of 'Spice', the type of 'spice'`, at the argument, or
/// `the value for 'spice' is a whole number, not an item of 'Spice'`, at the call.
fn report_argument(
    context: *Context,
    call: u32,
    argument: Value,
    expected: Type,
    parameter: u32,
) void {
    const tree = context.tree();
    var buffer: [4 * story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    assert(expected.kind != .unknown and argument.type.kind != .unknown);
    const parameter_name = tree.strings.get(tree.declarations[parameter].name);
    // Three names and a path, each cut, and a few words fit; the message is cut after.
    if (argument.origin != none) {
        write_path(context, &writer, argument.origin) catch unreachable;
        const form = context.unit.references[argument.origin].form_of();
        writer.writeAll(if (form == .call) " gives " else " holds ") catch unreachable;
        write_type(&writer, tree, argument.type) catch unreachable;
        writer.writeAll(", not ") catch unreachable;
        if (argument.type.kind == .set and expected.kind == .set) {
            const enum_name = tree.strings.get(tree.declarations[expected.index].name);
            writer.writeAll("of ") catch unreachable;
            unit_names.write_quoted(&writer, "", enum_name) catch unreachable;
        } else {
            write_type(&writer, tree, expected) catch unreachable;
        }
        writer.writeAll(", the type of ") catch unreachable;
        unit_names.write_quoted(&writer, "", parameter_name) catch unreachable;
    } else {
        writer.writeAll("the value for ") catch unreachable;
        unit_names.write_quoted(&writer, "", parameter_name) catch unreachable;
        writer.writeAll(" is ") catch unreachable;
        write_type(&writer, tree, argument.type) catch unreachable;
        writer.writeAll(", not ") catch unreachable;
        write_type(&writer, tree, expected) catch unreachable;
    }
    const place = if (argument.origin != none) argument.origin else call;
    context.report_code(place, .argument_type, cut(writer.buffered()));
}

/// A reference's path, `'market.spices'`, its names cut each.
fn write_path(context: *const Context, writer: *std.Io.Writer, reference: u32) !void {
    const found = context.unit.references[reference];
    try writer.writeAll("'");
    for (0..found.names_count) |position| {
        if (position > 0) try writer.writeAll(".");
        const local = context.unit.reference_names[found.names_start + position];
        const name = context.unit.strings.get(local);
        try writer.writeAll(name[0..@min(name.len, unit_names.quoted_name_bytes_max)]);
    }
    try writer.writeAll("'");
}

/// The last name of a reference's path.
fn last_name(context: *const Context, reference: u32) []const u8 {
    const found = context.unit.references[reference];
    assert(found.names_count >= 1);
    const local = context.unit.reference_names[found.names_start + found.names_count - 1];
    return context.unit.strings.get(local);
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

/// A built-in's value: `@field`'s from its walk, the rest's by story_types.
fn builtin(context: *Context, id: u8, arguments: []const Value) Value {
    const name = core.builtins.builtins[id].name;
    // A variation's or a form's code stands in a line's pieces: no value to follow.
    if (core.builtins.builtins[id].class != .value) return .{};
    const near = for (arguments) |argument| {
        if (argument.near != none) break argument.near;
    } else none;
    if (std.mem.eql(u8, name, "@field") and arguments.len >= 1) {
        var value = field(context, arguments);
        value.near = near;
        const first = arguments[0];
        value.calls = if (first.near == none or first.calls == null) null else first.calls.? + 1;
        return value;
    }
    var types: [8]Type = undefined;
    const count = @min(arguments.len, types.len);
    for (arguments[0..count], types[0..count]) |argument, *the_type| the_type.* = argument.type;
    const result = story_types.type_of_builtin(id, types[0..count]);
    return .{ .type = result, .near = near, .calls = null };
}

/// Where a key of `@field` stands: at byte `start` of the script, or else at `reference`.
const KeyPlace = struct { reference: u32, start: ?u32 };

fn place_of_key(context: *const Context, first: Value, key: Value, place: u32) KeyPlace {
    if (key.origin != none) return .{ .reference = key.origin, .start = null };
    const calls = if (first.near == none) null else first.calls;
    return .{
        .reference = first.origin,
        .start = if (calls) |count|
            argument_start(&context.unit, context.source, first.near, count, place)
        else
            null,
    };
}

/// `@field(v, key, …)`: each key from `v` in turn, while the walk knows where it stands.
fn field(context: *Context, arguments: []const Value) Value {
    var walk = start_cursor(context, arguments[0]);
    for (arguments[1..], 1..) |key, position| {
        const place = place_of_key(context, arguments[0], key, @intCast(position));
        if (walk) |cursor| walk = key_step(context, cursor, key, place);
        note_key(context, arguments[0], key, @intCast(position), walk);
        const cursor = walk orelse continue;
        // What a key left to the run may reach, the run finds out.
        if (key.constant == .none or key.constant == .decimal) continue;
        const schema = &context.reader.documents.reads[cursor.data_file].?.schema;
        const reason = story_paths.no_value(schema, cursor.type, cursor.marker) orelse continue;
        context.report(place, cursor.name, reason, "", "", null);
        return .{};
    }
    const cursor = walk orelse return .{};
    const end: PathEnd = .{
        .data_file = cursor.data_file,
        .type = cursor.type,
        .node = cursor.node,
        .marker = cursor.marker,
    };
    // The value comes from no reference of its own: a report about it goes to the call.
    return .{ .type = context.reader.end(end), .end = end };
}

/// Tells a tool of the key at argument `place` of the `@field` call on `first`, if it is a text
/// that is found again in the source.
fn note_key(context: *Context, first: Value, key: Value, place: u32, cursor: ?Cursor) void {
    assert(place > 0);
    const keys = context.keys orelse return;
    if (key.constant != .text or first.near == none) return;
    keys.appendAssumeCapacity(.{
        .reference = first.near,
        .calls = first.calls orelse return,
        .place = place,
        .name = context.unit.strings.get(@fromBackingInt(key.constant.text)),
        .cursor = cursor,
    });
}

/// Where `@field` starts: a data value, or an item of a keyed map's enum, at its entry.
fn start_cursor(context: *const Context, value: Value) ?Cursor {
    const name = if (value.origin != none) last_name(context, value.origin) else "";
    if (value.end.data_file != none) {
        return .{
            .data_file = value.end.data_file,
            .type = value.end.type,
            .node = value.end.node,
            .marker = value.end.marker,
            .name = name,
        };
    }
    if (value.type.kind != .set or value.type.index == none) return null;
    const documents = context.reader.documents;
    const map = documents.keyed_map(value.type.index) orelse return null;
    const node = switch (value.constant) {
        .item => |item| documents.entry(
            context.tree(),
            map,
            context.tree().strings.get(context.tree().declarations[item].name),
        ) orelse no_node,
        else => no_node,
    };
    return .{ .data_file = map.data_file, .type = map.entry_type, .node = node, .name = name };
}

/// One key's step from `cursor`, or null where the walk can't follow: after the reason, for
/// a literal key the data lacks, or silently, for a key left to the run.
fn key_step(context: *Context, cursor: Cursor, key: Value, place: KeyPlace) ?Cursor {
    switch (key.constant) {
        .text => |string| {
            const name = context.unit.strings.get(@fromBackingInt(string));
            return name_step(context, cursor, name, place);
        },
        .item => |item| {
            const name = context.tree().strings.get(context.tree().declarations[item].name);
            return name_step(context, cursor, name, place);
        },
        .whole => |index| return index_step(context, cursor, index, place),
        .none, .decimal => {},
    }
    if (key.type.kind == .set and key.type.index != none) {
        const name = if (key.origin != none) last_name(context, key.origin) else cursor.name;
        return enum_step(context, cursor, key.type.index, name);
    }
    return any_step(context, cursor, key);
}

/// A step by a key that only the run knows: an entry of a map, an element of an array, or a
/// field of a struct whose fields share a type.
fn any_step(context: *const Context, cursor: Cursor, key: Value) ?Cursor {
    const schema = &context.reader.documents.reads[cursor.data_file].?.schema;
    const expected = schema.types[cursor.type];
    const child = switch (expected.tag) {
        .map => expected.child,
        // A list of items is a set, which has no elements to step to.
        .slice => if (cursor.marker.kind == .item) return null else expected.child,
        .named => shared: {
            if (schema.declarations[expected.child].kind == .@"union") return null;
            const members = schema.members_of(expected.child);
            if (members.len == 0) return null;
            const first = members[0].type;
            // A scalar's marker may differ, or an item's enum.
            if (schema.types[first].tag != .named) return null;
            for (members[1..]) |member| {
                if (!same_type(schema, first, member.type)) return null;
            }
            break :shared first;
        },
        .any, .bytes, .int, .float, .bool => return null,
    };
    const name = if (key.origin != none) last_name(context, key.origin) else cursor.name;
    return .{ .data_file = cursor.data_file, .type = child, .node = no_node, .name = name };
}

/// A step by a name the script spells: a struct's field or a shipped map's entry.
fn name_step(context: *Context, cursor: Cursor, name: []const u8, place: KeyPlace) ?Cursor {
    const read = &context.reader.documents.reads[cursor.data_file].?;
    const schema = &read.schema;
    const expected = schema.types[cursor.type];
    switch (expected.tag) {
        .named => {
            if (schema.declarations[expected.child].kind == .@"union") return null;
            const type_name = schema.declaration_name(expected.child);
            const member = schema.find_member(expected.child, name) orelse {
                const nearest = story_paths.nearest_field(schema, expected.child, name);
                context.report(place, name, " is not a field of ", type_name, "", &nearest);
                return null;
            };
            return .{
                .data_file = cursor.data_file,
                .type = schema.members[member].type,
                .node = story_paths.member_value(read, cursor.node, member),
                .marker = schema.members[member].marker,
                .member = member,
                .name = name,
            };
        },
        .map => {
            const node = story_paths.entry_value(&read.document, cursor.node, name);
            if (cursor.node != no_node and node == no_node) {
                const nearest = story_paths.nearest_entry(&read.document, cursor.node, name);
                context.report(place, cursor.name, " has no entry ", name, "", &nearest);
                return null;
            }
            return .{
                .data_file = cursor.data_file,
                .type = expected.child,
                .node = node,
                .name = name,
            };
        },
        .slice => {
            // A list of items is a set, which has an entry only where it holds one item.
            if (cursor.marker.kind == .item) return null;
            const tail = " is an array: '@field' reads its elements by number";
            context.report(place, cursor.name, tail, "", "", null);
            return null;
        },
        .any => return null,
        .bytes, .int, .float, .bool => {
            context.report(place, cursor.name, " has no fields, so no ", name, "", null);
            return null;
        },
    }
}

/// A step by a whole number: an array's element.
fn index_step(context: *Context, cursor: Cursor, index: i32, place: KeyPlace) ?Cursor {
    const read = &context.reader.documents.reads[cursor.data_file].?;
    const expected = read.schema.types[cursor.type];
    if (expected.tag != .slice or cursor.marker.kind == .item) {
        const tail = " isn't an array: '@field' reads its fields and entries by name";
        context.report(place, cursor.name, tail, "", "", null);
        return null;
    }
    var node: u32 = no_node;
    if (cursor.node != no_node) {
        const array = read.document.node(cursor.node);
        if (array.tag != .array) return .{
            .data_file = cursor.data_file,
            .type = expected.child,
            .node = no_node,
            .name = cursor.name,
        };
        if (index < 0 or index >= array.child_count) {
            var buffer: [64]u8 = undefined;
            const tail = std.fmt.bufPrint(&buffer, " has {d} elements, none at {d}", .{
                array.child_count,
                index,
            }) catch unreachable;
            context.report(place, cursor.name, tail, "", "", null);
            return null;
        }
        node = array.first_child;
        for (0..@as(u32, @intCast(index))) |_| node = read.document.node(node).next_sibling;
    } else if (index < 0) {
        const tail = " has no element at a negative number";
        context.report(place, cursor.name, tail, "", "", null);
        return null;
    }
    return .{
        .data_file = cursor.data_file,
        .type = expected.child,
        .node = node,
        .name = cursor.name,
    };
}

/// A step by a key whose type is the enum at `enum_index`: proven to find an entry when a
/// struct has a field for every item, or a map is the enum's keyed map or its shipped keys
/// are every item. A map's entries share a type, so the walk goes on either way; a struct's
/// fields go on when the items' fields share one.
fn enum_step(context: *Context, cursor: Cursor, enum_index: u32, key_name: []const u8) ?Cursor {
    const tree = context.tree();
    const read = &context.reader.documents.reads[cursor.data_file].?;
    const schema = &read.schema;
    const expected = schema.types[cursor.type];
    var shared: u32 = none;
    assert(tree.declarations[enum_index].kind == .@"enum");
    for (tree.declarations) |declaration| {
        if (declaration.kind != .item or declaration.scope != enum_index) continue;
        const name = tree.strings.get(declaration.name);
        switch (expected.tag) {
            .named => {
                if (schema.declarations[expected.child].kind == .@"union") return null;
                // A field the struct lacks for an item: left to the run.
                const member = schema.find_member(expected.child, name) orelse return null;
                const member_type = schema.members[member].type;
                if (shared != none and !same_type(schema, shared, member_type)) return null;
                shared = member_type;
            },
            .map => shared = expected.child,
            else => return null,
        }
    }
    if (shared == none) return null;
    return .{ .data_file = cursor.data_file, .type = shared, .node = no_node, .name = key_name };
}

/// Whether two of a schema's types are the same: a scalar, or one declaration, by name. A
/// schema writes each field's type apart, so two `int` fields have two types.
fn same_type(schema: *const kreate_data.schema.Schema, first: u32, second: u32) bool {
    assert(first < schema.types.len and second < schema.types.len);
    if (first == second) return true;
    const first_type = schema.types[first];
    const second_type = schema.types[second];
    if (first_type.tag != second_type.tag) return false;
    if (first_type.optional != second_type.optional) return false;
    return switch (first_type.tag) {
        .bytes, .int, .float, .bool => true,
        .named => first_type.child == second_type.child,
        // An `any`'s marker is its field's: the walk stops there.
        .any, .map, .slice => false,
    };
}
