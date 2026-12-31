//! Runs and their steps (spec §8.2–8.6, §8.10): a run starts a visit, and each step plays
//! cues until one offers a menu, a use waits, or the run ends.
//!
//! A pick of a cue's menu ends the step, and its rows begin the next; a fallback taken as
//! if picked does too, so `step` goes on from it. An `ask` and a waiting use stop a step in
//! the middle of its rows (rows.zig), which go on after the pick or `resume`: the cues the
//! step played stay played (§8.4.1.4).

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const streams = @import("streams.zig");
const output_module = @import("output.zig");
const story_module = @import("story.zig");
const options = @import("options.zig");
const rows = @import("rows.zig");
const events = @import("events.zig");
const preview_module = @import("preview.zig");

const values = runtime.values;
const operators = runtime.operators;
const Value = values.Value;
const Heap = values.Heap;
const Linked = compiler.story_linked.Linked;
const Carver = compiler.memory_carver.Carver;
const Range = compiler.unit.unit_tables.Range;
const Output = output_module.Output;
const Story = story_module.Story;
pub const none = state_module.none;

pub const Error = output_module.Error || state_module.Error || error{
    /// `start` while a run is active.
    RunActive,
    /// `step`, `pick` or `resume` while the story idles.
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
    /// `step` or `pick` while a use waits for `resume` (§8.6.4).
    UseWaiting,
    /// An event sent, or a story tag read, while a step plays, from a host's call (§11.1.5).
    EventInStep,
    /// A bark cue with a row or a menu that §8.8.2 leaves out: an effect, a use, a move,
    /// `finish`, an `ask` or an option.
    NotBarkRow,
    /// `resume` while no use waits (§8.6.4).
    NothingWaits,
    /// A reset of the folder of the current area during a run (§8.12.3).
    ResetCurrentArea,
    /// A host's reset of more folders than §13.1 allows.
    ResetLimit,
};

/// The picks one `step` call may take itself, at most: fallbacks taken as if picked, each
/// ending a step of §8.5 that the call goes on from. A call over it fails with `StepLimit`.
pub const fallbacks_per_call_max = 1024;

/// Where a run's work is: the area whose variables start, the cue whose `needs` or rows
/// are worked out, the option whose conditions, title or rows, or the routine whose rows.
/// A run-time error is reported there (§13.3).
pub const Place = union(enum) {
    none,
    area: u32,
    cue: u32,
    option: u32,
    routine: u32,
};

/// `x = v` of `go a(x = v)` or of `start`: the variable's record and its value.
pub const Setting = struct { variable: u32, value: Value };

/// How a step ended.
pub const End = enum {
    /// A cue or an `ask` offers its menu and waits for a pick (§8.5.5).
    menu,
    /// A bound waiting routine waits for `resume` (§8.6.4).
    waiting,
    /// `finish` ended the run, or an event area's pick (§8.10.1, §4.6.3).
    finished,
    /// Nothing was left to show in the step's area (§8.10.2).
    ran_out,
};

pub const Step = struct {
    end: End,
    /// The area the step ended in.
    area: u32,
};

/// An option of the menu: its record, its title's line in the menu's output, and whether
/// it can be picked, or is greyed (§8.5.5).
pub const Offered = struct {
    option: u32,
    title: u32,
    available: bool,
    /// Names the option in a host's actions and replays, whatever else of the story is
    /// edited (§11.1.1): `Story.option_key`. The record is this linked story's alone.
    key: u64,
};

/// A use that waits for `resume` (§8.6.4): its routine's record and its arguments, whose
/// texts and sets have their words in `heap`.
pub const Use = struct { routine: u32, arguments: []const Value, heap: *const Heap };

/// What the rows and conditions are worked out for: a step, a trial run (§8.7.3), which
/// changes nothing and ignores which cues the step played, a bark (§8.8), which plays above
/// the run's frames, or a preview (§11.1.12), whose rows run above them on a copy of the state.
pub const Mode = enum { step, trial, bark, preview };

