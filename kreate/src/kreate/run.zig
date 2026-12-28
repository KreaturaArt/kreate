//! Runs and their steps (spec §8.2–8.5, §8.10): a run starts a visit, and each step plays
//! cues until one offers a menu or the run ends.
//!
//! A cue's rows, an option's and a routine's body run on an explicit stack of frames, so a
//! use of a routine never recurses. A row is its expressions' code, then its opcode: the
//! expressions are worked out at once (`Evaluator.run_values`), then the row does what its
//! opcode says. What a row keeps across the next ones, a routine's arguments and a move's
//! settings, stays on the run's heap below the words the next row works on.
//!
//! A step ends at a menu (options.zig) or the run's end; a pick ends the step, and its rows
//! begin the next. So far `ask`, waiting uses and `@reset` come with M4.1.6 and M4.1.9.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const streams = @import("streams.zig");
const output_module = @import("output.zig");
const environment_module = @import("environment.zig");
const story_module = @import("story.zig");
const options = @import("options.zig");

const values = runtime.values;
const operators = runtime.operators;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Target = core.code.Target;
const Opcode = core.code.Opcode;
const BuiltinCall = core.code.BuiltinCall;
const Linked = compiler.story_linked.Linked;
const Carver = compiler.memory_carver.Carver;
const StartingEnv = compiler.story_starting.Env;
const Range = compiler.unit.unit_tables.Range;
const CodeRange = compiler.unit.unit_tables.CodeRange;
const Output = output_module.Output;
const Environment = environment_module.Environment;
const Story = story_module.Story;
const none = state_module.none;

pub const Error = output_module.Error || state_module.Error || error{
    /// `start` while a run is active.
    RunActive,
    /// `step` while the story idles.
    NoRun,
    /// More cues played in one step than §13.1 allows (§8.5).
    CueLimit,
    /// A setting that names no variable of the area it moves to (§5.5.1).
    NotAreaVariable,
    /// A host's path that names no variable (§11.1.4).
    UnknownPath,
    /// `pick` while no menu waits, or a second pick before the step that plays the first.
    NoMenu,
    /// `step` while a menu waits for a pick.
    PickNeeded,
    /// `pick` of a place the menu doesn't have.
    NoSuchOption,
    /// `pick` of a greyed option without a refusal: the host refuses it (§8.5.6.1).
    Refused,
    /// More picks than §13.1 allows.
    PickLimit,
    /// More options offered in one step than §13.1 allows (§8.5).
    OptionLimit,
};

/// The rows one step may run, at most: the runtime's own bound on a step, as the
/// evaluator's on an expression. A step over it fails with `StepLimit`.
pub const rows_per_step_max = 64 * 1024;

/// The picks one `step` call may take itself, at most: fallbacks taken as if picked, each
/// ending a step of §8.5 that the call goes on from. A call over it fails with `StepLimit`.
pub const fallbacks_per_call_max = 1024;

/// The evaluation steps an expression of a row may take: as a starting value's (§13.1).
const evaluation_steps_max = limits.evaluation_steps_per_starting_value_max;

/// A cue's or an option's rows, every `ask` waiting in them, and the routines they use.
const frames_max = 1 + limits.waiting_asks_max + limits.routine_depth_max;

/// `x = v` of `go a(x = v)` or of `start`: the variable's record and its value.
pub const Setting = struct { variable: u32, value: Value };

/// How a step ended.
pub const End = enum {
    /// A cue offers its menu and waits for a pick (§8.5.5).
    menu,
    /// `finish` ended the run (§8.10.1).
    finished,
    /// Nothing was left to show in the step's area (§8.10.2).
    ran_out,
};

pub const Step = struct {
    end: End,
    /// The area the step ended in.
    area: u32,
};

const FrameKind = enum { cue, option, routine };

const Frame = struct {
    kind: FrameKind,
    /// Its rows: the next at `at`, up to `end`.
    at: u32,
    end: u32,
    /// The heap's top for its rows: below it, the words of its arguments.
    heap_base: u32,
    /// A routine's arguments, in the run's `parameters`.
    parameters: Range = .empty,
};

/// What a row did.
pub const Done = enum { next, moved, finished };

