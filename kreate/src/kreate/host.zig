//! The host's side of a story (spec §11.1.5, §11.3.3): the extern functions and routines it
//! binds, each by its record in the linked story's tables. An unbound function gives its
//! fallback; an unbound routine runs its rows, or does nothing. Which are bound is asked at
//! init, and again when the host calls `Story.bind`, so a story's bindings never change
//! within a step. The bindings `kreate bind --zig` writes (M5.1) are made on this.

const runtime = @import("runtime");
const story_module = @import("story.zig");

const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Error = runtime.evaluate.Error;
const Story = story_module.Story;

pub const Host = struct {
    context: ?*anyopaque = null,
    /// Whether the host binds the extern function of this record.
    binds_function: ?*const fn (context: ?*anyopaque, function: u32) bool = null,
    /// A bound extern function's value for `arguments`, which change nothing (§4.4.7.1), or
    /// null where the host gives none for them: then its fallback runs, as for an unbound
    /// one. A text or set, given or returned, has its words in `heap` (`Heap.add_text`).
    call_function: ?*const fn (
        context: ?*anyopaque,
        function: u32,
        arguments: []const Value,
        heap: *Heap,
    ) Error!?Value = null,
    /// Whether the host binds the extern routine of this record.
    binds_routine: ?*const fn (context: ?*anyopaque, routine: u32) bool = null,
    /// A use of a bound extern routine: it returns nothing, and may set variables of `story`
    /// (`Story.set_value`), which the next row reads (§11.1.5). A text or set given has its
    /// words in `heap`.
    call_routine: ?*const fn (
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void = null,

    /// Whether a bound routine that doesn't wait still runs its rows after the host's call:
    /// the story-test runner records every use and plays the fallback too (§11.2.1).
    runs_rows: bool = false,

    /// A host that binds nothing: every extern gives its fallback.
    pub const unbound: Host = .{};
};
