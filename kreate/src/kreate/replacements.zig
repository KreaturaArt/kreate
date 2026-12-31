//! The host's data replacements (spec §3.6.9, §11.1.9): a document in the place of a data
//! file's own, until the host replaces it again or clears it. It is configuration, not state
//! (§8.1): a save holds none, and a load keeps those of the story it loads into.
//!
//! What the state holds of the file's data stands for its path, as in a save: it is found
//! again in the new document. Where the path is gone, it goes as a load drops it (decision
//! 54): a variable takes its starting value, a waiting use is dropped with the asks around
//! it, and a queued event isn't sent. Either all of that happens or, on an error, nothing.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const story_module = @import("story.zig");
const state_module = @import("state.zig");
const run_module = @import("run.zig");
const events = @import("events.zig");
const loads = @import("loads.zig");
const rows = @import("rows.zig");

const values = runtime.values;
const Value = values.Value;
const Heap = values.Heap;
const Read = compiler.story_data.Read;
const story_replacement = compiler.story_replacement;
const Story = story_module.Story;
const none = std.math.maxInt(u32);

/// What held data the replacement no longer has, and so was dropped.
pub const Lost = union(enum) {
    /// The variable of this record took its starting value, or an area's, whose starting
    /// value can't be worked out, holds none until its next visit.
    variable: u32,
    /// The use that waited in the rows of this cue or option.
    use: run_module.Place,
    /// A queued event with such a setting.
    event: events.Event,
};

pub const Replaced = struct {
    /// What was dropped, as many as the caller's buffer holds, and how many were.
    lost: []const Lost,
    lost_count: u32,
};

pub const Error = error{
    /// The document breaks its schema or the story (§3.6.9): the diagnostic says why, and the
    /// one before stays.
    DataInvalid,
    /// A pick or a `resume` waits for its step: replace the file after it.
    StepPending,
} || story_module.Error;

/// The bytes of memory a replacement of `bytes` bytes needs.
// lint: allow recursion: it calls the compiler's `memory_bytes`, not itself.
pub fn memory_bytes(bytes: u64) u64 {
    return story_replacement.memory_bytes(bytes);
}

/// Puts `bytes`, copied into `memory`, in the place of the data file at `path`.
pub fn set(
    story: *Story,
    path: []const u8,
    bytes: []const u8,
    memory: []align(story_module.alignment_max) u8,
    diagnostic: *kreate_data.Diagnostic,
    lost: []Lost,
) Error!Replaced {
    const next = try read_next(story, path, bytes, memory, diagnostic);
    return put(story, &next, lost);
}

/// A document that is to take the place of a data file's.
pub const Next = struct { data_file: u32, read: Read };

/// Reads `bytes` for the data file at `path`, into `memory`, for `put`: nothing changes yet.
pub fn read_next(
    story: *const Story,
    path: []const u8,
    bytes: []const u8,
    memory: []align(story_module.alignment_max) u8,
    diagnostic: *kreate_data.Diagnostic,
) Error!Next {
    const data_file = try find_file(story, path);
    assert(memory.len >= memory_bytes(bytes.len));
    // The replacement before is read until the new one stands.
    assert(!overlap(memory, story.documents[data_file].?.document.source));
    const linked = story.linked;
    return .{
        .data_file = data_file,
        .read = try story_replacement.read(linked, data_file, bytes, memory, diagnostic),
    };
}

pub const TranslateError = error{
    /// The file is the shipped one, whose texts the language packs have.
    DataNotReplaced,
    /// A pick or a `resume` waits for its step: translate the file after it.
    StepPending,
} || compiler.data_pack.FileFault || story_module.Error;

/// Gives the replaced data file at `path` the translations of `packs`: all of them, or none
/// when one isn't of its document.
pub fn translate(
    story: *Story,
    path: []const u8,
    packs: compiler.replaced_texts.DataPacks,
) TranslateError!void {
    const data_file = find_file(story, path) catch |failure| switch (failure) {
        // It reads no document.
        error.DataInvalid => unreachable,
        else => |other| return other,
    };
    if (!is_replaced(story, data_file)) return error.DataNotReplaced;
    const document_path = compiler.replaced_texts.path_of(story.linked, data_file);
    for (packs) |pack| try pack.check_file(document_path, &story.documents[data_file].?);
    story.data_packs[data_file] = packs;
    loads.collect_again(story);
}

/// Puts the shipped document of the data file at `path` in its place again.
pub fn clear(story: *Story, path: []const u8, lost: []Lost) Error!Replaced {
    const data_file = try find_file(story, path);
    if (!is_replaced(story, data_file)) return .{ .lost = &.{}, .lost_count = 0 };
    const shipped = story.linked.documents.reads[data_file].?;
    return put(story, &.{ .data_file = data_file, .read = shipped }, lost);
}

/// The data file at `path`, between steps.
fn find_file(story: *const Story, path: []const u8) Error!u32 {
    if (story.run.stepping) return error.EventInStep;
    if (story.run.picked != none or story.run.resumed) return error.StepPending;
    const target = compiler.story_resolve.find_path(&story.linked.tree, path) orelse
        return error.UnknownPath;
    if (target.kind != .data_file) return error.UnknownPath;
    assert(target.index < story.documents.len);
    return target.index;
}

/// Whether the host replaced the data file.
pub fn is_replaced(story: *const Story, data_file: u32) bool {
    const shipped = &story.linked.documents.reads[data_file].?;
    return story.documents[data_file].?.document.nodes.ptr != shipped.document.nodes.ptr;
}

pub fn any_replaced(story: *const Story) bool {
    for (0..story.documents.len) |data_file| {
        if (is_replaced(story, @intCast(data_file))) return true;
    }
    return false;
}