/// An option of the menu: its record, its title's line in the menu's output, and whether
/// it can be picked, or is greyed (§8.5.5).
pub const Offered = struct { option: u32, title: u32, available: bool };

/// The state of a run that isn't the story's: the step's output, its frames and the cues it
/// played. A save holds none of it but the frames of a waiting `ask` or use (M4.1.11).
pub const Run = struct {
    output: Output,
    frames: [frames_max]Frame = undefined,
    frames_count: u32 = 0,
    /// The arguments of each routine frame, `parameters_max` for each depth.
    parameters: []Value,
    parameters_max: u32,
    /// A move's settings, worked out before it, at most as many as an area has variables.
    settings: []Setting,
    settings_count: u32 = 0,
    /// Whether each cue played in the step (§8.4.1.4), and how many did.
    played: []bool,
    plays: u32 = 0,
    /// The run's heap: the starting values' buffer, whose words below its top the rows keep.
    heap: Heap,
    /// The menu that waits for a pick: its options, and their titles' lines.
    offered: []Offered,
    offered_count: u32 = 0,
    menu: Output,
    waiting: bool = false,
    /// The pick the next step plays, its place in the menu, or `none`.
    picked: u32 = none,

    pub fn carve(carver: *Carver, linked: *const Linked, heap_words: []u64) Run {
        const tables = &linked.tables;
        var parameters_max: u32 = 0;
        for (tables.routines) |routine| {
            parameters_max = @max(parameters_max, routine.parameters_count);
        }
        var settings_max: u32 = 0;
        for (tables.areas) |area| settings_max = @max(settings_max, area.variables.count);
        const run: Run = .{
            .output = .carve(carver),
            .parameters = carver.take(Value, parameters_max * limits.routine_depth_max),
            .parameters_max = parameters_max,
            .settings = carver.take(Setting, settings_max),
            .played = carver.take(bool, tables.cues.len),
            .heap = .{ .words = heap_words },
            .offered = carver.take(Offered, limits.options_offered_per_step_max),
            .menu = .carve_sized(carver, Output.menu_sizes),
        };
        assert(carver.counting or run.parameters.len == parameters_max * limits.routine_depth_max);
        return run;
    }
};

/// Starts a run in `area` (§8.2.1): a visit there, with `settings`, whose texts and sets
/// have their words in `heap`.
pub fn start(story: *Story, area: u32, settings: []const Setting, heap: *const Heap) Error!void {
    const state = &story.state;
    if (state.running) return error.RunActive;
    assert(area < story.linked.tables.areas.len);
    const variables = story.linked.tables.areas[area].variables;
    for (settings) |setting| {
        const place = setting.variable -% variables.start;
        if (place >= variables.count) return error.NotAreaVariable;
    }
    const run = &story.run;
    run.frames_count = 0;
    run.settings_count = 0;
    run.heap.top = 0;
    run.waiting = false;
    run.picked = none;
    state.running = true;
    try start_visit(story, area, settings, heap);
    assert(state.area == area);
}

/// Ends the run, if one is active (§8.2.3).
pub fn stop(story: *Story) void {
    story.state.running = false;
    story.run.frames_count = 0;
    story.run.waiting = false;
    story.run.picked = none;
    assert(story.idle());
}

/// Picks the option at `place` of the menu that waits (§8.5.6): the next step plays it.
pub fn pick(story: *Story, place: u32) Error!void {
    const state = &story.state;
    const run = &story.run;
    if (!state.running) return error.NoRun;
    if (!run.waiting or run.picked != none) return error.NoMenu;
    if (place >= run.offered_count) return error.NoSuchOption;
    const offered = run.offered[place];
    const option = story.linked.tables.options[offered.option];
    if (!offered.available and !option.flags.refusal) return error.Refused;
    if (state.pick == limits.picks_per_story_max) return error.PickLimit;
    state.pick += 1;
    // A refusal leaves the option's history (§8.5.6.2).
    if (offered.available) options.count_pick(story, offered.option);
    run.picked = place;
}

