//! The evaluator: works out expression code (spec §6) on a stack of values, with an explicit
//! stack of frames instead of recursion: a range of code, a function's value or table, and a
//! text line whose slots are worked out before it is put together (§9).
//!
//! It is bounded by a step limit, `limits.function_depth_max` calls deep, and the caller's
//! stack and heap. What the code names it asks of an environment, `Env`, which the linker's
//! tests and the runtime each provide:
//!
//! - `code() Code`: the linked story's code, whose operands name targets
//!   (`core.code.Target`);
//! - `text(string) []const u8`: a text literal;
//! - `load(target, heap) Error!Load`: what a target read as a value gives;
//! - `fields(target, base, heap) Error!Value`: a parameter's path past its name;
//! - `callable(target) ?Callable`: a function a call names, or null for an extern one, which
//!   takes `arguments(target)` values and which `call_extern(target, arguments, heap)
//!   Error!?Value` works out, or declines with null: then `fallback(target) Callable`, its
//!   fallback, runs;
//! - `check_arguments(target, arguments, heap) Error!void`: refuses a call with an argument
//!   that isn't of its parameter's type;
//! - `arm(index) Arm`: a table's arm;
//! - `pieces(message, language) Range` and `piece(index, language) Piece`: a text line, the
//!   source's for null, or its translation;
//! - `translation(message) ?Language`: the language a text line is translated to, or null;
//! - `builtin(id, arguments, heap) Error!Value`: the built-ins that read the run or data;
//! - `plural_choice(n, language) Error!u32`: the choice of `{@plural(n): …}` in a line of that
//!   language, null for the source's;
//! - `enums() *const Enums` and `format(language) Format`.
//!
//! With `is_printing`, what an expression gives is to be printed in a line of another language
//! than the source's: a text line on the way to it gives its text and its translation
//! (`values.Text`). A condition decides by the texts alone.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const values = @import("values.zig");
const operators = @import("operators.zig");

const Opcode = core.code.Opcode;
const BuiltinCall = core.code.BuiltinCall;
const Value = values.Value;
const Heap = values.Heap;
const Language = core.Language;

pub const Error = values.Error || error{
    /// Over the step limit (§4.2.3, §13.3.10).
    StepLimit,
    /// Calls nested deeper than `limits.function_depth_max` (§13.1).
    DepthLimit,
    /// More values than the stack holds (§13.3.4).
    StackFull,
    /// A preview of an option reached what isn't known before the pick (§11.1.12): the preview
    /// takes it back, so no host sees it.
    PreviewStopped,
    /// `@random` or `@random_item` in an expression that a tool asks (§11.4.6), which moves no
    /// stream.
    DrawRefused,
};

pub const Range = struct { start: u32, count: u32 };

pub const Code = struct {
    opcodes: []const u8,
    operands: []const u32,
};

/// A function: its parameters, and its value's code or its table's arms.
pub const Callable = struct {
    parameters: u32,
    table: bool,
    value: Range,
    /// For a table: its arms, by `Env.arm`.
    arms: Range,
};

/// `if C: value`; an `else:` arm has no condition.
pub const Arm = struct { condition: Range, value: Range };

pub const Load = union(enum) {
    value: Value,
    /// The calling function's parameter at this place, and whether the path goes on past it.
    parameter: struct { place: u32, fields: bool },
    /// A function without inputs, read as a value.
    call: Callable,
    /// A function without inputs whose value a path steps into: its value, then
    /// `Env.fields` of the load's operand on it.
    call_fields: Callable,
};

pub const Piece = struct {
    kind: Kind,
    text: []const u8 = "",
    code: Range = .{ .start = 0, .count = 0 },
    builtin: BuiltinCall = .{ .builtin = 0, .arguments = 0 },

    pub const Kind = enum { text, value, form_if, form_builtin, broken, separator, close, glue };
};