/// The state of a run that isn't the story's: the step's output, its frames, the cues it
/// played, and the menu or use that waits. A save holds of it what waits: the frames of a
/// waiting `ask` or use, the cue whose own menu waits, the use's arguments, the cues the
/// step played and the event queue (saves.zig).
pub const Run = struct {
    output: Output,
    /// The lines of the barks played since the last event was sent or step played (§8.8).
    bark: Output,
    mode: Mode = .step,
    /// What a preview notes, while its rows run.
    preview: ?*preview_module.Work = null,
    /// Whether a step plays: an event the host sends meanwhile is refused.
    stepping: bool = false,
    /// Where the work is, for a run-time error's report.
    place: Place = .none,
    frames: [rows.frames_max]rows.Frame = undefined,
    frames_count: u32 = 0,
    /// The frames a bark plays above: its rows end at it.
    frames_floor: u32 = 0,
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
    /// What the host sent with the event that started the run (§12.2.4), if one did.
    sender: ?u64 = null,
    /// The cue that played last: its side cues join it (§8.5.4), then its own menu waits. A
    /// save keeps it while its menu waits, or a side cue's rows do.
    menu_cue: u32 = none,
    /// The side cues that joined it, in its `with` lines' order, each decided once: its menu
    /// has their options until the pick (decision 52). And the offer of it to look at next.
    joined: [limits.side_cues_per_cue_max]u32 = undefined,
    joined_count: u32 = 0,
    join_next: u32 = 0,
    /// The pick the next step plays, its place in the menu, or `none`.
    picked: u32 = none,
    /// The use that waits, its arguments, and whether `resume` was called.
    use_waiting: bool = false,
    use_routine: u32 = none,
    use_arguments: []Value,
    use_arguments_count: u32 = 0,
    resumed: bool = false,
    /// What a trial run keeps of the area it tries, to give it back: its variables' values,
    /// whether they hold one, and their words.
    trial_values: []Value,
    trial_held: []bool,
    trial_words: []u64,
    /// The events that wait for the run to end (§8.7.5), in arrival order, their settings,
    /// and their settings' words.
    queue: []events.Queued,
    queue_count: u32 = 0,
    queue_settings: []events.EventSetting,
    queue_heap: Heap,

    pub fn carve(carver: *Carver, linked: *const Linked, heap_words: []u64) Run {
        const tables = &linked.tables;
        var parameters_max: u32 = 0;
        for (tables.routines) |routine| {
            parameters_max = @max(parameters_max, routine.parameters_count);
        }
        var settings_max: u32 = 0;
        for (tables.areas) |area| settings_max = @max(settings_max, area.variables.count);
        const words_max = area_words_max(linked);
        const run: Run = .{
            .output = .carve(carver),
            .bark = .carve(carver),
            .parameters = carver.take(Value, parameters_max * limits.routine_depth_max),
            .parameters_max = parameters_max,
            .settings = carver.take(Setting, settings_max),
            .played = carver.take(bool, tables.cues.len),
            .heap = .{ .words = heap_words },
            .offered = carver.take(Offered, limits.options_offered_per_step_max),
            .menu = .carve_sized(carver, Output.menu_sizes),
            .use_arguments = carver.take(Value, parameters_max),
            .trial_values = carver.take(Value, settings_max),
            .trial_held = carver.take(bool, settings_max),
            .trial_words = carver.take(u64, words_max),
            .queue = carver.take(events.Queued, limits.queued_events_max),
            .queue_settings = carver.take(
                events.EventSetting,
                limits.queued_events_max * limits.settings_per_event_max,
            ),
            // An event's settings set distinct variables of each area of its line, so their
            // words fit in the area's.
            .queue_heap = .{ .words = carver.take(u64, limits.queued_events_max * words_max) },
        };
        assert(carver.counting or run.use_arguments.len == parameters_max);
        return run;
    }

    /// The side cues that joined the cue whose menu it is.
    pub fn joined_cues(run: *const Run) []const u32 {
        assert(run.joined_count <= run.joined.len);
        return run.joined[0..run.joined_count];
    }

    pub fn has_joined(run: *const Run, side_cue: u32) bool {
        return std.mem.indexOfScalar(u32, run.joined_cues(), side_cue) != null;
    }

    pub fn join(run: *Run, side_cue: u32) void {
        assert(!run.has_joined(side_cue));
        run.joined[run.joined_count] = side_cue;
        run.joined_count += 1;
    }
};

/// The most state words an area's variables take together.
fn area_words_max(linked: *const Linked) u32 {
    const set_words = state_module.set_words_max(&linked.tree);
    var words_max: u32 = 0;
    for (linked.tables.areas) |area| {
        var words: u32 = 0;
        const kinds = linked.variable_kinds[area.variables.start..][0..area.variables.count];
        for (kinds) |kind| words += state_module.value_words(kind, set_words);
        words_max = @max(words_max, words);
    }
    return words_max;
}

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
    stop(story);
    story.run.heap.top = 0;
    state.running = true;
    try rows.start_visit(story, area, settings, heap);
    assert(state.area == area);
}

