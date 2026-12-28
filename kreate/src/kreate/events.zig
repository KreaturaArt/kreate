//! Events and dispatch (spec §8.7, §8.9.3): `happen(item)` finds the `on` line that answers
//! it, and the first area of the line that would play a cue, by a trial run, starts a run.
//!
//! The answer line is the loaded level's, else the root's: a line in a level folder applies
//! while that level is loaded, and a root line when the level has none for the item. Of
//! those, the most specific matching line answers alone: keyed with the item, then with its
//! enum, then without a key. The level isn't state (§8.1). Actor events (`talk`, `near`,
//! `enter`, `use`) and the lines a level gives a character come with M4.2.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const story_module = @import("story.zig");
const run_module = @import("run.zig");
const trials = @import("trials.zig");
const rows = @import("rows.zig");

const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Target = core.code.Target;
const Tree = compiler.story_tree.Tree;
const Answer = compiler.unit.unit_tables.Answer;
const Event = compiler.story_resolve.Event;
const Story = story_module.Story;
const Error = run_module.Error;
const Setting = run_module.Setting;
const none = state_module.none;

/// What sending an event did (§8.7.6).
pub const Sent = enum {
    /// A run started in an area of the answer line.
    started,
    /// A bark area of the line played a cue (§8.8).
    barked,
    /// A run is active: the event waits until it ends (§8.7.5).
    queued,
    /// A run is active, and the event was sent with `drop_if_busy`.
    dropped,
    /// No line matches, or no area of the line would play.
    unanswered,
    /// A run is active, and the queue is full.
    busy,
    /// No item has the name, or a setting names no variable of an area of the line, or
    /// gives one a value of another type (§8.7.7).
    unknown,
};

/// `name = value` of an event's settings: the variable's name in each area of the line,
/// and its value, whose text or set has its words in the event's heap.
pub const EventSetting = struct { name: []const u8, value: Value };

/// Names the loaded level (§8.9.1): a subfolder of the root, or none for null.
pub fn set_level(story: *Story, path: ?[]const u8) Error!void {
    const name = path orelse {
        story.level = none;
        return;
    };
    const tree = &story.linked.tree;
    const id = tree.find_string(name) orelse return error.UnknownPath;
    const target = tree.find(tree.folder_namespace(0), id) orelse return error.UnknownPath;
    if (target.kind != .folder) return error.UnknownPath;
    assert(tree.folders[target.index].parent == 0);
    story.level = target.index;
}

/// Sends `happen(item)` (§8.7, §11.1.2), the item by its name, with `given` settings whose
/// texts and sets have their words in `heap`.
pub fn happen(
    story: *Story,
    item_name: []const u8,
    given: []const EventSetting,
    heap: *const Heap,
) Error!Sent {
    if (story.run.stepping) return error.EventInStep;
    story.run.bark.clear();
    const item = story.find_item(item_name) orelse return .unknown;
    if (given.len > limits.settings_per_event_max) return .unknown;
    const line = find_line(story, item);
    if (line == none) return .unanswered;
    if (!settings_fit(story, line, given)) return .unknown;
    // A bark plays at once, during a run too (§8.7.5).
    if (story.state.running and !is_bark_line(story, line)) return error.RunActive;
    return answer(story, line, given, heap);
}

/// Whether `line` names bark areas (§4.11.4): its first area tells.
fn is_bark_line(story: *const Story, line: u32) bool {
    var areas: LineAreas = undefined;
    const first = line_areas(story, line, &areas)[0];
    return story.linked.tables.areas[first].flags.bark;
}

/// The first area of `line` that would play a cue barks, or starts a run, with the
/// settings.
fn answer(story: *Story, line: u32, given: []const EventSetting, heap: *const Heap) Error!Sent {
    var buffer: [limits.settings_per_event_max]Setting = undefined;
    var areas: LineAreas = undefined;
    for (line_areas(story, line, &areas)) |area| {
        const settings = area_settings(story, area, given, &buffer).?;
        if (!try trials.would_play(story, area, settings, heap)) continue;
        if (story.linked.tables.areas[area].flags.bark) {
            try bark(story, area, settings, heap);
            return .barked;
        }
        try run_module.start(story, area, settings, heap);
        return .started;
    }
    return .unanswered;
}

/// A bark (§8.8.1): a new visit of `area`, with `settings`, and one cue, its rows above
/// the run's frames, its lines in `run.bark`. The current area and what waits stay.
fn bark(story: *Story, area: u32, settings: []const Setting, heap: *const Heap) Error!void {
    const run = &story.run;
    const state = &story.state;
    assert(run.mode == .step and run.frames_floor == 0);
    const kept_area = state.area;
    const kept_top = run.heap.top;
    const kept_frames = run.frames_count;
    run.mode = .bark;
    run.frames_floor = kept_frames;
    defer {
        state.area = kept_area;
        run.heap.top = kept_top;
        run.frames_count = kept_frames;
        run.frames_floor = 0;
        run.mode = .step;
    }
    try rows.start_visit(story, area, settings, heap);
    // The trial run found a cue, on the same state.
    const cue = (try run_module.find_cue(story)).?;
    try run_module.play_bark(story, cue);
}