/// Plays one step (§8.5): the pick, if one was taken, then cues until one offers a menu,
/// or the run ends. A pick ends a step, and its rows begin the next; a fallback taken as if
/// picked does too, so the call goes on, and always ends at a menu or the run's end.
pub fn step(story: *Story) Error!Step {
    const state = &story.state;
    const run = &story.run;
    if (!state.running) return error.NoRun;
    if (run.waiting and run.picked == none) return error.PickNeeded;
    run.output.clear();
    var pending: ?Offered = null;
    if (run.picked != none) {
        pending = run.offered[run.picked];
        run.picked = none;
        run.waiting = false;
    }
    for (0..fallbacks_per_call_max) |_| {
        @memset(run.played, false);
        run.plays = 0;
        if (pending) |offered| {
            pending = null;
            switch (try play_pick(story, offered)) {
                .finished => return end_run(story, .finished),
                // A move goes on in the new area (§8.5.2).
                .moved => {},
                .next => if (!offered.available) {
                    // The same menu waits again (§8.5.6.2).
                    run.waiting = true;
                    return .{ .end = .menu, .area = state.area };
                } else if (story.linked.tables.areas[state.area].flags.event) {
                    return end_run(story, .finished);
                },
            }
        }
        switch (try play_step(story)) {
            .ended => |ended| return ended,
            .fallback => |option| pending = .{ .option = option, .title = none, .available = true },
        }
    }
    return error.StepLimit;
}

fn end_run(story: *Story, end: End) Step {
    assert(end != .menu);
    stop(story);
    return .{ .end = end, .area = story.state.area };
}

const Played = union(enum) {
    ended: Step,
    /// A fallback taken as if picked: its record.
    fallback: u32,
};

/// Plays cues from step 1 of §8.5 until a menu waits, the run ends, or a fallback is taken
/// as if picked, which ends the step.
fn play_step(story: *Story) Error!Played {
    const state = &story.state;
    const run = &story.run;
    for (0..limits.cues_played_per_step_max + 1) |_| {
        const cue = try find_cue(story) orelse return .{ .ended = end_run(story, .ran_out) };
        if (run.plays == limits.cues_played_per_step_max) return error.CueLimit;
        run.plays += 1;
        switch (try play_cue(story, cue)) {
            .finished => return .{ .ended = end_run(story, .finished) },
            .moved => continue,
            .next => {},
        }
        const offers = story.linked.tables.cues[cue].offers;
        const fallback = try options.collect(story, offers);
        if (run.offered_count > 0) {
            run.waiting = true;
            return .{ .ended = .{ .end = .menu, .area = state.area } };
        }
        // With nothing collected, the cue was a passage (§8.5.3).
        if (fallback == none) continue;
        if (state.pick == limits.picks_per_story_max) return error.PickLimit;
        state.pick += 1;
        options.count_pick(story, fallback);
        return .{ .fallback = fallback };
    }
    unreachable;
}

/// A pick's rows (§8.5.6): a greyed option's refusal, or a `say` option's title, then the
/// option's rows.
fn play_pick(story: *Story, offered: Offered) Error!Done {
    const option = story.linked.tables.options[offered.option];
    if (!offered.available) {
        assert(option.flags.refusal);
        return play_rows(story, .option, option.refusal);
    }
    if (option.flags.say and option.flags.title) {
        var environment = environment_of(story, null);
        try story.run.output.copy_line(&environment, &story.run.menu, offered.title);
    }
    return play_option(story, offered.option);
}

fn play_option(story: *Story, option: u32) Error!Done {
    const rows = story.linked.tables.options[option].rows;
    return play_rows(story, .option, rows);
}

/// Runs `rows` as a frame of their own, and every frame they push.
fn play_rows(story: *Story, kind: FrameKind, rows: CodeRange) Error!Done {
    assert(story.run.frames_count == 0);
    if (rows.count == 0) return .next;
    try push_frame(story, .{
        .kind = kind,
        .at = rows.start,
        .end = rows.start + rows.count,
        .heap_base = 0,
    });
    return run_rows(story);
}

