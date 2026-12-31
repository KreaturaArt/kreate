//! Previews (spec §11.1.12): the extern routines a pick of an offered option would call, in
//! order, with their arguments, for a game that shows what a choice costs.
//!
//! The option's rows run as after a pick, on a copy of the story's state in the host's memory,
//! so later rows see what earlier ones set; the state, its histories and its streams stay. No
//! line is put together, no extern routine is called, and nothing is told to the observer.
//! Where the rows need what isn't known yet, the preview stops and says why (`End`).

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const run_module = @import("run.zig");
const rows = @import("rows.zig");
const story_module = @import("story.zig");

const values = runtime.values;
const Value = values.Value;
const Heap = values.Heap;
const Linked = compiler.story_linked.Linked;
const Carver = compiler.memory_carver.Carver;
const State = state_module.State;
const Story = story_module.Story;
const Error = run_module.Error;

/// The words that the texts and sets of a preview's arguments share, beside one call's most:
/// so the first call always fits.
const shared_words = limits.calls_per_preview_max * 16;

/// A call of a bound extern routine: its record, and its arguments, whose texts and sets have
/// their words in the preview's `heap`.
pub const Call = struct { routine: u32, arguments: []const Value };

/// Why a preview ends where it does.
pub const End = enum {
    /// The option's rows ended: these are all its calls.
    rows_ended,
    /// `finish`: these are all its calls.
    finished,
    /// A `go`: another area begins.
    moves,
    /// An `ask`: a further pick decides.
    asks,
    /// A waiting use, the last call: the game resumes it.
    waits,
    /// `@random`, `@random_item` or `@shuffle`: the draw isn't given away.
    draws,
    /// A bound extern function is read after a call, whose effect on it hasn't happened.
    reads_after_call,
    /// More calls, or longer texts, than a preview holds.
    full,

    /// Whether no call of the option's rows is missing.
    pub fn is_whole(end: End) bool {
        return end == .rows_ended or end == .finished;
    }
};

/// What a pick would call. It is in the memory that the host gave, and stays until the host
/// uses that again.
pub const Preview = struct {
    calls: []const Call,
    end: End,
    heap: Heap,
};

/// The preview that rows run for (`Run.preview`): its calls so far, and why it stopped.
pub const Work = struct {
    calls: []Call,
    calls_count: u32 = 0,
    arguments: []Value,
    arguments_count: u32 = 0,
    heap: Heap,
    stopped: ?End = null,

    fn carve(carver: *Carver, linked: *const Linked) Work {
        var arguments_max: u32 = 0;
        for (linked.tables.routines) |routine| {
            arguments_max = @max(arguments_max, routine.parameters_count);
        }
        const set_words = state_module.set_words_max(&linked.tree);
        const words_max = arguments_max * state_module.value_words(.unknown, set_words);
        return .{
            .calls = carver.take(Call, limits.calls_per_preview_max),
            .arguments = carver.take(Value, limits.calls_per_preview_max * arguments_max),
            .heap = .{ .words = carver.take(u64, shared_words + words_max) },
        };
    }

    /// Ends the preview: the error unwinds the rows, and `of_option` takes it back.
    pub fn stop(work: *Work, end: End) error{PreviewStopped} {
        assert(work.stopped == null);
        work.stopped = end;
        return error.PreviewStopped;
    }

    /// Notes a call of `routine` with `given`, whose words are in `heap`.
    pub fn add(work: *Work, routine: u32, given: []const Value, heap: *const Heap) Error!void {
        if (work.calls_count == work.calls.len) return work.stop(.full);
        const arguments = work.arguments[work.arguments_count..][0..given.len];
        const top = work.heap.top;
        for (given, arguments) |value, *argument| {
            argument.* = values.copy(heap, value, &work.heap) catch |failure| switch (failure) {
                error.HeapFull => {
                    work.heap.top = top;
                    return work.stop(.full);
                },
                else => return failure,
            };
        }
        work.arguments_count += @intCast(given.len);
        work.calls[work.calls_count] = .{ .routine = routine, .arguments = arguments };
        work.calls_count += 1;
    }
};

/// The bytes of memory a preview of `linked`'s options needs.
pub fn memory_bytes(linked: *const Linked) u64 {
    var carver: Carver = .counting_only;
    _ = State.carve(&carver, linked);
    _ = Work.carve(&carver, linked);
    assert(carver.used > 0);
    return carver.used;
}

/// What a pick of the option at `place` of the menu that waits would call, a greyed one's too,
/// as if it could be picked: worked out in `memory`, `memory_bytes` long. On an error, one that
/// the pick would meet too, the story is as it was, and its run goes on.
pub fn of_option(
    story: *Story,
    place: u32,
    memory: []align(story_module.alignment_max) u8,
) Error!Preview {
    const run = &story.run;
    if (run.stepping) return error.EventInStep;
    if (!story.state.running) return error.NoRun;
    if (run.use_waiting) return error.UseWaiting;
    if (!run.waiting or run.picked != run_module.none) return error.NoMenu;
    if (place >= run.offered_count) return error.NoSuchOption;
    if (story.state.pick == limits.picks_per_story_max) return error.PickLimit;
    assert(memory.len >= memory_bytes(story.linked));
    assert(run.mode == .step and run.preview == null);
    var carver: Carver = .init(memory);
    var copy: State = .carve(&carver, story.linked);
    copy.copy_from(&story.state);
    var work: Work = .carve(&carver, story.linked);
    const record = run.offered[place].option;
    const end = try run_on_copy(story, record, copy, &work);
    return .{ .calls = work.calls[0..work.calls_count], .end = end, .heap = work.heap };
}

/// Runs option `record`'s rows on `copy` in the place of the story's state, above the frames
/// that wait, and gives back all it changed of the run.
fn run_on_copy(story: *Story, record: u32, copy: State, work: *Work) Error!End {
    const run = &story.run;
    const kept_state = story.state;
    const kept_place = run.place;
    const kept_top = run.heap.top;
    const kept_frames = run.frames_count;
    assert(run.frames_floor == 0 and run.settings_count == 0);
    story.state = copy;
    run.mode = .preview;
    run.preview = work;
    run.frames_floor = kept_frames;
    defer {
        story.state = kept_state;
        run.mode = .step;
        run.preview = null;
        run.place = kept_place;
        run.heap.top = kept_top;
        run.frames_count = kept_frames;
        run.frames_floor = 0;
    }
    const state = &story.state;
    // As a pick counts (§8.5.6.3), but for the notice.
    state.pick += 1;
    const visit = state.visit_of(story.places.option_areas[record]);
    state.options[record].take(visit, state.pick);
    const option = story.linked.tables.options[record];
    const done = rows.play_rows(story, .option, record, option.rows) catch |failure| {
        if (failure == error.PreviewStopped) return work.stopped.?;
        return failure;
    };
    return switch (done) {
        .next => .rows_ended,
        .finished => .finished,
        // A move, an `ask` and a waiting use stop it, and no refusal runs.
        .moved, .waits, .refused => unreachable,
    };
}