fn overlap(left: []const u8, right: []const u8) bool {
    const left_start = @intFromPtr(left.ptr);
    const right_start = @intFromPtr(right.ptr);
    return left_start < right_start + right.len and right_start < left_start + left.len;
}

/// Puts `next` in the place of its data file's document, and moves what the state holds of
/// that across.
pub fn put(story: *Story, next: *const Next, lost: []Lost) Error!Replaced {
    const data_file = next.data_file;
    const before = story.documents[data_file].?;
    story.documents[data_file] = next.read;
    story.starting.replaced = any_replaced(story);
    // The translations are of the document before.
    const packs_before = story.data_packs[data_file];
    story.data_packs[data_file] = &.{};
    const moving: Moving = .{
        .data_file = data_file,
        .from = &before,
        .into = &story.documents[data_file].?,
    };
    check_starting_values(story, &moving) catch |failure| {
        story.documents[data_file] = before;
        story.data_packs[data_file] = packs_before;
        story.starting.replaced = any_replaced(story);
        return failure;
    };
    var losses: Losses = .{ .lost = lost };
    move_variables(story, &moving, &losses);
    move_use(story, &moving, &losses);
    move_queue(story, &moving, &losses);
    loads.collect_again(story);
    const listed = @min(losses.count, lost.len);
    return .{ .lost = lost[0..listed], .lost_count = losses.count };
}

const Losses = struct {
    lost: []Lost,
    count: u32 = 0,

    fn add(losses: *Losses, item: Lost) void {
        if (losses.count < losses.lost.len) losses.lost[losses.count] = item;
        losses.count += 1;
    }
};

/// A data file's document that another takes the place of.
const Moving = struct {
    data_file: u32,
    from: *const Read,
    into: *const Read,

    /// `value` in the new document: the same path there, or null if it is gone. The schema
    /// stays, so its type does.
    fn move(moving: *const Moving, value: Value) ?Value {
        var node = switch (value) {
            .data, .plural => |node| node,
            else => return value,
        };
        if (node.data_file != moving.data_file) return value;
        const find_same = compiler.story_node_paths.find_same;
        node.node = find_same(moving.from, node.node, node.type, moving.into) orelse return null;
        return if (value == .data) .{ .data = node } else .{ .plural = node };
    }
};

/// Every folder's and character's variable that loses its value has a starting value on the
/// data as it is now, which its host gets an error for if not (§13.3.10). It reads no state,
/// so nothing changes yet.
fn check_starting_values(story: *Story, moving: *const Moving) Error!void {
    const state = &story.state;
    for (state.values, state.held, 0..) |value, held, record| {
        if (!held or is_area_variable(story, @intCast(record))) continue;
        if (moving.move(value) != null) continue;
        var heap = heap_above(story);
        const started = try story.starting_value(@intCast(record), &heap);
        const kind = story.linked.variable_kinds[record];
        if (kind != .unknown and kind != state_module.kind_of(started)) return error.TypeMismatch;
    }
}

/// Each variable that held data of the file holds it where it stands now, or its starting
/// value: a folder's and a character's first, as an area's may read them.
fn move_variables(story: *Story, moving: *const Moving, losses: *Losses) void {
    const state = &story.state;
    var areas_lost = false;
    for (state.values, state.held, 0..) |*value, *held, record| {
        if (!held.*) continue;
        if (moving.move(value.*)) |moved| {
            value.* = moved;
            continue;
        }
        losses.add(.{ .variable = @intCast(record) });
        held.* = false;
        if (is_area_variable(story, @intCast(record))) {
            areas_lost = true;
            continue;
        }
        var heap = heap_above(story);
        // `check_starting_values` worked it out, and it reads no state.
        const started = story.starting_value(@intCast(record), &heap) catch unreachable;
        const kinds = story.linked.variable_kinds;
        state.store(kinds, @intCast(record), started, &heap) catch unreachable;
    }
    if (areas_lost) loads.start_area_values(story);
}

/// The evaluator's heap past the words that a waiting `ask` or use keeps.
fn heap_above(story: *const Story) Heap {
    assert(story.run.heap.words.ptr == story.starting.buffers.heap.ptr);
    return .{ .words = story.run.heap.words, .top = story.run.heap.top };
}

fn is_area_variable(story: *const Story, record: u32) bool {
    const tree = &story.linked.tree;
    const variable = story.linked.tables.variables[record];
    const scope = tree.declarations[variable.declaration.to_int()].scope;
    return scope != none and tree.declarations[scope].kind == .area;
}

/// The arguments of the use that waits: with one gone it is dropped, as a load drops it.
fn move_use(story: *Story, moving: *const Moving, losses: *Losses) void {
    const run = &story.run;
    if (!run.use_waiting) return;
    assert(!run.resumed and run.frames_count > 0);
    for (run.use_arguments[0..run.use_arguments_count]) |*argument| {
        argument.* = moving.move(argument.*) orelse {
            const frame = run.frames[run.frames_count - 1];
            losses.add(.{ .use = rows.place_of(&frame) });
            return loads.drop_frames(story);
        };
    }
}

/// The queued events' settings: an event with one gone is dropped.
fn move_queue(story: *Story, moving: *const Moving, losses: *Losses) void {
    const run = &story.run;
    var at: u32 = 0;
    for (0..limits.queued_events_max) |_| {
        if (at == run.queue_count) break;
        const queued = run.queue[at];
        const settings = run.queue_settings[queued.settings.start..][0..queued.settings.count];
        const kept = for (settings) |*setting| {
            setting.value = moving.move(setting.value) orelse break false;
        } else true;
        if (kept) {
            at += 1;
            continue;
        }
        losses.add(.{ .event = queued.event });
        events.drop_queued(story, at, 1);
    }
    assert(at == run.queue_count);
}
