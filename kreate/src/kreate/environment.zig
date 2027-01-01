//! The evaluator's environment over a story in play (runtime/evaluate.zig): what a
//! condition, a title, a text line or a setting reads. It adds the state to what a starting
//! value reads (compiler's story_starting.zig): variables, histories (spec §6.5), the run's
//! built-ins (§7) and extern functions through the host (§4.4.7). Nothing it does changes
//! the state but a roll of its stream, which a trial run gives a copy of (§8.7.3).
//!
//! What it works out is the source language's, whatever pack the story has (§10.5). Only a
//! line's translation, put together on copies of all it could change, has `printing`.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const streams = @import("streams.zig");
const host_module = @import("host.zig");
const story_module = @import("story.zig");

const values = runtime.values;
const operators = runtime.operators;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Error = evaluate.Error;
const Language = core.Language;
const StartingEnv = compiler.story_starting.Env;
const Target = core.code.Target;
pub const Story = story_module.Story;

pub const Environment = struct {
    story: *Story,
    /// The stream `@random` and `@random_item` roll: the playing area's (§8.13.1).
    stream: *u64,
    /// The options collected before the one whose title or conditions are worked out
    /// (§8.5.5).
    choice_count: u32 = 0,
    /// The heap words below this the run keeps while a row is worked out: its routines'
    /// arguments, a move's settings.
    heap_base: u32 = 0,
    /// The arguments of the routine whose row is worked out (§4.5).
    parameters: []const Value = &.{},
    /// Whether a trial run works it out (§8.7.3): a variation it reaches counts nothing.
    trial: bool = false,
    /// Whether values print raw, the same in every language, as in a tag (§9.4.3).
    raw: bool = false,
    /// Whether a tool asks an expression (§11.4.6): then a draw is refused.
    is_asked: bool = false,
    /// For a line's translation: what gives the pack's texts beside the source's.
    printing: ?*const StartingEnv = null,

    /// What a starting value reads: data, items, enums and functions.
    pub fn starting(environment: *const Environment) *const StartingEnv {
        return environment.printing orelse &environment.story.starting;
    }

    pub fn code(environment: *const Environment) evaluate.Code {
        return environment.starting().code();
    }

    pub fn text(environment: *const Environment, string: u32) []const u8 {
        return environment.story.starting.text(string);
    }

    pub fn load(environment: *const Environment, operand: u32, heap: *Heap) Error!evaluate.Load {
        const story = environment.story;
        const target: Target = @bitCast(operand);
        switch (target.kind) {
            .variable => return .{ .value = try environment.variable_value(target.index, heap) },
            .cue => return .{ .value = .{ .truth = story.state.cues[target.index].count > 0 } },
            .option => {
                const option = story.state.options[target.index];
                return .{ .value = .{ .truth = option.count > 0 } };
            },
            .area => return .{ .value = .{ .truth = story.state.areas[target.index].visits > 0 } },
            .path => {
                const path = environment.starting().linked.paths[target.index];
                switch (path.start.kind) {
                    .variable => {
                        const base = try environment.variable_value(path.start.index, heap);
                        return .{ .value = try environment.starting().fields(operand, base, heap) };
                    },
                    .function => {
                        const function = path.start.index;
                        if (!story.functions_bound[function]) {
                            return .{ .call_fields = environment.callable_of(function) };
                        }
                        const start: Target = .{ .kind = .function, .index = function };
                        const base = try environment.call_extern(@bitCast(start), &.{}, heap) orelse
                            return .{ .call_fields = environment.callable_of(function) };
                        return .{ .value = try environment.starting().fields(operand, base, heap) };
                    },
                    else => return environment.starting().load(operand, heap),
                }
            },
            // A bound extern function without inputs, read as a value, is the host's.
            .function => if (story.functions_bound[target.index]) {
                const given = try environment.call_extern(operand, &.{}, heap) orelse
                    return environment.starting().load(operand, heap);
                return .{ .value = given };
            } else {
                return environment.starting().load(operand, heap);
            },
            .parameter, .item, .@"enum" => return environment.starting().load(operand, heap),
            .routine, .character, .actor, .folder, .data_file, .event => unreachable,
        }
    }

    /// A variable's value, its text or set copied onto the evaluator's heap.
    fn variable_value(environment: *const Environment, variable: u32, heap: *Heap) Error!Value {
        const value = try environment.story.state.read(variable, heap) orelse
            return error.NotVisited;
        return environment.printed(value);
    }

    /// `value`, which the state, a routine's arguments or the host holds, as a line reads it: in
    /// a translated one, data is the language's (§10.1.7).
    pub fn printed(environment: *const Environment, value: Value) Error!Value {
        return environment.starting().printed(value);
    }

    pub fn unprinted(environment: *const Environment, value: Value) Error!Value {
        return environment.starting().unprinted(value);
    }

    pub fn fields(
        environment: *const Environment,
        operand: u32,
        base: Value,
        heap: *Heap,
    ) Error!Value {
        return environment.starting().fields(operand, base, heap);
    }

    /// A function's code: an extern one's fallback unless the host binds it.
    pub fn callable(environment: *const Environment, operand: u32) ?evaluate.Callable {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function);
        if (environment.story.functions_bound[target.index]) return null;
        return environment.callable_of(target.index);
    }

    fn callable_of(environment: *const Environment, function: u32) evaluate.Callable {
        return environment.starting().callable_of(function);
    }

    pub fn arguments(environment: *const Environment, operand: u32) u32 {
        return environment.starting().arguments(operand);
    }

    pub fn check_arguments(
        environment: *const Environment,
        operand: u32,
        given: []const Value,
        heap: *const Heap,
    ) Error!void {
        return environment.starting().check_arguments(operand, given, heap);
    }

    /// A bound extern function's value, from the host: of its fallback's type (§4.4.7.2), or
    /// null where the host gives none for these arguments, and the fallback runs.
    pub fn call_extern(
        environment: *const Environment,
        operand: u32,
        arguments_given: []const Value,
        heap: *Heap,
    ) Error!?Value {
        const story = environment.story;
        const target: Target = @bitCast(operand);
        assert(target.kind == .function and story.functions_bound[target.index]);
        // A call noted before it may change what the host gives (§11.1.12).
        if (story.run.preview) |work| {
            if (work.calls_count > 0) return work.stop(.reads_after_call);
        }
        const call = story.host.call_function.?;
        const result = try call(story.host.context, target.index, arguments_given, heap) orelse
            return null;
        const kind = story.linked.function_kinds[target.index];
        if (result == .reference) return error.TypeMismatch;
        if (kind != .unknown and kind != state_module.kind_of(result)) {
            return error.TypeMismatch;
        }
        if (story.run.preview == null) story.tell(.{ .function = .{
            .function = target.index,
            .arguments = arguments_given,
            .result = result,
            .heap = heap,
        } });
        return try environment.printed(result);
    }

    /// A bound extern function's fallback, for a call its host declined.
    pub fn fallback(environment: *const Environment, operand: u32) evaluate.Callable {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function and environment.story.functions_bound[target.index]);
        return environment.callable_of(target.index);
    }

    pub fn arm(environment: *const Environment, index: u32) evaluate.Arm {
        return environment.starting().arm(index);
    }

    pub fn translation(environment: *const Environment, message: u32) ?Language {
        return environment.starting().translation(message);
    }

    pub fn pieces(
        environment: *const Environment,
        message: u32,
        language: ?Language,
    ) evaluate.Range {
        return environment.starting().pieces(message, language);
    }

    pub fn piece(
        environment: *const Environment,
        index: u32,
        language: ?Language,
    ) evaluate.Piece {
        return environment.starting().piece(index, language);
    }

    pub fn enums(environment: *const Environment) *const values.Enums {
        return environment.starting().enums();
    }

    pub fn format(environment: *const Environment, language: ?Language) operators.Format {
        // A tag that isn't translated has no other language.
        assert(!environment.raw or language == null);
        return if (environment.raw) .{} else environment.starting().format(language);
    }

    pub fn plural_choice(
        environment: *const Environment,
        number: Value,
        language: ?Language,
    ) Error!u32 {
        return environment.starting().plural_choice(number, language);
    }

    /// The run's built-ins; `@field`, `@count` of data and `@plural_of` as a starting value
    /// works them out.
    pub fn builtin(
        environment: *const Environment,
        id: u8,
        given: []const Value,
        heap: *Heap,
    ) Error!Value {
        const Run = enum {
            @"@turns",
            @"@choice_count",
            @"@random",
            @"@random_item",
            @"@times",
            @"@this_visit",
            @"@picks_since",
        };
        const name = core.builtins.builtins[id].name;
        const which = std.meta.stringToEnum(Run, name) orelse
            return environment.starting().builtin(id, given, heap);
        const state = &environment.story.state;
        if (which == .@"@random" or which == .@"@random_item") {
            if (environment.story.run.preview) |work| return work.stop(.draws);
            if (environment.is_asked) return error.DrawRefused;
        }
        return switch (which) {
            .@"@turns" => .{ .whole = @intCast(state.pick) },
            .@"@choice_count" => .{ .whole = @intCast(environment.choice_count) },
            .@"@random" => {
                if (given[0] != .whole or given[1] != .whole) return error.TypeMismatch;
                if (given[0].whole > given[1].whole) return error.EmptyRange;
                const low = given[0].whole;
                return .{ .whole = streams.roll(environment.stream, low, given[1].whole) };
            },
            .@"@random_item" => environment.random_item(given[0], heap),
            .@"@times", .@"@this_visit", .@"@picks_since" => {
                if (given[0] != .reference) return error.TypeMismatch;
                const target: Target = @bitCast(given[0].reference.target);
                const history: state_module.History = switch (which) {
                    .@"@times" => .times,
                    .@"@this_visit" => .this_visit,
                    else => .picks_since,
                };
                return .{ .whole = try state.history(history, target) };
            },
        };
    }

    /// `@random_item(s)`: a one-item subset of `s`, each item as likely, or `[]`.
    fn random_item(environment: *const Environment, set_value: Value, heap: *Heap) Error!Value {
        if (set_value != .set) return error.TypeMismatch;
        const context: operators.Context = .{ .heap = heap, .enums = environment.enums() };
        const count = operators.count(context, set_value.set);
        if (count == 0) return values.empty_set(heap);
        const chosen: u32 = @intCast(streams.roll(environment.stream, 0, @intCast(count - 1)));
        var seen: u32 = 0;
        var parts: values.Parts = .of(heap, set_value.set);
        while (parts.next()) |part| {
            var bits = operators.Bits.of(part.bitmap);
            while (bits.next()) |place| : (seen += 1) {
                if (seen == chosen) return values.item(heap, context.enums, part.enum_index, place);
            }
        }
        unreachable;
    }
};

comptime {
    _ = host_module;
}