const LineAreas = [limits.areas_per_on_line_max]u32;

/// The records of the areas of answer `line`, in priority order, in `buffer`.
fn line_areas(story: *const Story, line: u32, buffer: *LineAreas) []const u32 {
    const linked = story.linked;
    const areas = linked.tables.answers[line].areas;
    assert(areas.count <= limits.areas_per_on_line_max);
    const references = linked.tables.answer_areas[areas.start..][0..areas.count];
    const records = buffer[0..areas.count];
    for (references, records) |reference, *record| {
        const target = linked.targets[reference.to_int()];
        assert(target.kind == .area);
        record.* = target.index;
    }
    return records;
}

/// Whether every area of `line` declares each variable `given` sets, with a value of its
/// type (§8.7.7).
fn settings_fit(story: *const Story, line: u32, given: []const EventSetting) bool {
    var buffer: [limits.settings_per_event_max]Setting = undefined;
    var areas: LineAreas = undefined;
    for (line_areas(story, line, &areas)) |area| {
        if (area_settings(story, area, given, &buffer) == null) return false;
    }
    return true;
}

/// `given` as settings of `area`'s variables, in `buffer`; null if a name is no variable of
/// the area, a value isn't of its type, or two set one variable.
fn area_settings(
    story: *const Story,
    area: u32,
    given: []const EventSetting,
    buffer: []Setting,
) ?[]const Setting {
    assert(given.len <= buffer.len);
    const linked = story.linked;
    const tree = &linked.tree;
    const record = linked.tables.areas[area];
    const namespace = tree.declaration_namespace(record.declaration.to_int());
    for (given, buffer[0..given.len], 0..) |setting, *into, place| {
        if (setting.value == .reference) return null;
        const id = tree.find_string(setting.name) orelse return null;
        const target = tree.find(namespace, id) orelse return null;
        if (target.kind != .declaration) return null;
        if (tree.declarations[target.index].kind != .variable) return null;
        const variable = story.starting.buffers.records[target.index];
        assert(variable - record.variables.start < record.variables.count);
        const kind = linked.variable_kinds[variable];
        if (kind != .unknown and kind != state_module.kind_of(setting.value)) return null;
        for (buffer[0..place]) |before| if (before.variable == variable) return null;
        into.* = .{ .variable = variable, .value = setting.value };
    }
    return buffer[0..given.len];
}

/// The answer line of `happen(item)`: the loaded level's, else the root's, or `none`.
fn find_line(story: *const Story, item: u32) u32 {
    if (story.level != none) {
        const in_level = best_line(story, item, story.level);
        if (in_level != none) return in_level;
    }
    return best_line(story, item, 0);
}

/// The most specific folder-scope `happen` line of `level` matching `item`, or `none`.
fn best_line(story: *const Story, item: u32, level: u32) u32 {
    const tree = &story.linked.tree;
    var best: u32 = none;
    var best_rank: u32 = 0;
    for (story.linked.tables.answers, 0..) |line, record| {
        const rank = line_rank(story, line, item);
        if (rank <= best_rank) continue;
        const declaration = tree.declarations[line.declaration.to_int()];
        // A character's line answers its actor's events.
        if (declaration.scope != none) continue;
        if (level_of(tree, declaration.folder) != level) continue;
        best = @intCast(record);
        best_rank = rank;
    }
    assert(best == none or best_rank > 0);
    return best;
}

/// How specific `line` matches `happen(item)`: 3 keyed with the item, 2 with its enum, 1
/// without a key, 0 not at all.
fn line_rank(story: *const Story, line: Answer, item: u32) u32 {
    const linked = story.linked;
    const event = linked.targets[line.event.to_int()];
    assert(event.kind == .event);
    if (event.index != @backingInt(Event.happen)) return 0;
    if (line.key.is_none()) return 1;
    const key: Target = linked.targets[line.key.to_int()];
    return switch (key.kind) {
        .item => if (key.index == item) 3 else 0,
        .@"enum" => if (key.index == linked.tree.declarations[item].scope) 2 else 0,
        else => 0,
    };
}

/// The level a folder is in: the subfolder of the root that holds it, or the root, 0.
fn level_of(tree: *const Tree, folder: u32) u32 {
    var current = folder;
    for (0..limits.folder_depth_max + 1) |_| {
        if (current == 0) return 0;
        const parent = tree.folders[current].parent;
        if (parent == 0) return current;
        current = parent;
    }
    unreachable;
}
