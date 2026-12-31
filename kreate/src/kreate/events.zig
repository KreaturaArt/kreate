//! Events and dispatch (spec §8.7, §8.9): an event finds the `on` line that answers it, and
//! the first area of the line that would play a cue, by a trial run, starts a run.
//!
//! `happen(item)` is answered by the loaded level's lines, else by the root's. An event about
//! a character is answered by its own lines, or by the loaded level's alone if the level has
//! any line for it; one about a prop by the prop's lines, whatever level is loaded. Of those,
//! the most specific matching line answers alone: keyed with the item, then with its enum,
//! then without an item. The level isn't state (§8.1).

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
const Range = compiler.unit.unit_tables.Range;
const ReferenceIndex = compiler.unit.ReferenceIndex;
const Story = story_module.Story;
const Error = run_module.Error;
const Setting = run_module.Setting;
const none = state_module.none;
const no_record = compiler.unit.unit_tables.no_record;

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
    /// No actor or item has the name, or the event takes another kind of actor (§8.7.1); or
    /// a setting names no variable of an area of the line, or gives one a value of another
    /// type (§8.7.7).
    unknown,
};

/// `name = value` of an event's settings: the variable's name in each area of the line,
/// and its value, whose text or set has its words in the event's heap.
pub const EventSetting = struct { name: []const u8, value: Value };

/// The five events of §8.7.1.
pub const Kind = compiler.story_resolve.Event;

/// An event and what it is about: the declaration of a character or a prop, and that of an
/// item, each `none` for an event that takes none.
pub const Event = struct {
    kind: Kind,
    actor: u32 = none,
    item: u32 = none,

    pub fn takes_actor(kind: Kind) bool {
        return kind != .happen;
    }

    pub fn takes_item(kind: Kind) bool {
        return kind == .use or kind == .happen;
    }

    /// The event of `kind` about `actor` and `item`; null if it takes another kind of actor.
    pub fn of(tree: *const Tree, kind: Kind, actor: u32, item: u32) ?Event {
        assert((actor != none) == takes_actor(kind));
        assert((item != none) == takes_item(kind));
        if (takes_item(kind)) assert(tree.declarations[item].kind == .item);
        if (takes_actor(kind)) {
            const prop = tree.declarations[actor].kind == .prop;
            assert(prop or tree.declarations[actor].kind == .character);
            if (kind == .near and prop) return null;
            if (kind == .enter and !prop) return null;
        }
        return .{ .kind = kind, .actor = actor, .item = item };
    }
};

const no_heap: Heap = .{ .words = &.{} };

/// What goes with an event (§11.1.2): its settings, whose texts and sets have their words in
/// `heap`, whether it is dropped rather than queued during a run (§8.7.5), and what sent it: a
/// number of the host's own, given back with each line of the run or bark it starts
/// (§12.2.4). It isn't state (§8.1): a load forgets it.
pub const Sending = struct {
    settings: []const EventSetting = &.{},
    heap: *const Heap = &no_heap,
    drop_if_busy: bool = false,
    sender: ?u64 = null,
};

/// An event that waits for the run to end (§8.7.5): its settings in the run's
/// `queue_settings`, their names the tree's, and their words in its `queue_heap`.
pub const Queued = struct { event: Event, settings: Range, words: Range, sender: ?u64 };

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

/// Sends the event of `kind` (§8.7, §11.1.2) about `actor`, by its path or its handle, and
/// `item`, by its name, each null for an event that takes none. During a run, an event that
/// doesn't bark waits, or is dropped with `drop_if_busy`.
pub fn send(
    story: *Story,
    kind: Kind,
    actor: ?[]const u8,
    item: ?[]const u8,
    sending: Sending,
) Error!Sent {
    if (story.run.stepping) return error.EventInStep;
    story.run.bark.clear();
    const given = sending.settings;
    const event = find_event(story, kind, actor, item) orelse return .unknown;
    if (given.len > limits.settings_per_event_max) return .unknown;
    const line = find_line(story, event);
    if (line == none) {
        story.tell(.{ .answered = .{ .event = event, .line = none, .area = null } });
        return .unanswered;
    }
    if (!settings_fit(story, line, given)) return .unknown;
    // A bark plays at once, during a run too (§8.7.5).
    if (story.state.running and !is_bark_line(story, line)) {
        if (sending.drop_if_busy) return .dropped;
        return try enqueue(story, event, sending);
    }
    assert(story.state.running or story.run.queue_count == 0);
    return answer(story, event, line, sending);
}

fn find_event(story: *const Story, kind: Kind, actor: ?[]const u8, item: ?[]const u8) ?Event {
    assert((actor != null) == Event.takes_actor(kind));
    assert((item != null) == Event.takes_item(kind));
    const actor_found = if (actor) |name| find_actor(story, name) orelse return null else none;
    const item_found = if (item) |name| story.find_item(name) orelse return null else none;
    return .of(&story.linked.tree, kind, actor_found, item_found);
}

