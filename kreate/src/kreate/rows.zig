//! Rows (spec §5): a cue's, an option's, a refusal's and a routine's, run on an explicit
//! stack of frames, so a use of a routine never recurses and an `ask` or a waiting use can
//! wait with its frames kept.
//!
//! A row is its expressions' code, then its opcode: the expressions are worked out at once
//! (`Evaluator.run_values`), then the row does what its opcode says. What a row keeps across
//! the next ones, a routine's arguments, a move's settings and a waiting use's arguments,
//! stays on the run's heap below the words the next row works on.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const environment_module = @import("environment.zig");
const story_module = @import("story.zig");
const run_module = @import("run.zig");
const options = @import("options.zig");
const variations = @import("variations.zig");
const resets = @import("resets.zig");
const preview = @import("preview.zig");

const operators = runtime.operators;
const evaluate = runtime.evaluate;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Target = core.code.Target;
const Opcode = core.code.Opcode;
const BuiltinCall = core.code.BuiltinCall;
const Range = compiler.unit.unit_tables.Range;
const CodeRange = compiler.unit.unit_tables.CodeRange;
const Environment = environment_module.Environment;
const Story = story_module.Story;
const Error = run_module.Error;
const Setting = run_module.Setting;
const none = state_module.none;

/// The rows one step may run, at most: the runtime's own bound on a step, as the
/// evaluator's on an expression. A step over it fails with `StepLimit`.
pub const rows_per_step_max = 64 * 1024;

/// The evaluation steps an expression of a row may take: as a starting value's (§13.1).
const evaluation_steps_max = limits.evaluation_steps_per_starting_value_max;

/// The bodies that wait at most: every `ask` waiting in the one below, and the innermost's
/// use. A routine's rows never wait.
pub const waiting_frames_max = limits.waiting_asks_max + limits.waiting_uses_max;

/// The bodies that wait, a bark's or a refusal's rows above them, and the routines they use.
pub const frames_max = waiting_frames_max + 1 + limits.routine_depth_max;

pub const FrameKind = enum { cue, option, refusal, routine };

pub const Frame = struct {
    kind: FrameKind,
    /// Its cue's, option's or routine's record.
    record: u32,
    /// Its rows: the next at `at`, up to `end`.
    at: u32,
    end: u32,
    /// The heap's top for its rows: below it, the words of its arguments.
    heap_base: u32,
    /// A routine's arguments, in the run's `parameters`.
    parameters: Range = .empty,
};

/// What rows did.
pub const Done = enum {
    /// They ended: every frame did.
    next,
    /// A `go` ended every frame and started a visit.
    moved,
    finished,
    /// An `ask` waits for a pick, or a use for `resume`, with the frames kept.
    waits,
    /// A refusal's row ended: the menu waits again, with the frames below kept.
    refused,
};

/// Runs `rows` as a frame of `kind` on top of the frames, then every frame below, up to the
/// end of the first, a move, or a wait.
pub fn play_rows(story: *Story, kind: FrameKind, record: u32, rows: CodeRange) Error!Done {
    const run = &story.run;
    try push_frame(story, .{
        .kind = kind,
        .record = record,
        .at = rows.start,
        .end = rows.start + rows.count,
        .heap_base = run.heap.top,
    });
    return run_rows(story);
}

fn push_frame(story: *Story, frame: Frame) Error!void {
    const run = &story.run;
    if (run.frames_count == frames_max) return error.DepthLimit;
    assert(frame.at <= frame.end);
    run.frames[run.frames_count] = frame;
    run.frames_count += 1;
}

/// Runs the rows of the frames, up to the end of the first, a move, or a wait. When they
/// end, `run.frames[0]` is the first one's, which says what goes on (§8.6.2). A bark's end
/// at the frames it plays above.
pub fn run_rows(story: *Story) Error!Done {
    const run = &story.run;
    assert(run.frames_count > run.frames_floor);
    assert(run.mode == .bark or run.mode == .preview or run.frames_floor == 0);
    for (0..rows_per_step_max) |_| {
        if (run.frames_count == run.frames_floor) return .next;
        const frame = &run.frames[run.frames_count - 1];
        if (frame.at == frame.end) {
            run.frames_count -= 1;
            const count = run.frames_count;
            run.heap.top = if (count == 0) 0 else run.frames[count - 1].heap_base;
            if (frame.kind == .refusal) return .refused;
            continue;
        }
        const done = try run_row(story, frame);
        if (done != .next) return done;
    }
    return error.StepLimit;
}

