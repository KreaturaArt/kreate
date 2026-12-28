//! Routines that use each other (spec §4.5.3): none uses itself, directly or through others
//! (§13.2.4.3), and no chain of uses is deeper than `limits.routine_depth_max` (§13.1).
//!
//! The uses between routines form a graph, kept by caller in a compressed table. A walk with
//! an explicit stack visits each routine once: a routine met again while it is on the stack
//! closes a cycle, and a routine's depth is one more than the deepest of the routines it uses.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_names = @import("unit_names.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");

const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;

const State = enum(u8) { unvisited, on_stack, done };

const Frame = struct {
    routine: u32,
    /// Its next use to follow, in `uses`.
    next: u32,
};

const Buffers = struct {
    /// Each declaration's uses: `uses[use_starts[d]..use_starts[d + 1]]`.
    use_starts: []u32,
    uses: []u32,
    states: []State,
    /// The longest chain of uses from each routine, itself counted.
    depths: []u32,
    /// Whether another routine uses it.
    used: []bool,
    /// Whether it closed a cycle, reported once.
    cycled: []bool,
    stack: []Frame,

    fn carve(carver: *Carver, declarations: u32, references: u32) Buffers {
        const buffers: Buffers = .{
            .use_starts = carver.take(u32, declarations + 1),
            .uses = carver.take(u32, references),
            .states = carver.take(State, declarations),
            .depths = carver.take(u32, declarations),
            .used = carver.take(bool, declarations),
            .cycled = carver.take(bool, declarations),
            .stack = carver.take(Frame, declarations),
        };
        assert(carver.counting or buffers.use_starts.len == declarations + 1);
        return buffers;
    }
};

/// The bytes of memory `check` needs for a tree of `declarations` and `resolutions`.
pub fn memory_bytes(declarations: u32, resolutions: u32) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, declarations, resolutions);
    assert(carver.used > 0);
    return carver.used;
}

/// Reports each routine that uses itself, and each chain of uses that is too deep, in
/// `memory`, `memory_bytes` long for the tree's declarations and the resolutions.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) void {
    const declarations: u32 = @intCast(tree.declarations.len);
    assert(memory.len >= memory_bytes(declarations, @intCast(resolved.resolutions.len)));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, declarations, @intCast(resolved.resolutions.len));
    add_uses(imported, tree, resolved, buffers);
    @memset(buffers.states, .unvisited);
    @memset(buffers.depths, 0);
    @memset(buffers.cycled, false);
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .routine) continue;
        if (buffers.states[index] != .unvisited) continue;
        walk(imported, tree, buffers, @intCast(index), sink);
    }
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .routine) continue;
        // A routine another uses is deeper in that one's chain, reported there.
        if (buffers.used[index] or buffers.depths[index] <= limits.routine_depth_max) continue;
        report(imported, tree, sink, @intCast(index), buffers.depths[index]);
    }
}

/// Each use of a routine in a routine's rows, by the routine it stands in.
fn add_uses(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    buffers: Buffers,
) void {
    @memset(buffers.use_starts, 0);
    @memset(buffers.used, false);
    // Counted, each caller's count in the slot after its own, then summed into starts.
    for (0..2) |pass| {
        for (0..imported.units.len) |unit_index| {
            const unit = imported.unit(@intCast(unit_index));
            for (unit.references, 0..) |reference, local| {
                const form = reference.form_of();
                if (form != .use and form != .branch_use) continue;
                if (reference.scope.is_none()) continue;
                const scope = reference.scope.to_int();
                const caller = tree.story_declaration(@intCast(unit_index), scope);
                if (tree.declarations[caller].kind != .routine) continue;
                const found = resolved.resolution(@intCast(unit_index), @intCast(local));
                if (found.kind != .declaration) continue;
                if (tree.declarations[found.index].kind != .routine) continue;
                if (pass == 0) {
                    buffers.use_starts[caller + 1] += 1;
                } else {
                    buffers.uses[buffers.use_starts[caller]] = found.index;
                    buffers.use_starts[caller] += 1;
                    buffers.used[found.index] = true;
                }
            }
        }
        if (pass == 0) {
            for (1..buffers.use_starts.len) |index| {
                buffers.use_starts[index] += buffers.use_starts[index - 1];
            }
        } else {
            // Filling moved each start to the next one's: shift them back.
            var index = buffers.use_starts.len - 1;
            while (index > 0) : (index -= 1) {
                buffers.use_starts[index] = buffers.use_starts[index - 1];
            }
            buffers.use_starts[0] = 0;
        }
    }
    assert(buffers.use_starts[buffers.use_starts.len - 1] <= buffers.uses.len);
}

/// Visits every routine `start` reaches, depth first, with an explicit stack.
fn walk(
    imported: *const Imported,
    tree: *const Tree,
    buffers: Buffers,
    start: u32,
    sink: *Sink,
) void {
    assert(buffers.states[start] == .unvisited);
    var count: u32 = 1;
    buffers.stack[0] = .{ .routine = start, .next = buffers.use_starts[start] };
    buffers.states[start] = .on_stack;
    while (count > 0) {
        const frame = &buffers.stack[count - 1];
        if (frame.next == buffers.use_starts[frame.routine + 1]) {
            buffers.depths[frame.routine] = depth_of(buffers, frame.routine);
            buffers.states[frame.routine] = .done;
            count -= 1;
            continue;
        }
        const used = buffers.uses[frame.next];
        frame.next += 1;
        switch (buffers.states[used]) {
            .done => {},
            .on_stack => if (!buffers.cycled[used]) {
                buffers.cycled[used] = true;
                report_cycle(imported, tree, sink, used);
            },
            .unvisited => {
                // A routine is on the stack once at most.
                assert(count < buffers.stack.len);
                buffers.stack[count] = .{ .routine = used, .next = buffers.use_starts[used] };
                buffers.states[used] = .on_stack;
                count += 1;
            },
        }
    }
}

/// One more than the deepest routine `routine` uses, of those done: one still on the stack
/// closes a cycle, reported already.
fn depth_of(buffers: Buffers, routine: u32) u32 {
    var deepest: u32 = 0;
    for (buffers.uses[buffers.use_starts[routine]..buffers.use_starts[routine + 1]]) |used| {
        if (buffers.states[used] == .done) deepest = @max(deepest, buffers.depths[used]);
    }
    assert(deepest < buffers.depths.len + 1);
    return deepest + 1;
}

/// `'weigh' uses itself, directly or through the routines it uses`, at its declaration.
fn report_cycle(imported: *const Imported, tree: *const Tree, sink: *Sink, routine: u32) void {
    const declaration = tree.declarations[routine];
    assert(declaration.kind == .routine);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", tree.strings.get(declaration.name)) catch unreachable;
    writer.writeAll(" uses itself, directly or through the routines it uses") catch unreachable;
    const path = imported.listing.files[declaration.file].path;
    sink.add(path, .placement, declaration.place, writer.buffered());
}

/// `'a' starts a chain of 9 routines, and routines nest 8 deep at most`.
fn report(
    imported: *const Imported,
    tree: *const Tree,
    sink: *Sink,
    routine: u32,
    depth: u32,
) void {
    const declaration = tree.declarations[routine];
    assert(depth > limits.routine_depth_max);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", tree.strings.get(declaration.name)) catch unreachable;
    writer.print(" starts a chain of {d} routines, and routines nest {d} deep at most", .{
        depth,
        limits.routine_depth_max,
    }) catch unreachable;
    const path = imported.listing.files[declaration.file].path;
    sink.add(path, .limit, declaration.place, writer.buffered());
}