/// A visit's start (§8.2.2): the area becomes current, its visit number goes up, its
/// variables are worked out from their starting values in written order, then `settings`
/// are applied.
fn start_visit(story: *Story, area: u32, settings: []const Setting, heap: *const Heap) Error!void {
    const state = &story.state;
    const linked = story.linked;
    state.area = area;
    state.areas[area].visits += 1;
    state.areas[area].visit_pick = state.pick;
    const variables = linked.tables.areas[area].variables;
    for (variables.start..variables.start + variables.count) |variable| {
        // The starting value's words go above the settings', which the run's heap keeps.
        var heap_now: Heap = .{ .words = story.run.heap.words, .top = story.run.heap.top };
        var evaluator: evaluate.Evaluator(StartingEnv) = .init(
            &story.starting,
            &heap_now,
            story.starting.buffers.stack,
            story.starting.buffers.ends,
            limits.evaluation_steps_per_starting_value_max,
        );
        const code = linked.tables.variables[variable].value;
        const value = try evaluator.run(.{ .start = code.start, .count = code.count });
        try state.store(linked.variable_kinds, @intCast(variable), value, &heap_now);
    }
    for (settings) |setting| {
        try state.store(linked.variable_kinds, setting.variable, setting.value, heap);
    }
    assert(state.areas[area].visits > 0);
}

/// The cue that plays next (§8.4), or null if the area has nothing left to show.
fn find_cue(story: *Story) Error!?u32 {
    const area = story.linked.tables.areas[story.state.area];
    if (area.flags.shuffle) return find_shuffled(story);
    for (area.cues.start..area.cues.start + area.cues.count) |cue| {
        if (try playable(story, @intCast(cue))) return @intCast(cue);
    }
    return null;
}

/// A shuffled area's next cue (§8.4.4): the round's next playable one, skipping those that
/// aren't playable when their turn comes. A new round starts in a new order, and never with
/// the cue the last round took last while another is playable.
fn find_shuffled(story: *Story) Error!?u32 {
    const state = &story.state;
    const area_record = state.area;
    const cues = story.linked.tables.areas[area_record].cues;
    const order = state.round_orders[cues.start..][0..cues.count];
    const turn = &state.round_turns[area_record];
    assert(turn.* <= cues.count);
    while (turn.* < cues.count) {
        const cue = cues.start + order[turn.*];
        turn.* += 1;
        if (try playable(story, cue)) return take_shuffled(story, cue);
    }
    // A new round.
    shuffle(&state.streams[area_record], order);
    const last = state.round_lasts[area_record];
    turn.* = 0;
    var skipped_last = false;
    while (turn.* < cues.count) {
        const cue = cues.start + order[turn.*];
        turn.* += 1;
        if (!try playable(story, cue)) continue;
        if (cue != last or skipped_last) return take_shuffled(story, cue);
        skipped_last = true;
    }
    // The last cue, taken again only when no other is playable.
    if (skipped_last) return take_shuffled(story, last);
    return null;
}

fn take_shuffled(story: *Story, cue: u32) u32 {
    const area_record = story.state.area;
    assert(story.places.cue_areas[cue] == area_record);
    story.state.round_lasts[area_record] = cue;
    return cue;
}

/// `order` holding every place once, in a random order from `stream` (Fisher–Yates).
fn shuffle(stream: *u64, order: []u32) void {
    for (order, 0..) |*place, index| place.* = @intCast(index);
    var index: u32 = @intCast(order.len);
    while (index > 1) {
        index -= 1;
        const other: u32 = @intCast(streams.roll(stream, 0, @intCast(index)));
        std.mem.swap(u32, &order[index], &order[other]);
    }
}

/// Whether `cue` is playable (§8.4.1): not a side cue, not played in the step, its `needs`
/// hold, and it has something to show.
fn playable(story: *Story, cue: u32) Error!bool {
    const record = story.linked.tables.cues[cue];
    if (record.flags.side or story.run.played[cue]) return false;
    if (!try needs_hold(story, record.conditions)) return false;
    if (rows_due(story, cue)) return true;
    return options.would_collect(story, record.offers);
}

/// Whether a cue's rows run when it plays (§8.3.1, §8.3.3): once per visit, `once` in the
/// story, `again` every time.
fn rows_due(story: *const Story, cue: u32) bool {
    const record = story.linked.tables.cues[cue];
    if (record.rows.count == 0) return false;
    if (record.flags.again) return true;
    const history = story.state.cues[cue];
    if (record.flags.once) return history.rows_visit == 0;
    const area = story.places.cue_areas[cue];
    assert(area != none);
    return history.rows_visit != story.state.areas[area].visits;
}