pub fn place_of(frame: *const Frame) run_module.Place {
    return switch (frame.kind) {
        .cue => .{ .cue = frame.record },
        .option, .refusal => .{ .option = frame.record },
        .routine => .{ .routine = frame.record },
    };
}

/// The row at `frame.at`: its expressions, then its opcode.
fn run_row(story: *Story, frame: *Frame) Error!Done {
    const tables = &story.linked.tables;
    story.run.place = place_of(frame);
    var at = frame.at;
    while (!is_row(tables.code_opcodes[at])) : (at += 1) assert(at + 1 < frame.end);
    const expressions: CodeRange = .{ .start = frame.at, .count = at - frame.at };
    const given = try evaluate_values(story, frame, expressions);
    const opcode: Opcode = @fromBackingInt(@intCast(tables.code_opcodes[at]));
    const operand = tables.code_operands[at];
    frame.at = at + 1;
    const run = &story.run;
    if (run.mode == .bark and !is_bark_row(opcode)) return error.NotBarkRow;
    if (run.preview) |work| if (!try is_previewed(story, work, opcode, operand)) return .next;
    switch (opcode) {
        .say, .tag => {
            assert(given.len == 0);
            var environment = environment_of(story, frame);
            const output = if (run.mode == .bark) &run.bark else &run.output;
            if (opcode == .say) {
                try output.say(&environment, operand);
            } else {
                try output.tag(&environment, operand);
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
        // A waiting use keeps its arguments' words on the heap.
        .run => if (try use_routine(story, operand, given)) return .waits,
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
        .ask => {
            assert(given.len == 0);
            run.heap.top = frame.heap_base;
            return ask(story, operand);
        },
        // A jump of the table after it goes to the chosen choice (§5.7).
        .vary => frame.at += choose(story, operand),
        else => unreachable,
    }
    assert(frame.at <= frame.end);
    // The frame on top: a routine's, just pushed, keeps its arguments' words below its base.
    run.heap.top = run.frames[run.frames_count - 1].heap_base;
    assert(run.heap.top >= frame.heap_base);
    return .next;
}

/// Whether a preview (§11.1.12) runs the row: it puts no line together, and stops at a row
/// whose outcome isn't known before the pick.
fn is_previewed(
    story: *const Story,
    work: *preview.Work,
    opcode: Opcode,
    operand: u32,
) error{PreviewStopped}!bool {
    assert(story.run.mode == .preview);
    switch (opcode) {
        .say, .tag => return false,
        .setting, .go => return work.stop(.moves),
        .ask => return work.stop(.asks),
        .vary => {
            const site = story.linked.tables.variation_sites[operand];
            if (variations.draws(site)) return work.stop(.draws);
            return true;
        },
        .store, .run, .run_builtin, .finish, .jump, .jump_if_false => return true,
        else => unreachable,
    }
}

/// Whether a bark's cue may hold the row (§8.8.2): text, spoken lines, tags, notes, `if`
/// and `also` rows, and variation rows.
fn is_bark_row(opcode: Opcode) bool {
    return switch (opcode) {
        .say, .tag, .jump, .jump_if_false, .vary => true,
        .store, .run, .run_builtin, .setting, .go, .finish, .ask => false,
        else => unreachable,
    };
}

fn is_row(byte: u8) bool {
    const opcode: Opcode = @fromBackingInt(@intCast(byte));
    return switch (opcode) {
        .say, .tag, .store, .run, .run_builtin, .setting, .go, .finish, .ask, .vary => true,
        // A row group's jumps; an expression's are the `_or_pop` ones.
        .jump, .jump_if_false => true,
        else => false,
    };
}

/// The values `code` leaves, worked out for `frame`'s rows, or outside any for null. They
/// stay in the evaluator's stack until the next evaluation.
pub fn evaluate_values(story: *Story, frame: ?*const Frame, code: CodeRange) Error![]const Value {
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
        .trial = run.mode == .trial,
    };
}

/// `name(args)` (§5.4): a bound extern routine is the host's; else its rows run, if it has
/// any, as a frame of their own, which keeps its arguments; they run after the host's call
/// too for a host that `runs_rows` and a routine that doesn't wait. Whether a bound waiting
/// routine makes the run wait for `resume` (§8.6.4): its arguments are kept for the host.
fn use_routine(story: *Story, operand: u32, given: []const Value) Error!bool {
    const target: Target = @bitCast(operand);
    assert(target.kind == .routine);
    const routine = story.linked.tables.routines[target.index];
    assert(given.len == routine.parameters_count);
    const run = &story.run;
    const owner = routine.declaration.to_int();
    try story.starting.check_parameters(owner, given, &run.heap);
    if (run.preview != null and story.routines_bound[target.index]) {
        const work = run.preview.?;
        try work.add(target.index, given, &run.heap);
        if (routine.flags.wait) return work.stop(.waits);
        if (!story.host.runs_rows) return false;
    } else if (story.routines_bound[target.index]) {
        const call = story.host.call_routine.?;
        story.tell(.{ .routine = .{
            .routine = target.index,
            .arguments = given,
            .heap = &run.heap,
        } });
        call(story.host.context, story, target.index, given, &run.heap);
        if (routine.flags.wait) return wait_on(story, target.index, given);
        if (!story.host.runs_rows) return false;
    }
    if (!routine.flags.body) return false;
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
        .record = target.index,
        .at = routine.body.start,
        .end = routine.body.start + routine.body.count,
        .heap_base = run.heap.top,
        .parameters = parameters,
    });
    return false;
}