/// The declaration of the character or prop at the path `name`, else of the actor whose
/// handle it is (§4.10.3).
pub fn find_actor(story: *const Story, name: []const u8) ?u32 {
    if (actor_at(story, name)) |declaration| return declaration;
    const tables = &story.linked.tables;
    const handle = story.linked.tree.find_string(name) orelse return null;
    for (tables.actors) |actor| {
        if (actor.handle != handle) continue;
        if (actor.character == no_record) return actor.declaration.to_int();
        return tables.characters[actor.character].declaration.to_int();
    }
    return null;
}

/// The declaration of the character or prop at `path`: a character without an `actor` too.
pub fn actor_at(story: *const Story, path: []const u8) ?u32 {
    const declaration = story.find_declaration(path) orelse return null;
    return switch (story.linked.tree.declarations[declaration].kind) {
        .character, .prop => declaration,
        else => null,
    };
}

/// `event` with what goes with it waits at the queue's end, its names and words its own: each
/// name a string of the tree, and every value's words fitting the queue's heap.
pub fn enqueue(story: *Story, event: Event, sending: Sending) Error!Sent {
    const given = sending.settings;
    const run = &story.run;
    const tree = &story.linked.tree;
    if (run.queue_count == run.queue.len) return .busy;
    const count = run.queue_count;
    const settings_start = if (count == 0) 0 else end_of(run.queue[count - 1].settings);
    const words_start = run.queue_heap.top;
    const settings = run.queue_settings[settings_start..][0..given.len];
    for (given, settings) |setting, *into| {
        // The settings fit, so each name is a string of the tree, and its value of its
        // variable's type: its words fit the area's.
        const name = tree.strings.get(tree.find_string(setting.name).?);
        const words = words_of(setting.value);
        const start = try run.queue_heap.take(words.count);
        const from = sending.heap.words[words.start..][0..words.count];
        @memcpy(run.queue_heap.words[start..][0..words.count], from);
        into.* = .{ .name = name, .value = setting.value.relocate(words.start, start) };
    }
    run.queue[run.queue_count] = .{
        .event = event,
        .settings = .{ .start = settings_start, .count = @intCast(given.len) },
        .words = .{ .start = words_start, .count = run.queue_heap.top - words_start },
        .sender = sending.sender,
    };
    run.queue_count += 1;
    return .queued;
}

/// Answers the events that waited, in arrival order, once the run ended (§8.7.5): up to
/// the first that starts a run, the rest waiting for that run to end.
pub fn answer_queue(story: *Story) Error!void {
    const run = &story.run;
    assert(!story.state.running);
    var answered: u32 = 0;
    defer drop_queued(story, 0, answered);
    while (answered < run.queue_count and !story.state.running) {
        const queued = run.queue[answered];
        answered += 1;
        const given = run.queue_settings[queued.settings.start..][0..queued.settings.count];
        // The level may have changed since: the line is found again.
        const line = find_line(story, queued.event);
        if (line == none or !settings_fit(story, line, given)) {
            story.tell(.{ .answered = .{ .event = queued.event, .line = line, .area = null } });
            continue;
        }
        _ = try answer(story, queued.event, line, .{
            .settings = given,
            .heap = &run.queue_heap,
            .sender = queued.sender,
        });
    }
}

/// `count` events of the queue dropped, from the one at `at`, the rest moved up.
pub fn drop_queued(story: *Story, at: u32, count: u32) void {
    const run = &story.run;
    assert(at + count <= run.queue_count);
    if (count == 0) return;
    const rest = run.queue[at + count .. run.queue_count];
    const settings_to = run.queue[at].settings.start;
    const words_to = run.queue[at].words.start;
    run.queue_count -= count;
    if (rest.len == 0) {
        run.queue_heap.top = words_to;
        return;
    }
    const settings_from = rest[0].settings.start;
    const words_from = rest[0].words.start;
    const settings_count = end_of(rest[rest.len - 1].settings) - settings_from;
    const words_count = run.queue_heap.top - words_from;
    const settings = run.queue_settings;
    const words = run.queue_heap.words;
    std.mem.copyForwards(
        EventSetting,
        settings[settings_to..][0..settings_count],
        settings[settings_from..][0..settings_count],
    );
    std.mem.copyForwards(
        u64,
        words[words_to..][0..words_count],
        words[words_from..][0..words_count],
    );
    for (settings[settings_to..][0..settings_count]) |*setting| {
        setting.value = setting.value.relocate(words_from, words_to);
    }
    for (rest, run.queue[at..][0..rest.len]) |queued, *moved| {
        moved.* = .{
            .event = queued.event,
            .settings = .{
                .start = queued.settings.start - settings_from + settings_to,
                .count = queued.settings.count,
            },
            .words = .{
                .start = queued.words.start - words_from + words_to,
                .count = queued.words.count,
            },
            .sender = queued.sender,
        };
    }
    run.queue_heap.top = words_to + words_count;
}

fn end_of(range: Range) u32 {
    return range.start + range.count;
}

/// The heap words a value's text or set takes, none for other values.
fn words_of(value: Value) Range {
    return switch (value) {
        .text => |text| .{ .start = text.start, .count = runtime.values.words_for(text.bytes) },
        .set => |set| .{ .start = set.start, .count = set.words },
        else => .empty,
    };
}