/// Whether every `needs` line among `conditions` holds, worked out in written order.
fn needs_hold(story: *Story, conditions: Range) Error!bool {
    const tables = &story.linked.tables;
    for (tables.conditions[conditions.start..][0..conditions.count]) |condition| {
        if (condition.kind_of() != .needs) continue;
        const top = story.run.heap.top;
        defer story.run.heap.top = top;
        const result = try evaluate_values(story, null, condition.code);
        assert(result.len == 1);
        if (!try operators.truth_of(result[0])) return false;
    }
    return true;
}

/// Plays `cue` (§8.5.2): its history, then its rows if they are due.
fn play_cue(story: *Story, cue: u32) Error!Done {
    const state = &story.state;
    const record = story.linked.tables.cues[cue];
    const due = rows_due(story, cue);
    const visits = state.areas[state.area].visits;
    const history = &state.cues[cue];
    history.count += 1;
    history.last_pick = state.pick;
    if (history.visit == visits) {
        history.visit_count += 1;
    } else {
        history.visit = visits;
        history.visit_count = 1;
    }
    story.run.played[cue] = true;
    if (!due) return .next;
    history.rows_visit = visits;
    return play_rows(story, .cue, record.rows);
}

fn push_frame(story: *Story, frame: Frame) Error!void {
    const run = &story.run;
    if (run.frames_count == frames_max) return error.DepthLimit;
    assert(frame.at <= frame.end);
    run.frames[run.frames_count] = frame;
    run.frames_count += 1;
}

/// Runs the rows of the frames, up to the end of the first or a move.
fn run_rows(story: *Story) Error!Done {
    const run = &story.run;
    assert(run.frames_count > 0);
    for (0..rows_per_step_max) |_| {
        if (run.frames_count == 0) return .next;
        const frame = &run.frames[run.frames_count - 1];
        if (frame.at == frame.end) {
            run.frames_count -= 1;
            const count = run.frames_count;
            run.heap.top = if (count == 0) 0 else run.frames[count - 1].heap_base;
            continue;
        }
        const done = try run_row(story, frame);
        if (done != .next) return done;
    }
    return error.StepLimit;
}

/// The row at `frame.at`: its expressions, then its opcode.
fn run_row(story: *Story, frame: *Frame) Error!Done {
    const tables = &story.linked.tables;
    var at = frame.at;
    while (!is_row(tables.code_opcodes[at])) : (at += 1) assert(at + 1 < frame.end);
    const expressions: CodeRange = .{ .start = frame.at, .count = at - frame.at };
    const given = try evaluate_values(story, frame, expressions);
    const opcode: Opcode = @fromBackingInt(@intCast(tables.code_opcodes[at]));
    const operand = tables.code_operands[at];
    frame.at = at + 1;
    const run = &story.run;
    switch (opcode) {
        .say, .tag => {
            assert(given.len == 0);
            var environment = environment_of(story, frame);
            if (opcode == .say) {
                try run.output.say(&environment, operand);
            } else {
                try run.output.tag(&environment, operand);
            }
        },
        .store => {
            const target: Target = @bitCast(operand);
            assert(target.kind == .variable and given.len == 1);
            const kinds = story.linked.variable_kinds;
            try story.state.store(kinds, target.index, given[0], &run.heap);
        },
        .jump => frame.at = operand,
        .jump_if_false => {
            assert(given.len == 1);
            if (!try operators.truth_of(given[0])) frame.at = operand;
        },
        .run => try use_routine(story, operand, given),
        .run_builtin => try use_builtin(story, @bitCast(operand), given),
        .setting => {
            const target: Target = @bitCast(operand);
            assert(target.kind == .variable and given.len == 1);
            if (run.settings_count == run.settings.len) return error.NotAreaVariable;
            run.settings[run.settings_count] = .{ .variable = target.index, .value = given[0] };
            run.settings_count += 1;
            // Its value's words stay until the move.
            return .next;
        },
        .go => return move(story, operand),
        .finish => return .finished,
        // An `ask` waits with M4.1.6.
        .ask => unreachable,
        else => unreachable,
    }
    assert(frame.at <= frame.end);
    run.heap.top = frame.heap_base;
    return .next;
}

