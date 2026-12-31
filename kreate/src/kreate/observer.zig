//! What a dev console is told of a story that a game plays (spec §11.3.8): each of the host's
//! calls that acted, each step, and each extern the host answered, as they happen and by
//! whoever made them. A story without an observer, a release build's, checks one pointer a
//! call.

const runtime = @import("runtime");
const run_module = @import("run.zig");
const events = @import("events.zig");
const story_module = @import("story.zig");

const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Story = story_module.Story;

pub const Observer = struct {
    context: *anyopaque,
    /// Told after what `notice` names, but for `reload`. It acts on nothing: the story may be
    /// within a step. What a notice points to holds until it returns.
    observe: *const fn (context: *anyopaque, story: *Story, notice: Notice) void,
};

pub const Notice = union(enum) {
    start: struct { area: u32, settings: []const run_module.Setting, heap: *const Heap },
    /// An event that was taken: not one refused as busy, dropped or of unknown settings.
    /// A bark's lines are the run's `bark`.
    send: struct {
        kind: events.Kind,
        /// By its path or its handle.
        actor: ?[]const u8,
        item: ?[]const u8,
        sending: *const events.Sending,
        sent: events.Sent,
    },
    /// The option's place in the menu, which is still the story's.
    pick: u32,
    @"resume",
    stop,
    level: ?[]const u8,
    /// Within a step it is the host's, from an extern routine.
    set: struct { path: []const u8, value: Value, heap: *const Heap },
    seen: []const u8,
    seed: i32,
    reset: []const []const u8,
    load,
    /// The path of a data file whose document was replaced.
    set_data: []const u8,
    /// Of a replaced data file that was given its translations, or none.
    translate_data: []const u8,
    clear_data: []const u8,
    /// The code of the language the story now prints in, or null for the source's.
    language: ?[]const u8,
    /// Before the story is swapped for another link's: the last notice that sees this one.
    reload,
    /// Its lines are the run's `output`.
    step: run_module.Step,
    /// A run-time error stopped the run: `Story.fault` says where.
    failed: story_module.Error,
    /// A bound extern function gave `result`, in a step, a trial run or a menu.
    function: struct { function: u32, arguments: []const Value, result: Value, heap: *const Heap },
    /// A bound extern routine is used: before the host's call.
    routine: struct { routine: u32, arguments: []const Value, heap: *const Heap },
};
