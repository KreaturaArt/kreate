//! A story a host plays (spec §11.3): a linked story and its state, in one block of memory
//! the host gives at init, sized by the story (`memory_bytes`). Nothing allocates after it.
//!
//! So far a new story state (§4.2.1): every folder's and character's variable at its
//! starting value, worked out on the data as it ships; an area's variables wait for its
//! first visit. Its environment (environment.zig) works out code on that state.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const places_module = @import("places.zig");
const streams = @import("streams.zig");
const host_module = @import("host.zig");

const values = runtime.values;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Linked = compiler.story_linked.Linked;
const Tree = compiler.story_tree.Tree;
const Carver = compiler.memory_carver.Carver;
const StartingEnv = compiler.story_starting.Env;
const State = state_module.State;
const Places = places_module.Places;
const Path = places_module.Path;
pub const Host = host_module.Host;
const none = state_module.none;

pub const alignment_max = compiler.memory_carver.alignment_max;

pub const Error = evaluate.Error || state_module.Error;

pub const Story = struct {
    linked: *const Linked,
    /// What a starting value reads: data, items, enums and functions, never the state.
    starting: StartingEnv,
    state: State,
    places: Places,
    host: Host,
    /// Whether the host binds each function: always false but for extern ones it binds.
    functions_bound: []bool,

    /// The bytes of memory `init` needs for `linked`.
    pub fn memory_bytes(linked: *const Linked) u64 {
        var carver: Carver = .counting_only;
        _ = carver.take_aligned_bytes(compiler.story_starting.memory_bytes(&linked.tree));
        _ = State.carve(&carver, linked);
        _ = Places.carve(&carver, linked);
        _ = carver.take(bool, linked.tables.functions.len);
        assert(carver.used > 0);
        return carver.used;
    }

    /// A new story state for `linked`, in `memory`, `memory_bytes(linked)` long, bound to
    /// `host`, its streams seeded with 0. A starting value that fails, as data can make one
    /// (§13.3.10), fails the init.
    pub fn init(
        linked: *const Linked,
        memory: []align(alignment_max) u8,
        host: Host,
    ) Error!Story {
        assert(memory.len >= memory_bytes(linked));
        assert(linked.variable_kinds.len == linked.tables.variables.len);
        var carver: Carver = .init(memory);
        const starting_bytes = compiler.story_starting.memory_bytes(&linked.tree);
        const starting_memory = carver.take_aligned_bytes(starting_bytes);
        var story: Story = .{
            .linked = linked,
            .starting = .init(linked, starting_memory),
            .state = .carve(&carver, linked),
            .places = .carve(&carver, linked),
            .host = host,
            .functions_bound = carver.take(bool, linked.tables.functions.len),
        };
        assert(carver.used <= memory.len);
        for (linked.tables.functions, story.functions_bound, 0..) |function, *bound, record| {
            const binds = host.binds_function orelse {
                bound.* = false;
                continue;
            };
            bound.* = function.flags.@"extern" and binds(host.context, @intCast(record));
        }
        const any_bound = std.mem.indexOfScalar(bool, story.functions_bound, true) != null;
        assert(host.call_function != null or !any_bound);
        story.seed(0);
        try story.start_values();
        return story;
    }

    /// Seeds every random stream from `seed` and its area's path (§8.13.2).
    pub fn seed(story: *Story, seed_value: i32) void {
        const tree = &story.linked.tree;
        for (story.linked.tables.areas, story.state.streams) |area, *stream| {
            const path: Path = .of(tree, area.declaration.to_int());
            var buffer: [Path.bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            path.write(tree, &writer) catch unreachable;
            stream.* = streams.seeded(seed_value, writer.buffered());
        }
    }

    /// Every folder's and character's variable at its starting value (§4.2.1).
    fn start_values(story: *Story) Error!void {
        const tree = &story.linked.tree;
        const variables = story.linked.tables.variables;
        for (variables, 0..) |variable, record| {
            const declaration = tree.declarations[variable.declaration.to_int()];
            if (declaration.scope != none and
                tree.declarations[declaration.scope].kind != .character) continue;
            var heap: Heap = .{ .words = story.starting.buffers.heap };
            var evaluator: evaluate.Evaluator(StartingEnv) = .init(
                &story.starting,
                &heap,
                story.starting.buffers.stack,
                story.starting.buffers.ends,
                limits.evaluation_steps_per_starting_value_max,
            );
            const range: evaluate.Range = .{
                .start = variable.value.start,
                .count = variable.value.count,
            };
            const value = try evaluator.run(range);
            const kinds = story.linked.variable_kinds;
            try story.state.store(kinds, @intCast(record), value, &heap);
        }
    }

    /// The value of the variable at `path` (§11.1.4): `coins`, `customer.who`,
    /// `mara.trust`; null if no variable is there, or an area's holds none yet.
    pub fn get_value(story: *const Story, path: []const u8) ?Value {
        const variable = story.find_variable(path) orelse return null;
        if (!story.state.held[variable]) return null;
        return story.state.values[variable];
    }

    /// The bytes of a text that `get_value` gave.
    pub fn text_of(story: *const Story, value: Value) []const u8 {
        const heap = story.state.words_heap();
        return heap.text_bytes(value.text);
    }

    /// The variable record at `path`: each name but the last is a folder, an area or a
    /// character, looked up from the root.
    pub fn find_variable(story: *const Story, path: []const u8) ?u32 {
        const tree = &story.linked.tree;
        var namespace = tree.folder_namespace(0);
        var names = std.mem.splitScalar(u8, path, '.');
        var found: ?u32 = null;
        var steps: u32 = 0;
        while (names.next()) |name| : (steps += 1) {
            if (steps == limits.folder_depth_max + 2) return null;
            if (found) |declaration| {
                const kind = tree.declarations[declaration].kind;
                if (kind != .area and kind != .character) return null;
                namespace = tree.declaration_namespace(declaration);
                found = null;
            }
            const id = tree.find_string(name) orelse return null;
            const target = tree.find(namespace, id) orelse return null;
            switch (target.kind) {
                .folder => namespace = tree.folder_namespace(target.index),
                .declaration => found = target.index,
                .data_file => return null,
            }
        }
        const declaration = found orelse return null;
        if (tree.declarations[declaration].kind != .variable) return null;
        return story.starting.buffers.records[declaration];
    }
};