/// Ends the run, if one is active (§8.2.3), and every menu and use that waits.
pub fn stop(story: *Story) void {
    const run = &story.run;
    story.state.running = false;
    run.frames_count = 0;
    run.settings_count = 0;
    run.waiting = false;
    run.menu_cue = none;
    run.joined_count = 0;
    run.picked = none;
    run.use_waiting = false;
    run.resumed = false;
    run.sender = null;
    assert(story.idle());
}

/// Picks the option at `place` of the menu that waits (§8.5.6): the next step plays it.
pub fn pick(story: *Story, place: u32) Error!void {
    const state = &story.state;
    const run = &story.run;
    if (!state.running) return error.NoRun;
    if (run.use_waiting) return error.UseWaiting;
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

/// Ends the use that waits (§8.6.4): the next step goes on after it.
pub fn resume_use(story: *Story) Error!void {
    const run = &story.run;
    if (!story.state.running) return error.NoRun;
    if (!run.use_waiting or run.resumed) return error.NothingWaits;
    run.resumed = true;
}

/// The use that waits for `resume`, if one does.
pub fn waiting_use(story: *const Story) ?Use {
    const run = &story.run;
    if (!run.use_waiting) return null;
    assert(run.use_routine != none);
    return .{
        .routine = run.use_routine,
        .arguments = run.use_arguments[0..run.use_arguments_count],
        .heap = &run.heap,
    };
}

/// What playing did to the step.
const Outcome = union(enum) {
    /// The step ends here: at a menu, a waiting use or the run's end.
    ended: Step,
    /// The step goes on at step 1 of §8.5: after a move, or a passage.
    go_on,
    /// A pick ended the step: the next one begins with the pick's rows, if it has one.
    new_step: ?Offered,
};

/// Plays one step (§8.5): the pick or the resumed use, then cues until one offers a menu, a
/// use waits, or the run ends.
pub fn step(story: *Story) Error!Step {
    const run = &story.run;
    if (!story.state.running) return error.NoRun;
    if (run.use_waiting and !run.resumed) return error.UseWaiting;
    if (run.waiting and run.picked == none) return error.PickNeeded;
    assert(run.mode == .step and !run.stepping);
    run.stepping = true;
    defer run.stepping = false;
    run.output.clear();
    run.output.sender = run.sender;
    run.bark.clear();
    var outcome: Outcome = .{ .new_step = null };
    if (run.picked != none) {
        const offered = run.offered[run.picked];
        run.picked = none;
        run.waiting = false;
        // An `ask`'s pick goes on in the step it interrupted (§8.6.2).
        outcome = if (run.frames_count > 0) try play_pick(story, offered) else .{
            .new_step = offered,
        };
    } else if (run.resumed) {
        run.resumed = false;
        run.use_waiting = false;
        run.heap.top = run.frames[run.frames_count - 1].heap_base;
        outcome = try after_rows(story, try rows.run_rows(story));
    }
    for (0..2 * fallbacks_per_call_max) |_| {
        outcome = switch (outcome) {
            .ended => |ended| return ended,
            .go_on => try play_step(story),
            .new_step => |pending| new_step: {
                @memset(run.played, false);
                run.plays = 0;
                const offered = pending orelse break :new_step try play_step(story);
                break :new_step try play_pick(story, offered);
            },
        };
    }
    return error.StepLimit;
}

/// The run ends, and the events that waited are answered (§8.7.5).
fn end_run(story: *Story, end: End) Error!Outcome {
    assert(end == .finished or end == .ran_out);
    stop(story);
    const ended: Step = .{ .end = end, .area = story.state.area };
    try events.answer_queue(story);
    return .{ .ended = ended };
}

/// Plays cues from step 1 of §8.5 until a menu or a use waits, the run ends, or a pick ends
/// the step.
fn play_step(story: *Story) Error!Outcome {
    const run = &story.run;
    for (0..limits.cues_played_per_step_max + 1) |_| {
        const cue = try find_cue(story) orelse return try end_run(story, .ran_out);
        if (run.plays == limits.cues_played_per_step_max) return error.CueLimit;
        run.plays += 1;
        const outcome = try play_cue(story, cue);
        if (outcome != .go_on) return outcome;
    }
    unreachable;
}

/// A pick's rows (§8.5.6): a greyed option's refusal, or a `say` option's title, then the
/// option's rows.
fn play_pick(story: *Story, offered: Offered) Error!Outcome {
    const option = story.linked.tables.options[offered.option];
    if (!offered.available) {
        assert(option.flags.refusal);
        const done = try rows.play_rows(story, .refusal, offered.option, option.refusal);
        return after_rows(story, done);
    }
    if (option.flags.say and option.flags.title) {
        story.run.place = .{ .option = offered.option };
        var environment = rows.environment_of(story, null);
        try story.run.output.copy_line(&environment, &story.run.menu, offered.title);
    }
    return after_rows(story, try rows.play_rows(story, .option, offered.option, option.rows));
}

/// What goes on after rows (§8.5.2, §8.6.2): when they all end, for a cue's own rows its
/// side cues and its menu (§8.5.3), for a side cue's the next ones, and for an option's the
/// step's end (§8.5.6.3).
fn after_rows(story: *Story, done: rows.Done) Error!Outcome {
    if (try outcome_of(story, done)) |outcome| return outcome;
    const first = story.run.frames[0];
    switch (first.kind) {
        .cue => {
            const side = story.linked.tables.cues[first.record].flags.side;
            return if (side) join_side_cues(story) else after_cue(story, first.record);
        },
        .option => {
            const area = story.linked.tables.areas[story.state.area];
            if (area.flags.event) return try end_run(story, .finished);
            return .{ .new_step = null };
        },
        .refusal, .routine => unreachable,
    }
}

/// What rows that didn't all end did to the step; null when they did.
fn outcome_of(story: *Story, done: rows.Done) Error!?Outcome {
    const run = &story.run;
    const area = story.state.area;
    switch (done) {
        .finished => return try end_run(story, .finished),
        .moved => return .go_on,
        .waits => {
            const end: End = if (run.use_waiting) .waiting else .menu;
            return .{ .ended = .{ .end = end, .area = area } };
        },
        .refused => {
            // The same menu waits again (§8.5.6.2); an `ask` stays waiting.
            run.waiting = true;
            return .{ .ended = .{ .end = .menu, .area = area } };
        },
        .next => return null,
    }
}

/// After a cue's own rows (§8.5.3–5): its side cues join, then its menu waits.
fn after_cue(story: *Story, cue: u32) Error!Outcome {
    const run = &story.run;
    assert(!story.linked.tables.cues[cue].flags.side);
    run.menu_cue = cue;
    run.joined_count = 0;
    run.join_next = 0;
    return join_side_cues(story);
}

/// The side cues of `menu_cue`'s `with` lines not looked at yet (§8.5.4): each whose `needs`
/// hold joins, its history goes up, and its rows run if they are due. Then the cue's menu.
fn join_side_cues(story: *Story) Error!Outcome {
    const run = &story.run;
    const tables = &story.linked.tables;
    const offers = tables.cues[run.menu_cue].offers;
    assert(run.join_next <= offers.count);
    while (run.join_next < offers.count) {
        const offer = tables.offers[offers.start + run.join_next];
        run.join_next += 1;
        if (offer.kind_of() != .join) continue;
        const cue = options.side_cue_of(story, offer);
        // A patch may have moved one that joined already behind the one whose rows waited.
        if (run.has_joined(cue)) continue;
        run.place = .{ .cue = cue };
        if (!try needs_hold(story, tables.cues[cue].conditions)) continue;
        run.join(cue);
        const due = rows_due(story, cue);
        count_play(story, cue);
        if (!due) continue;
        const done = try rows.play_rows(story, .cue, cue, tables.cues[cue].rows);
        if (try outcome_of(story, done)) |outcome| return outcome;
    }
    return offer_menu(story);
}

/// `menu_cue`'s menu (§8.5.5) if it has one, else a fallback taken as if picked, else play
/// goes on.
fn offer_menu(story: *Story) Error!Outcome {
    const run = &story.run;
    const state = &story.state;
    const offers = story.linked.tables.cues[run.menu_cue].offers;
    const fallback = try options.collect(story, offers);
    if (run.offered_count > 0) {
        run.waiting = true;
        return .{ .ended = .{ .end = .menu, .area = state.area } };
    }
    // With nothing collected, play goes on: the cue counts as played (§8.5.5.3).
    if (fallback == none) return .go_on;
    if (state.pick == limits.picks_per_story_max) return error.PickLimit;
    state.pick += 1;
    options.count_pick(story, fallback);
    return .{ .new_step = .{
        .option = fallback,
        .title = none,
        .available = true,
        .key = story.option_key(fallback),
    } };
}

/// Plays `cue` (§8.5.2): its history, then its rows if they are due, then what follows.
fn play_cue(story: *Story, cue: u32) Error!Outcome {
    const record = story.linked.tables.cues[cue];
    const due = rows_due(story, cue);
    count_play(story, cue);
    story.run.played[cue] = true;
    if (!due) return after_cue(story, cue);
    return after_rows(story, try rows.play_rows(story, .cue, cue, record.rows));
}

/// A bark's cue (§8.8.1): its history, then its rows if they are due, above the run's
/// frames. It offers nothing.
pub fn play_bark(story: *Story, cue: u32) Error!void {
    const run = &story.run;
    assert(run.mode == .bark);
    const record = story.linked.tables.cues[cue];
    if (record.offers.count > 0) return error.NotBarkRow;
    const due = rows_due(story, cue);
    count_play(story, cue);
    if (!due) return;
    const done = try rows.play_rows(story, .cue, cue, record.rows);
    assert(done == .next);
    assert(run.frames_count == run.frames_floor);
}

/// `cue`'s history as it plays (§8.1.3): its count and pick, its count in the visit, and
/// the visit its rows run in when they are due.
pub fn count_play(story: *Story, cue: u32) void {
    const state = &story.state;
    const due = rows_due(story, cue);
    const area = story.places.cue_areas[cue];
    assert(area == none or area == state.area);
    state.cues[cue].play(state.visit_of(area), state.pick, due);
    story.tell(.{ .played = cue });
}

/// The cue that plays next (§8.4), or null if the area has nothing left to show.
pub fn find_cue(story: *Story) Error!?u32 {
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
/// hold, and it has something to show. A trial run's and a bark's visit is a step of its
/// own, which has played nothing.
pub fn playable(story: *Story, cue: u32) Error!bool {
    return try why_not(story, cue) == null;
}

/// Why a cue isn't playable.
pub const WhyNot = union(enum) {
    /// Another cue joins it with `with`: it never plays by itself.
    side,
    played_in_step,
    /// The record of the first `needs` line that doesn't hold.
    needs: u32,
    /// Its rows ran, and it has no option to offer.
    nothing_to_show,
};

/// Why `cue` isn't playable, or null if it is.
pub fn why_not(story: *Story, cue: u32) Error!?WhyNot {
    const record = story.linked.tables.cues[cue];
    story.run.place = .{ .cue = cue };
    if (record.flags.side) return .side;
    if (story.run.mode == .step and story.run.played[cue]) return .played_in_step;
    if (try find_unmet(story, record.conditions)) |condition| return .{ .needs = condition };
    if (rows_due(story, cue)) return null;
    return if (try options.would_collect(story, record.offers)) null else .nothing_to_show;
}

/// Whether a cue's rows run when it plays (§8.3.1, §8.3.3): once per visit, `once` in the
/// story, `again` every time.
pub fn rows_due(story: *const Story, cue: u32) bool {
    const record = story.linked.tables.cues[cue];
    if (record.rows.count == 0) return false;
    if (record.flags.again) return true;
    const history = &story.state.cues[cue];
    if (record.flags.once) return history.rows_visit == 0;
    return !history.rows_ran_in(story.state.visit_of(story.places.cue_areas[cue]));
}

/// Whether every `needs` line among `conditions` holds, worked out in written order.
pub fn needs_hold(story: *Story, conditions: Range) Error!bool {
    return try find_unmet(story, conditions) == null;
}

/// The record of the first `needs` line among `conditions` that doesn't hold, or null.
fn find_unmet(story: *Story, conditions: Range) Error!?u32 {
    const tables = &story.linked.tables;
    const records = tables.conditions[conditions.start..][0..conditions.count];
    for (records, conditions.start..) |condition, record| {
        if (condition.kind_of() != .needs) continue;
        const top = story.run.heap.top;
        defer story.run.heap.top = top;
        const result = try rows.evaluate_values(story, null, condition.code);
        assert(result.len == 1);
        if (!try operators.truth_of(result[0])) return @intCast(record);
    }
    return null;
}