/// A frame of the evaluation: what it works out, and where it stands.
const Frame = struct {
    kind: enum { code, function, message },
    /// A code frame's instructions: the next one at `at`, up to `end`.
    at: u32 = 0,
    end: u32 = 0,
    /// The frame's first value on the stack: a function's first argument, a message's first
    /// slot.
    base: u32 = 0,
    /// The innermost function frame, whose parameters a load reads, or `none`.
    function: u32,
    callable: Callable = undefined,
    /// For a function frame: the operand whose `Env.fields` its result goes through, or
    /// `none`.
    fields: u32 = none,
    /// A table's next arm, and whether its condition was just worked out; a message's
    /// next piece.
    next: u32 = 0,
    condition_done: bool = false,
    message: u32 = 0,
    /// For a message: the language of the translation it puts together, or null for the
    /// source's text.
    language: ?Language = null,
    /// Whether what it gives is to be printed in another language than the source's.
    is_printed: bool = false,
};

const none = std.math.maxInt(u32);
const frames_max = limits.function_depth_max * 8;

pub fn Evaluator(comptime Env: type) type {
    return struct {
        const Self = @This();

        env: *Env,
        heap: *Heap,
        stack: []Value,
        /// The heap's top after each value was pushed: what popping down to it frees.
        ends: []u32,
        count: u32 = 0,
        frames: [frames_max]Frame = undefined,
        frames_count: u32 = 0,
        depth: u32 = 0,
        steps: u32 = 0,
        steps_max: u32,
        /// The heap's top when a run began: the words below it are kept, such as a routine's
        /// arguments, which `parameters` holds.
        heap_floor: u32 = 0,
        /// The parameters code outside any function reads: a routine's arguments (§4.5).
        parameters: []const Value = &.{},
        /// Whether what it works out is printed in a line of another language than the
        /// source's.
        is_printing: bool = false,

        pub fn init(env: *Env, heap: *Heap, stack: []Value, ends: []u32, steps_max: u32) Self {
            assert(stack.len == ends.len and stack.len >= 1);
            return .{
                .env = env,
                .heap = heap,
                .stack = stack,
                .ends = ends,
                .steps_max = steps_max,
            };
        }

        /// Works out the expression code `range`: its value, whose heap words
        /// start at the heap's top when it began.
        pub fn run(self: *Self, range: Range) Error!Value {
            const result = try self.run_values(range);
            // An expression's code leaves one value.
            assert(result.len == 1);
            return result[0];
        }

        /// Works out the code `range` of any number of expressions, one after the other, as
        /// a use's arguments are: their values, in the evaluator's stack until its next run,
        /// whose heap words start at the heap's top when it began.
        pub fn run_values(self: *Self, range: Range) Error![]const Value {
            self.heap_floor = self.heap.top;
            self.count = 0;
            self.frames_count = 0;
            self.depth = 0;
            self.steps = 0;
            try self.push_frame(.{
                .kind = .code,
                .at = range.start,
                .end = range.start + range.count,
                .function = none,
                .is_printed = self.is_printing,
            });
            while (self.frames_count > 0) {
                const frame = &self.frames[self.frames_count - 1];
                switch (frame.kind) {
                    .code => try self.step_code(frame),
                    .function => try self.step_function(frame),
                    .message => try self.step_message(frame),
                }
            }
            return self.stack[0..self.count];
        }

        fn push_frame(self: *Self, frame: Frame) Error!void {
            if (self.frames_count == self.frames.len) return error.DepthLimit;
            self.frames[self.frames_count] = frame;
            self.frames_count += 1;
        }

        fn pop_frame(self: *Self) void {
            assert(self.frames_count > 0);
            self.frames_count -= 1;
            if (self.frames[self.frames_count].kind == .function) self.depth -= 1;
        }

        fn push(self: *Self, value: Value) Error!void {
            if (self.count == self.stack.len) return error.StackFull;
            self.stack[self.count] = value;
            self.ends[self.count] = @max(self.heap.top, self.floor(self.count));
            self.count += 1;
        }

        /// The heap's top when the stack held `count` values.
        fn floor(self: *const Self, count: u32) u32 {
            assert(count <= self.count);
            return if (count == 0) self.heap_floor else self.ends[count - 1];
        }

        /// Pops down to `keep` values, then pushes `result`, its words moved down to where the
        /// popped values' began.
        fn replace(self: *Self, keep: u32, result: Value) Error!void {
            assert(keep <= self.count);
            const to = self.floor(keep);
            self.count = keep;
            const moved = switch (result) {
                .text, .set => moved: {
                    const from = switch (result) {
                        .text => |text| text.start,
                        .set => |set| set.start,
                        else => unreachable,
                    };
                    // A copy of a value below `keep` keeps its words where they are.
                    if (from < to) {
                        self.heap.top = to;
                        break :moved result;
                    }
                    const words = result.heap_end(from) - from;
                    self.heap.move_down(from, to, words);
                    break :moved result.relocate(from, to);
                },
                else => moved: {
                    self.heap.top = to;
                    break :moved result;
                },
            };
            try self.push(moved);
        }

        /// Pops the top value, and frees its words.
        fn pop(self: *Self) void {
            assert(self.count > 0);
            self.count -= 1;
            self.heap.top = self.floor(self.count);
        }

        fn top(self: *const Self, back: u32) Value {
            assert(back < self.count);
            return self.stack[self.count - 1 - back];
        }

        /// Outside of a line that is put together, a value prints as in the source language:
        /// in a text joined with `+`, which a variable may hold.
        fn operator_context(self: *const Self) operators.Context {
            return self.line_context(null);
        }

        fn line_context(self: *const Self, language: ?Language) operators.Context {
            const format = self.env.format(language);
            return .{ .heap = self.heap, .enums = self.env.enums(), .format = format };
        }

        fn step_code(self: *Self, frame: *Frame) Error!void {
            if (frame.at == frame.end) {
                self.pop_frame();
                return;
            }
            if (self.steps == self.steps_max) return error.StepLimit;
            self.steps += 1;
            const code = self.env.code();
            const opcode: Opcode = @fromBackingInt(@intCast(code.opcodes[frame.at]));
            const operand = code.operands[frame.at];
            frame.at += 1;
            try self.execute(frame, opcode, operand);
        }

        fn execute(self: *Self, frame: *Frame, opcode: Opcode, operand: u32) Error!void {
            switch (opcode) {
                .integer => try self.push(.{ .whole = @bitCast(operand) }),
                .decimal => try self.push(.{ .decimal = @bitCast(operand) }),
                .text => {
                    const start = self.count;
                    const text = try self.heap.add_text(self.env.text(operand));
                    try self.replace(start, text);
                },
                .true => try self.push(.{ .truth = true }),
                .false => try self.push(.{ .truth = false }),
                .set => try self.make_set(operand),
                .message => try self.push_message(frame, operand),
                .load => try self.load(frame, operand),
                .reference => try self.push(.{ .reference = .{ .target = operand } }),
                .call => try self.call(frame, operand),
                .builtin => try self.builtin(@bitCast(operand)),
                .negate => try self.replace(self.count - 1, try operators.negate(self.top(0))),
                .not => try self.replace(self.count - 1, try operators.not(self.top(0))),
                .jump_if_false_or_pop, .jump_if_true_or_pop => {
                    const truth = try operators.truth_of(self.top(0));
                    if (truth == (opcode == .jump_if_true_or_pop)) {
                        frame.at = operand;
                    } else {
                        self.pop();
                    }
                },
                .jump => frame.at = operand,
                .jump_if_false => {
                    const truth = try operators.truth_of(self.top(0));
                    self.pop();
                    if (!truth) frame.at = operand;
                },
                // Rows stand in no expression.
                .say, .tag, .store, .run, .run_builtin, .setting, .go, .finish, .ask, .vary => {
                    unreachable;
                },
                else => try self.binary(opcode),
            }
            assert(frame.at <= frame.end);
        }

        fn binary(self: *Self, opcode: Opcode) Error!void {
            const operator: operators.Binary = switch (opcode) {
                inline .multiply,
                .divide,
                .add,
                .subtract,
                .equal,
                .not_equal,
                .less,
                .less_equal,
                .greater,
                .greater_equal,
                .has,
                .lacks,
                => |tag| @field(operators.Binary, @tagName(tag)),
                else => unreachable,
            };
            const context = self.operator_context();
            const result = try operators.binary(context, operator, self.top(1), self.top(0));
            try self.replace(self.count - 2, result);
        }

        /// `[a, b]`: the union of its items' sets.
        fn make_set(self: *Self, items: u32) Error!void {
            assert(items <= self.count);
            const base = self.count - items;
            var result = values.empty_set(self.heap);
            for (self.stack[base..self.count]) |item| {
                if (item != .set) return error.TypeMismatch;
                result = try operators.binary(self.operator_context(), .add, result, item);
            }
            try self.replace(base, result);
        }

        fn load(self: *Self, frame: *const Frame, reference: u32) Error!void {
            const loaded = try self.env.load(reference, self.heap);
            switch (loaded) {
                .value => |value| try self.push(value),
                .parameter => |parameter| {
                    // A parameter is its function's, or outside any, its routine's.
                    const value = if (frame.function == none) value: {
                        assert(parameter.place < self.parameters.len);
                        break :value try self.env.printed(self.parameters[parameter.place]);
                    } else value: {
                        const function = self.frames[frame.function];
                        assert(parameter.place < function.callable.parameters);
                        break :value self.stack[function.base + parameter.place];
                    };
                    if (!parameter.fields) return self.push(value);
                    const start = self.count;
                    const field = try self.env.fields(reference, value, self.heap);
                    try self.replace(start, field);
                },
                .call => |callable| try self.enter(frame, callable, 0),
                .call_fields => |callable| {
                    try self.enter(frame, callable, 0);
                    self.frames[self.frames_count - 1].fields = reference;
                },
            }
        }

        fn call(self: *Self, frame: *const Frame, reference: u32) Error!void {
            const arguments_count = self.env.arguments(reference);
            assert(arguments_count <= self.count);
            const passed = self.stack[self.count - arguments_count .. self.count];
            try self.env.check_arguments(reference, passed, self.heap);
            const callable = self.env.callable(reference) orelse {
                for (passed) |*value| value.* = try self.env.unprinted(value.*);
                if (try self.env.call_extern(reference, passed, self.heap)) |result| {
                    return self.replace(self.count - arguments_count, result);
                }
                for (passed) |*value| value.* = try self.env.printed(value.*);
                const fallback = self.env.fallback(reference);
                assert(fallback.parameters == arguments_count);
                return self.enter(frame, fallback, arguments_count);
            };
            try self.enter(frame, callable, callable.parameters);
        }

        /// Calls `callable` for `frame` with the `arguments` values on top of the stack.
        fn enter(
            self: *Self,
            frame: *const Frame,
            callable: Callable,
            arguments: u32,
        ) Error!void {
            assert(arguments == callable.parameters and arguments <= self.count);
            if (self.depth == limits.function_depth_max) return error.DepthLimit;
            self.depth += 1;
            try self.push_frame(.{
                .kind = .function,
                .base = self.count - arguments,
                .function = none,
                .callable = callable,
                .is_printed = frame.is_printed,
            });
        }

        /// A function's value, or its table's arms in turn; then its result in place of its
        /// arguments.
        fn step_function(self: *Self, frame: *Frame) Error!void {
            const index = self.frames_count - 1;
            const callable = frame.callable;
            const results = self.count - frame.base - callable.parameters;
            if (results == 1 and !frame.condition_done) {
                const result = self.top(0);
                const base = frame.base;
                const fields = frame.fields;
                self.pop_frame();
                if (fields == none) return self.replace(base, result);
                const field = try self.env.fields(fields, result, self.heap);
                return self.replace(base, field);
            }
            if (!callable.table) {
                assert(results == 0);
                return self.push_code(callable.value, index, frame.is_printed);
            }
            if (frame.condition_done) {
                frame.condition_done = false;
                const truth = try operators.truth_of(self.top(0));
                self.pop();
                const arm = self.env.arm(callable.arms.start + frame.next - 1);
                if (truth) return self.push_code(arm.value, index, frame.is_printed);
            }
            // The last arm is `else:`, so an arm is always taken.
            assert(frame.next < callable.arms.count);
            const arm = self.env.arm(callable.arms.start + frame.next);
            frame.next += 1;
            if (arm.condition.count == 0) {
                return self.push_code(arm.value, index, frame.is_printed);
            }
            frame.condition_done = true;
            try self.push_code(arm.condition, index, false);
        }

        fn push_code(self: *Self, range: Range, function: u32, is_printed: bool) Error!void {
            try self.push_frame(.{
                .kind = .code,
                .at = range.start,
                .end = range.start + range.count,
                .function = function,
                .is_printed = is_printed,
            });
        }

        fn push_message(self: *Self, frame: *const Frame, message: u32) Error!void {
            try self.push_frame(.{
                .kind = .message,
                .base = self.count,
                .function = frame.function,
                .message = message,
                .is_printed = frame.is_printed,
            });
        }

        /// Each slot of a text line in turn; then the line, put together. A printed line that
        /// has a translation then does it again with that one.
        fn step_message(self: *Self, frame: *Frame) Error!void {
            const pieces = self.env.pieces(frame.message, frame.language);
            while (frame.next < pieces.count) {
                const piece = self.env.piece(pieces.start + frame.next, frame.language);
                frame.next += 1;
                if (piece.code.count > 0) {
                    // The source's text prints the source's texts.
                    const is_printed = frame.language != null and piece.kind == .value;
                    return self.push_code(piece.code, frame.function, is_printed);
                }
            }
            const done = frame.*;
            self.pop_frame();
            const text = try self.compose(pieces, done.base, done.language);
            try self.replace(done.base, text);
            if (done.language != null) return self.join_translation();
            if (!done.is_printed) return;
            const language = self.env.translation(done.message) orelse return;
            try self.push_frame(.{
                .kind = .message,
                .base = self.count,
                .function = done.function,
                .message = done.message,
                .language = language,
                .is_printed = true,
            });
        }

        /// The top value, a line's translation, joined to the one below, its text.
        fn join_translation(self: *Self) Error!void {
            assert(self.count >= 2);
            const joined = self.heap.with_translation(self.top(1).text, self.top(0).text);
            self.count -= 2;
            try self.push(joined);
        }

        /// The text of a line, from its pieces and its slots' values at `base` of the stack:
        /// a form prints only its chosen choice, as forms nest (§6.2).
        fn compose(self: *Self, pieces: Range, base: u32, language: ?Language) Error!Value {
            var buffer: [limits.text_value_bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            const Form = struct { chosen: u32, choice: u32 };
            var forms: [limits.inline_nesting_max + 1]Form = undefined;
            var forms_count: u32 = 0;
            var slot = base;
            for (0..pieces.count) |offset| {
                const piece = self.env.piece(pieces.start + @as(u32, @intCast(offset)), language);
                var printing = true;
                for (forms[0..forms_count]) |form| {
                    printing = printing and form.chosen == form.choice;
                }
                switch (piece.kind) {
                    .text => if (printing) {
                        writer.writeAll(piece.text) catch return error.TextTooLong;
                    },
                    .value => {
                        if (printing) {
                            const context = self.line_context(language);
                            try operators.write_value(context, &writer, self.stack[slot]);
                        }
                        slot += 1;
                        // A value's `}` closes it as a form's does: it prints its one choice.
                        assert(forms_count < forms.len);
                        forms[forms_count] = .{ .chosen = 0, .choice = 0 };
                        forms_count += 1;
                    },
                    .form_if, .form_builtin => {
                        const slots = self.stack[slot..self.count];
                        const chosen = try self.choose(piece, slots, language);
                        slot += if (piece.kind == .form_if) 1 else piece.builtin.arguments;
                        assert(forms_count < forms.len);
                        forms[forms_count] = .{ .chosen = chosen, .choice = 0 };
                        forms_count += 1;
                    },
                    .separator => forms[forms_count - 1].choice += 1,
                    .close => forms_count -= 1,
                    .broken, .glue => {},
                }
            }
            assert(slot == self.count and forms_count == 0);
            return self.heap.add_text(writer.buffered());
        }

        /// Which choice of a form prints: `{if c: a / b}` by its condition, `@plural` by its
        /// number, and the first of `@em` and `@style`, which only mark text.
        fn choose(
            self: *Self,
            piece: Piece,
            slots: []const Value,
            language: ?Language,
        ) Error!u32 {
            if (piece.kind == .form_if) return if (try operators.truth_of(slots[0])) 0 else 1;
            const name = core.builtins.builtins[piece.builtin.builtin].name;
            if (std.mem.eql(u8, name, "@plural")) {
                return self.env.plural_choice(slots[0], language);
            }
            if (std.mem.eql(u8, name, "@em") or std.mem.eql(u8, name, "@style")) return 0;
            // A variation keeps state: a starting value never reaches one (§4.2.2).
            return error.TypeMismatch;
        }

        fn builtin(self: *Self, call_word: BuiltinCall) Error!void {
            assert(call_word.arguments <= self.count);
            const base = self.count - call_word.arguments;
            const arguments = self.stack[base..self.count];
            const result = try self.value_builtin(call_word.builtin, arguments) orelse
                try self.env.builtin(call_word.builtin, arguments, self.heap);
            try self.replace(base, result);
        }

        /// The built-ins that work on values alone (§7), or null for the environment's.
        fn value_builtin(self: *Self, id: u8, arguments: []const Value) Error!?Value {
            const name = core.builtins.builtins[id].name;
            const context = self.operator_context();
            const Builtin = enum {
                @"@min",
                @"@max",
                @"@mod",
                @"@int",
                @"@floor",
                @"@float",
                @"@count",
                @"@lowest",
                @"@highest",
                @"@range",
                @"@value",
                @"@item",
            };
            const which = std.meta.stringToEnum(Builtin, name) orelse return null;
            return switch (which) {
                .@"@min", .@"@max" => try min_max(which == .@"@min", arguments[0], arguments[1]),
                .@"@mod" => try modulo(arguments[0], arguments[1]),
                .@"@int" => try to_whole(arguments[0]),
                .@"@floor" => switch (arguments[0]) {
                    .decimal => |decimal| .{ .decimal = @floor(decimal) },
                    .whole => |whole| .{ .decimal = @floatFromInt(whole) },
                    else => error.TypeMismatch,
                },
                .@"@float" => switch (arguments[0]) {
                    .whole => |whole| .{ .decimal = @floatFromInt(whole) },
                    .decimal => arguments[0],
                    else => error.TypeMismatch,
                },
                .@"@count" => switch (arguments[0]) {
                    .set => |set| .{ .whole = @intCast(operators.count(context, set)) },
                    else => null,
                },
                .@"@lowest", .@"@highest" => try extreme(
                    context,
                    which == .@"@lowest",
                    arguments[0],
                ),
                .@"@range" => try range_of(context, arguments),
                .@"@value" => try value_of(context, arguments[0]),
                .@"@item" => try item_of(context, arguments[0], arguments[1]),
            };
        }
    };
}

fn min_max(min: bool, a: Value, b: Value) Error!Value {
    if (a == .whole and b == .whole) {
        return .{ .whole = if (min) @min(a.whole, b.whole) else @max(a.whole, b.whole) };
    }
    const x = number_of(a) orelse return error.TypeMismatch;
    const y = number_of(b) orelse return error.TypeMismatch;
    return .{ .decimal = if (min) @min(x, y) else @max(x, y) };
}

fn number_of(value: Value) ?f32 {
    return switch (value) {
        .whole => |whole| @floatFromInt(whole),
        .decimal => |decimal| decimal,
        else => null,
    };
}

/// `@mod(a, b)`: as Zig's `@mod`, `b` positive (§7).
fn modulo(a: Value, b: Value) Error!Value {
    if (a != .whole or b != .whole) return error.TypeMismatch;
    if (b.whole <= 0) return error.ModulusNotPositive;
    return .{ .whole = @mod(a.whole, b.whole) };
}

/// `@int(x)`: a decimal to a whole number, truncating.
fn to_whole(value: Value) Error!Value {
    switch (value) {
        .whole => return value,
        .decimal => |decimal| {
            const truncated = @trunc(decimal);
            const fits = truncated >= -2147483648.0 and truncated < 2147483648.0;
            if (!fits) return error.OutOfRange;
            return .{ .whole = @intFromFloat(truncated) };
        },
        else => return error.TypeMismatch,
    }
}

fn extreme(context: operators.Context, lowest: bool, value: Value) Error!Value {
    if (value != .set) return error.TypeMismatch;
    const found = operators.lowest_highest(context, value.set) orelse
        return values.empty_set(context.heap);
    const member = if (lowest) found.lowest else found.highest;
    return values.item(context.heap, context.enums, member.enum_index, member.place);
}

/// `@value(x)`: the value of a one-item set.
fn value_of(context: operators.Context, value: Value) Error!Value {
    if (value != .set) return error.TypeMismatch;
    if (operators.count(context, value.set) != 1) return error.NotOneItem;
    const found = operators.lowest_highest(context, value.set).?;
    return .{ .whole = found.lowest.value };
}

/// A bound of `@range`: a number, or a one-item set's value.
fn bound_of(context: operators.Context, value: Value) Error!i64 {
    return switch (value) {
        .whole => |whole| whole,
        .decimal => |decimal| @intFromFloat(
            std.math.clamp(@floor(decimal), -2147483648.0, 2147483647.0),
        ),
        .set => (try value_of(context, value)).whole,
        else => error.TypeMismatch,
    };
}

/// `@range(s, lo, hi)`: the items of `s` with values in `lo..hi`.
fn range_of(context: operators.Context, arguments: []const Value) Error!Value {
    assert(arguments.len == 3);
    if (arguments[0] != .set) return error.TypeMismatch;
    const low = try bound_of(context, arguments[1]);
    const high = try bound_of(context, arguments[2]);
    var builder: values.SetBuilder = .init(context.heap);
    var parts: values.Parts = .of(context.heap, arguments[0].set);
    while (parts.next()) |part| {
        const bitmap = try builder.part(part.enum_index, @intCast(part.bitmap.len));
        var bits = operators.Bits.of(part.bitmap);
        while (bits.next()) |place| {
            const item_value = context.enums.value_of(part.enum_index, place);
            if (item_value < low or item_value > high) continue;
            bitmap[place / 64] |= @as(u64, 1) << @intCast(place % 64);
        }
        builder.keep_if_any(bitmap);
    }
    return builder.finish();
}

/// `@item(.Enum, n)`: the item of that enum with value `n`, or `[]`. `.Enum` is its set of
/// every item, so its first part names the enum.
fn item_of(context: operators.Context, enum_set: Value, number: Value) Error!Value {
    if (enum_set != .set or number != .whole) return error.TypeMismatch;
    var parts: values.Parts = .of(context.heap, enum_set.set);
    const part = parts.next() orelse return values.empty_set(context.heap);
    const place = context.enums.place_of(part.enum_index, number.whole) orelse
        return values.empty_set(context.heap);
    return values.item(context.heap, context.enums, part.enum_index, place);
}