fn is_row(byte: u8) bool {
    const opcode: Opcode = @fromBackingInt(@intCast(byte));
    return switch (opcode) {
        .say, .tag, .store, .run, .run_builtin, .setting, .go, .finish, .ask => true,
        // A row group's jumps; an expression's are the `_or_pop` ones.
        .jump, .jump_if_false => true,
        else => false,
    };
}

/// The values `code` leaves, worked out for `frame`'s rows, or outside any for null. They
/// stay in the evaluator's stack until the next evaluation.
fn evaluate_values(story: *Story, frame: ?*const Frame, code: CodeRange) Error![]const Value {
    var environment = environment_of(story, frame);
    return evaluate_in(story, &environment, code);
}

/// The values `code` leaves, worked out in `environment`, as `evaluate_values`.
pub fn evaluate_in(
    story: *Story,
    environment: *Environment,
    code: CodeRange,
) Error![]const Value {
    if (code.count == 0) return &.{};
    var evaluator: evaluate.Evaluator(Environment) = .init(
        environment,
        &story.run.heap,
        story.starting.buffers.stack,
        story.starting.buffers.ends,
        evaluation_steps_max,
    );
    evaluator.parameters = environment.parameters;
    return evaluator.run_values(.{ .start = code.start, .count = code.count });
}

/// The environment `frame`'s rows read: the current area's stream, and its arguments.
pub fn environment_of(story: *Story, frame: ?*const Frame) Environment {
    const run = &story.run;
    assert(story.state.area != none);
    const parameters: Range = if (frame) |given| given.parameters else .empty;
    return .{
        .story = story,
        .stream = &story.state.streams[story.state.area],
        .heap_base = run.heap.top,
        .parameters = run.parameters[parameters.start..][0..parameters.count],
    };
}

/// `name(args)` (§5.4): a bound extern routine is the host's; else its rows run, if it has
/// any, as a frame of their own, which keeps its arguments.
fn use_routine(story: *Story, operand: u32, given: []const Value) Error!void {
    const target: Target = @bitCast(operand);
    assert(target.kind == .routine);
    const routine = story.linked.tables.routines[target.index];
    assert(given.len == routine.parameters_count);
    const run = &story.run;
    if (story.routines_bound[target.index]) {
        const call = story.host.call_routine.?;
        call(story.host.context, story, target.index, given, &run.heap);
        return;
    }
    if (!routine.flags.body) return;
    var depth: u32 = 0;
    for (run.frames[0..run.frames_count]) |frame| depth += @intFromBool(frame.kind == .routine);
    if (depth == limits.routine_depth_max) return error.DepthLimit;
    const parameters: Range = .{
        .start = depth * run.parameters_max,
        .count = @intCast(given.len),
    };
    @memcpy(run.parameters[parameters.start..][0..parameters.count], given);
    try push_frame(story, .{
        .kind = .routine,
        .at = routine.body.start,
        .end = routine.body.start + routine.body.count,
        .heap_base = run.heap.top,
        .parameters = parameters,
    });
}

/// `@seed_random(n)` seeds every stream (§8.13.2); `@reset` comes with M4.1.9.
fn use_builtin(story: *Story, call: BuiltinCall, given: []const Value) Error!void {
    assert(call.arguments == given.len);
    const name = core.builtins.builtins[call.builtin].name;
    assert(std.mem.eql(u8, name, "@seed_random"));
    assert(given.len == 1);
    if (given[0] != .whole) return error.TypeMismatch;
    story.seed(given[0].whole);
}

/// `go a(…)` (§5.5): it ends every frame, and a visit of `a` starts with the settings
/// worked out before it.
fn move(story: *Story, operand: u32) Error!Done {
    const target: Target = @bitCast(operand);
    assert(target.kind == .area);
    const run = &story.run;
    run.frames_count = 0;
    const settings = run.settings[0..run.settings_count];
    run.settings_count = 0;
    try start_visit(story, target.index, settings, &run.heap);
    run.heap.top = 0;
    return .moved;
}