/// Makes the run wait on the bound routine `routine`'s use until the host resumes it.
fn wait_on(story: *Story, routine: u32, given: []const Value) bool {
    const run = &story.run;
    assert(story.linked.tables.routines[routine].flags.wait);
    // A waiting use stands in no routine (§5.4).
    assert(run.frames[run.frames_count - 1].kind != .routine);
    @memcpy(run.use_arguments[0..given.len], given);
    run.use_arguments_count = @intCast(given.len);
    run.use_routine = routine;
    run.use_waiting = true;
    return true;
}

/// The choice of variation site `site` that runs, or its choices' count for none.
pub fn choose(story: *Story, site: u32) u32 {
    const record = story.linked.tables.variation_sites[site];
    const stream = &story.state.streams[story.state.area];
    return variations.choose(record, &story.state.sites[site], stream);
}

/// `@seed_random(n)` seeds every stream (§8.13.2); `@reset(folder, …)` sets back what the
/// folders hold (§8.12).
fn use_builtin(story: *Story, call: BuiltinCall, given: []const Value) Error!void {
    assert(call.arguments == given.len);
    const name = core.builtins.builtins[call.builtin].name;
    if (std.mem.eql(u8, name, "@reset")) return resets.reset_given(story, given);
    assert(std.mem.eql(u8, name, "@seed_random"));
    assert(given.len == 1);
    if (given[0] != .whole) return error.TypeMismatch;
    story.seed_streams(given[0].whole);
}

/// `ask … end ask` (§5.8): its options are collected and offered, and the run waits for a
/// pick; with none titled, a fallback is taken as if picked, and with none at all, play goes
/// on after it.
fn ask(story: *Story, record: u32) Error!Done {
    const run = &story.run;
    const state = &story.state;
    const offers = story.linked.tables.asks[record].offers;
    const fallback = try options.collect(story, offers);
    if (run.offered_count > 0) {
        run.waiting = true;
        return .waits;
    }
    if (fallback == none) return .next;
    if (state.pick == limits.picks_per_story_max) return error.PickLimit;
    state.pick += 1;
    options.count_pick(story, fallback);
    const rows = story.linked.tables.options[fallback].rows;
    try push_frame(story, .{
        .kind = .option,
        .record = fallback,
        .at = rows.start,
        .end = rows.start + rows.count,
        .heap_base = run.heap.top,
    });
    return .next;
}

/// `go a(…)` (§5.5): it ends every frame and every `ask` waiting, and a visit of `a` starts
/// with the settings worked out before it.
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

/// A visit's start (§8.2.2): the area becomes current, its visit number goes up, its
/// variables are worked out from their starting values in written order, reading anything
/// in the new area (§4.2.5), then `settings` are applied.
pub fn start_visit(
    story: *Story,
    area: u32,
    settings: []const Setting,
    heap: *const Heap,
) Error!void {
    const state = &story.state;
    const linked = story.linked;
    state.area = area;
    state.areas[area].visits += 1;
    state.areas[area].visit_pick = state.pick;
    story.run.place = .{ .area = area };
    const variables = linked.tables.areas[area].variables;
    const run = &story.run;
    for (variables.start..variables.start + variables.count) |variable| {
        // A starting value reads anything here (§4.2.5), in the new area. Its words go above
        // the settings', which the run's heap keeps.
        const top = run.heap.top;
        defer run.heap.top = top;
        const code = linked.tables.variables[variable].value;
        const result = try evaluate_values(story, null, code);
        assert(result.len == 1);
        try state.store(linked.variable_kinds, @intCast(variable), result[0], &run.heap);
    }
    for (settings) |setting| {
        try state.store(linked.variable_kinds, setting.variable, setting.value, heap);
    }
    assert(state.areas[area].visits > 0);
}
