//! The host's side of a story (spec §11.1.5, §11.3.3): the extern functions it binds, each
//! by its record in the linked story's functions. An unbound one gives its fallback. Which
//! are bound is asked once, at init, so a story's bindings never change while it plays.
//! The bindings `kreate bind --zig` writes (M5.1) are made on this.

const runtime = @import("runtime");

const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Error = runtime.evaluate.Error;

pub const Host = struct {
    context: ?*anyopaque = null,
    /// Whether the host binds the extern function of this record.
    binds_function: ?*const fn (context: ?*anyopaque, function: u32) bool = null,
    /// A bound extern function's value for `arguments`, which change nothing (§4.4.7.1).
    /// A text or set, given or returned, has its words in `heap` (`Heap.add_text`).
    call_function: ?*const fn (
        context: ?*anyopaque,
        function: u32,
        arguments: []const Value,
        heap: *Heap,
    ) Error!Value = null,

    /// A host that binds nothing: every extern gives its fallback.
    pub const unbound: Host = .{};
};