/// Whether `line` names bark areas (§4.11.4): its first area tells.
fn is_bark_line(story: *const Story, line: u32) bool {
    var areas: LineAreas = undefined;
    const first = line_areas(story, line, &areas)[0];
    return story.linked.tables.areas[first].flags.bark;
}

/// The first area of `line` that would play a cue barks, or starts a run, with the
/// settings.
fn answer(story: *Story, event: Event, line: u32, sending: Sending) Error!Sent {
    const heap = sending.heap;
    var buffer: [limits.settings_per_event_max]Setting = undefined;
    var areas: LineAreas = undefined;
    for (line_areas(story, line, &areas)) |area| {
        const settings = area_settings(story, area, sending.settings, &buffer).?;
        if (!try trials.would_play(story, area, settings, heap, .observer)) {
            story.tell(.{ .skipped = .{ .event = event, .area = area } });
            continue;
        }
        story.tell(.{ .answered = .{ .event = event, .line = line, .area = area } });
        if (story.linked.tables.areas[area].flags.bark) {
            story.run.bark.sender = sending.sender;
            try bark(story, area, settings, heap);
            return .barked;
        }
        try run_module.start(story, area, settings, heap);
        story.run.sender = sending.sender;
        return .started;
    }
    story.tell(.{ .answered = .{ .event = event, .line = line, .area = null } });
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

/// The lines that may answer an event: those of a level's folders, a character's own, or
/// every one, for a prop.
const Among = union(enum) { level: u32, character: u32, story };

/// The answer line of `event` (§8.7.2, §8.9), or `none`.
fn find_line(story: *const Story, event: Event) u32 {
    const level = story.level;
    if (event.kind == .happen) {
        if (level != none) {
            const in_level = best_line(story, event, .{ .level = level });
            if (in_level != none) return in_level;
        }
        return best_line(story, event, .{ .level = 0 });
    }
    if (story.linked.tree.declarations[event.actor].kind == .prop) {
        return best_line(story, event, .story);
    }
    // One line of the level for the character, for any event, and only the level answers it.
    if (level != none and level_answers(story, level, event.actor)) {
        return best_line(story, event, .{ .level = level });
    }
    return best_line(story, event, .{ .character = event.actor });
}

/// Whether `level` has a line for the character of declaration `character` (§8.9.2).
fn level_answers(story: *const Story, level: u32, character: u32) bool {
    for (story.linked.tables.answers) |line| {
        if (!is_among(story, line, .{ .level = level })) continue;
        if (kind_of_line(story, line) == .happen) continue;
        if (actor_of(story, line.key) == character) return true;
    }
    return false;
}

/// The most specific line `among` those matching `event`, or `none`.
fn best_line(story: *const Story, event: Event, among: Among) u32 {
    var best: u32 = none;
    var best_rank: u32 = 0;
    for (story.linked.tables.answers, 0..) |line, record| {
        if (!is_among(story, line, among)) continue;
        const rank = line_rank(story, line, event);
        // The link refused a second line of the same event and key (§4.11.3).
        assert(rank == 0 or rank != best_rank);
        if (rank <= best_rank) continue;
        best = @intCast(record);
        best_rank = rank;
    }
    assert(best == none or best_rank > 0);
    return best;
}

fn is_among(story: *const Story, line: Answer, among: Among) bool {
    const tree = &story.linked.tree;
    const declaration = tree.declarations[line.declaration.to_int()];
    return switch (among) {
        .level => |level| declaration.scope == none and tree.level_of(declaration.folder) == level,
        .character => |character| declaration.scope == character,
        .story => declaration.scope == none,
    };
}

fn kind_of_line(story: *const Story, line: Answer) Kind {
    const target = story.linked.targets[line.event.to_int()];
    assert(target.kind == .event);
    return @fromBackingInt(@intCast(target.index));
}

/// The declaration of the character or prop a folder's line is keyed with.
fn actor_of(story: *const Story, key: ReferenceIndex) u32 {
    const tables = &story.linked.tables;
    const target: Target = story.linked.targets[key.to_int()];
    return switch (target.kind) {
        .character => tables.characters[target.index].declaration.to_int(),
        .actor => tables.actors[target.index].declaration.to_int(),
        // The link checked the key of each event (§4.11).
        else => unreachable,
    };
}

/// How specific `line` matches `event`: 3 keyed with the item, 2 with its enum, 1 without an
/// item, 0 not at all.
fn line_rank(story: *const Story, line: Answer, event: Event) u32 {
    const linked = story.linked;
    if (kind_of_line(story, line) != event.kind) return 0;
    const in_character = linked.tree.declarations[line.declaration.to_int()].scope != none;
    var item = line.key;
    if (event.kind != .happen and !in_character) {
        if (actor_of(story, line.key) != event.actor) return 0;
        item = line.key_item;
    }
    if (item.is_none()) return 1;
    assert(event.item != none);
    const key: Target = linked.targets[item.to_int()];
    return switch (key.kind) {
        .item => if (key.index == event.item) 3 else 0,
        .@"enum" => if (key.index == linked.tree.declarations[event.item].scope) 2 else 0,
        else => 0,
    };
}
