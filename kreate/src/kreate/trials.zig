//! Trial runs (spec §8.7.3): whether a visit of an area would play a cue, worked out as if
//! the visit started, and then given back. The area's variables start from their starting
//! values and the settings, its per-visit counts are fresh and its visit number counts the
//! visit it would start, and §8.4 picks a cue, but no row runs. What the visit's start
//! changed, the area's history, variables and stream, and the current area, are put back,
//! so a trial run changes nothing; it evaluates only starting values, `needs`, `wants` and
//! functions, and extern routines never run.

const std = @import("std");
const assert = std.debug.assert;
const runtime = @import("runtime");
const state_module = @import("state.zig");
const story_module = @import("story.zig");
const run_module = @import("run.zig");
const rows = @import("rows.zig");

const Heap = runtime.values.Heap;
const Story = story_module.Story;
const Error = run_module.Error;
const Setting = run_module.Setting;
const AreaHistory = state_module.AreaHistory;

/// What a trial run of an area gives back: the story's current area, the area's history
/// and stream, and the run's heap top. The area's variables are kept in the run's buffers.
const Kept = struct {
    area: u32,
    history: AreaHistory,
    stream: u64,
    heap_top: u32,
};

/// Whether the story's observer hears of each cue that isn't playable: for an event's answer.
pub const Tells = enum { nobody, observer };

/// Whether a visit of `area` would play a cue (§8.7.3), with `settings`, whose texts and
/// sets have their words in `heap`. A setting must name a variable of the area.
pub fn would_play(
    story: *Story,
    area: u32,
    settings: []const Setting,
    heap: *const Heap,
    tells: Tells,
) Error!bool {
    const run = &story.run;
    assert(run.mode == .step);
    assert(area < story.linked.tables.areas.len);
    const variables = story.linked.tables.areas[area].variables;
    for (settings) |setting| {
        const place = setting.variable -% variables.start;
        if (place >= variables.count) return error.NotAreaVariable;
    }
    const kept = keep(story, area);
    run.mode = .trial;
    defer {
        give_back(story, area, kept);
        run.mode = .step;
    }
    try rows.start_visit(story, area, settings, heap);
    // A shuffled area takes any playable cue its round comes to (§8.4.4), as any area does
    // in written order: so it would play if any cue is playable.
    const cues = story.linked.tables.areas[area].cues;
    for (cues.start..cues.start + cues.count) |cue| {
        const why = try run_module.why_not(story, @intCast(cue)) orelse return true;
        if (tells == .observer) story.tell(.{ .passed = .{ .cue = @intCast(cue), .why = why } });
    }
    return false;
}

fn keep(story: *Story, area: u32) Kept {
    const state = &story.state;
    const run = &story.run;
    const variables = story.linked.tables.areas[area].variables;
    const words = area_words(story, area);
    assert(variables.count <= run.trial_values.len);
    assert(words.len <= run.trial_words.len);
    const start = variables.start;
    @memcpy(run.trial_values[0..variables.count], state.values[start..][0..variables.count]);
    @memcpy(run.trial_held[0..variables.count], state.held[start..][0..variables.count]);
    @memcpy(run.trial_words[0..words.len], words);
    return .{
        .area = state.area,
        .history = state.areas[area],
        .stream = state.streams[area],
        .heap_top = run.heap.top,
    };
}

fn give_back(story: *Story, area: u32, kept: Kept) void {
    const state = &story.state;
    const run = &story.run;
    const variables = story.linked.tables.areas[area].variables;
    const words = area_words(story, area);
    const start = variables.start;
    @memcpy(state.values[start..][0..variables.count], run.trial_values[0..variables.count]);
    @memcpy(state.held[start..][0..variables.count], run.trial_held[0..variables.count]);
    @memcpy(words, run.trial_words[0..words.len]);
    state.area = kept.area;
    state.areas[area] = kept.history;
    state.streams[area] = kept.stream;
    run.heap.top = kept.heap_top;
    assert(run.mode == .trial);
}

/// The state words of `area`'s variables, whose records follow one another.
fn area_words(story: *Story, area: u32) []u64 {
    const state = &story.state;
    const variables = story.linked.tables.areas[area].variables;
    const first = state.value_starts[variables.start];
    const end = state.value_starts[variables.start + variables.count];
    assert(first <= end);
    return state.words[first..end];
}
