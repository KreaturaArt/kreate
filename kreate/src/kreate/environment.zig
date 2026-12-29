//! The evaluator's environment over a story in play (runtime/evaluate.zig): what a
//! condition, a title, a text line or a setting reads. It adds the state to what a starting
//! value reads (compiler's story_starting.zig): variables, histories (spec §6.5), the run's
//! built-ins (§7) and extern functions through the host (§4.4.7). Nothing it does changes
//! the state but a roll of its stream, which a trial run gives a copy of (§8.7.3).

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
const Target = core.code.Target;
const Story = story_module.Story;
const none = state_module.none;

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

    pub fn code(environment: *const Environment) evaluate.Code {
        return environment.story.starting.code();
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
                const path = story.linked.paths[target.index];
                switch (path.start.kind) {
                    .variable => {
                        const base = try environment.variable_value(path.start.index, heap);
                        return .{ .value = try story.starting.fields(operand, base, heap) };
                    },
                    .function => {
                        const function = path.start.index;
                        if (!story.functions_bound[function]) {
                            return .{ .call_fields = environment.callable_of(function) };
                        }
                        const start: Target = .{ .kind = .function, .index = function };
                        const base = try environment.call_extern(@bitCast(start), &.{}, heap) orelse
                            return .{ .call_fields = environment.callable_of(function) };
                        return .{ .value = try story.starting.fields(operand, base, heap) };
                    },
                    else => return story.starting.load(operand, heap),
                }
            },
            // A bound extern function without inputs, read as a value, is the host's.
            .function => if (story.functions_bound[target.index]) {
                const given = try environment.call_extern(operand, &.{}, heap) orelse
                    return story.starting.load(operand, heap);
                return .{ .value = given };
            } else {
                return story.starting.load(operand, heap);
            },
            .parameter, .item, .@"enum" => return story.starting.load(operand, heap),
            .routine, .character, .actor, .folder, .data_file, .event => unreachable,
        }
    }

    /// A variable's value, its text or set copied onto the evaluator's heap.
    fn variable_value(environment: *const Environment, variable: u32, heap: *Heap) Error!Value {
        const state = &environment.story.state;
        if (!state.held[variable]) return error.NotVisited;
        const value = state.values[variable];
        switch (value) {
            .text => {
                const held = state.words_heap();
                return heap.add_text(held.text_bytes(value.text));
            },
            .set => |set| {
                const start = try heap.take(set.words);
                @memcpy(heap.words[start..][0..set.words], state.words[set.start..][0..set.words]);
                return .{ .set = .{ .start = start, .words = set.words } };
            },
            else => return value,
        }
    }

    pub fn fields(
        environment: *const Environment,
        operand: u32,
        base: Value,
        heap: *Heap,
    ) Error!Value {
        return environment.story.starting.fields(operand, base, heap);
    }

    /// A function's code: an extern one's fallback unless the host binds it.
    pub fn callable(environment: *const Environment, operand: u32) ?evaluate.Callable {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function);
        if (environment.story.functions_bound[target.index]) return null;
        return environment.callable_of(target.index);
    }

    fn callable_of(environment: *const Environment, function: u32) evaluate.Callable {
        return environment.story.starting.callable_of(function);
    }

    pub fn arguments(environment: *const Environment, operand: u32) u32 {
        return environment.story.starting.arguments(operand);
    }

    pub fn check_arguments(
        environment: *const Environment,
        operand: u32,
        given: []const Value,
        heap: *const Heap,
    ) Error!void {
        return environment.story.starting.check_arguments(operand, given, heap);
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
        const call = story.host.call_function.?;
        const result = try call(story.host.context, target.index, arguments_given, heap) orelse
            return null;
        const kind = story.linked.function_kinds[target.index];
        if (result == .reference) return error.TypeMismatch;
        if (kind != .unknown and kind != state_module.kind_of(result)) {
            return error.TypeMismatch;
        }
        return result;
    }

    /// A bound extern function's fallback, for a call its host declined.
    pub fn fallback(environment: *const Environment, operand: u32) evaluate.Callable {
        const target: Target = @bitCast(operand);
        assert(target.kind == .function and environment.story.functions_bound[target.index]);
        return environment.callable_of(target.index);
    }

    pub fn arm(environment: *const Environment, index: u32) evaluate.Arm {
        return environment.story.starting.arm(index);
    }

    pub fn pieces(environment: *const Environment, message: u32) evaluate.Range {
        return environment.story.starting.pieces(message);
    }

    pub fn piece(environment: *const Environment, index: u32) evaluate.Piece {
        return environment.story.starting.piece(index);
    }

    pub fn enums(environment: *const Environment) *const values.Enums {
        return environment.story.starting.enums();
    }

    pub fn format(environment: *const Environment) operators.Format {
        return environment.story.starting.format();
    }

    pub fn plural_choice(environment: *const Environment, number: Value) Error!u32 {
        return environment.story.starting.plural_choice(number);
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
            return environment.story.starting.builtin(id, given, heap);
        const state = &environment.story.state;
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
                const history: History = switch (which) {
                    .@"@times" => .times,
                    .@"@this_visit" => .this_visit,
                    else => .picks_since,
                };
                return .{ .whole = try environment.history_of(history, target) };
            },
        };
    }

    const History = enum { times, this_visit, picks_since };

    /// `@times`, `@this_visit` or `@picks_since` of a cue, an option or an area (§6.5.2–4).
    fn history_of(environment: *const Environment, history: History, target: Target) Error!i32 {
        const times = history == .times;
        const this_visit = history == .this_visit;
        const story = environment.story;
        const state = &story.state;
        const Counts = struct {
            count: u32,
            last_pick: u32,
            visit: u32,
            visit_count: u32,
            area: u32,
        };
        const counts: Counts = switch (target.kind) {
            .cue => counts: {
                const cue = state.cues[target.index];
                break :counts .{
                    .count = cue.count,
                    .last_pick = cue.last_pick,
                    .visit = cue.visit,
                    .visit_count = cue.visit_count,
                    .area = story.places.cue_areas[target.index],
                };
            },
            .option => counts: {
                const option = state.options[target.index];
                break :counts .{
                    .count = option.count,
                    .last_pick = option.last_pick,
                    .visit = option.visit,
                    .visit_count = option.visit_count,
                    .area = story.places.option_areas[target.index],
                };
            },
            .area => {
                const area = state.areas[target.index];
                // `@this_visit` of an area is a link error (§6.5.3).
                if (this_visit) return error.TypeMismatch;
                if (times) return @intCast(area.visits);
                if (area.visit_pick == none) return -1;
                return @intCast(state.pick - area.visit_pick);
            },
            else => return error.TypeMismatch,
        };
        if (times) return @intCast(counts.count);
        if (this_visit) {
            if (counts.area == none or counts.visit == 0) return 0;
            const current = state.areas[counts.area].visits;
            return if (counts.visit == current) @intCast(counts.visit_count) else 0;
        }
        if (counts.last_pick == none) return -1;
        return @intCast(state.pick - counts.last_pick);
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
