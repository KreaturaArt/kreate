//! Loading a save (spec §8.11.3–5, §11.1.7; docs/save_format.md) into the story that wrote
//! it or a patched one. A save is read twice: once to check every byte of it, so a damaged
//! save is refused and the story keeps its state, then to load it into a fresh state.
//!
//! Entries are found by key. One the story no longer has is dropped, and state the save
//! lacks keeps its starting value or a fresh history. An item is found by its name and a
//! data value by its path; a set loses an item that is gone, and a variable whose value is
//! gone takes its starting value. A waiting `ask` or use whose body or row is gone drops
//! every waiting frame (the maintainer's decision of 2026-12-28): nothing waits, and the
//! next step plays the area's next playable cue. A menu that waits is rebuilt, its titles
//! worked out as a trial run does, so it counts no variation. What is dropped is reported,
//! each with the key or the name it had in the save.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const saves = @import("saves.zig");
const rows = @import("rows.zig");
const run_module = @import("run.zig");
const options = @import("options.zig");
const events = @import("events.zig");
const state_module = @import("state.zig");

const values = runtime.values;
const Value = values.Value;
const Heap = values.Heap;
const Opcode = core.code.Opcode;
const Target = core.code.Target;
const CodeRange = compiler.unit.unit_tables.CodeRange;
const state_keys = compiler.story_state_keys;
const Kind = state_keys.Kind;
const Entry = state_keys.Entry;
const Story = story_module.Story;
const EventSetting = events.EventSetting;

const none = std.math.maxInt(u32);
const count_max: u32 = std.math.maxInt(i32);
const set_items_max = limits.enums_max * limits.items_per_enum_max;

/// What a load dropped (§8.11.5), with the key or the name it had in the save.
pub const Dropped = struct {
    pub const What = enum {
        /// An entry whose key the story no longer has, or has for another kind.
        entry,
        /// A variable's value of a type it no longer takes, or data whose path is gone: the
        /// variable takes its starting value.
        value,
        /// An item whose name is gone, `name`, from a variable's set; a set of only it is
        /// an item, and its variable takes its starting value.
        item,
        /// A variation site whose shuffle order no longer fits its choices: it starts again.
        site,
        /// The run's area is gone: the run ends, and the events it queued are dropped.
        run,
        /// A cue's own menu that waited, gone or with nothing left to offer.
        menu,
        /// The waiting `ask`s and use, at `path` the body whose `ask` or use is gone.
        ask,
        use,
        /// A queued event whose actor, item, a setting, or a setting's value is gone: `path`
        /// is its actor's, `name` its item's; or for `happen`, `path` its item's name.
        event,
    };

    what: What,
    path: []const u8,
    name: []const u8 = "",
};

pub const Loaded = struct {
    /// What was dropped, as many as the caller's buffer holds, and how many were.
    dropped: []const Dropped,
    dropped_count: u32,
};

pub const Error = error{
    /// The bytes are no save: damaged or cut short.
    SaveInvalid,
    /// A save of another format version, which another release of kreate wrote.
    SaveVersion,
} || story_module.Error;

/// Loads the save `bytes` into `story`, between steps or while it idles. A save that is
/// damaged is refused, and the story keeps its state. `dropped` takes the first of what was
/// dropped.
pub fn load(story: *Story, bytes: []const u8, dropped: []Dropped) Error!Loaded {
    assert(story.run.mode == .step and !story.run.stepping);
    if (bytes.len > std.math.maxInt(u32)) return error.SaveInvalid;
    var checking: Loader = .{ .story = story, .reader = .{ .bytes = bytes }, .applying = false };
    try checking.read_save();
    try fresh(story);
    var loading: Loader = .{
        .story = story,
        .reader = .{ .bytes = bytes },
        .applying = true,
        .dropped = dropped,
    };
    loading.read_save() catch |err| switch (err) {
        // The check read every byte.
        error.SaveInvalid, error.SaveVersion => unreachable,
        else => |other| return other,
    };
    const listed = @min(loading.dropped_count, dropped.len);
    return .{ .dropped = dropped[0..listed], .dropped_count = loading.dropped_count };
}

/// The story as `init` made it: no run, no queue, every variable at its starting value.
fn fresh(story: *Story) Error!void {
    run_module.stop(story);
    const run = &story.run;
    run.queue_count = 0;
    run.queue_heap.top = 0;
    run.heap.top = 0;
    run.output.clear();
    run.bark.clear();
    run.menu.clear();
    run.offered_count = 0;
    @memset(run.played, false);
    run.plays = 0;
    run.use_routine = none;
    run.use_arguments_count = 0;
    story.state.clear(story.linked);
    story.seed_streams(0);
    try story.start_values();
    assert(story.idle());
}

/// A save's bytes, each read checked against what is left.
const Reader = struct {
    bytes: []const u8,
    at: u32 = 0,

    fn take(reader: *Reader, count: u32) Error![]const u8 {
        assert(reader.at <= reader.bytes.len);
        if (count > reader.bytes.len - reader.at) return error.SaveInvalid;
        const taken = reader.bytes[reader.at..][0..count];
        reader.at += count;
        return taken;
    }

    fn byte(reader: *Reader) Error!u8 {
        return (try reader.take(1))[0];
    }

    fn truth(reader: *Reader) Error!bool {
        const read = try reader.byte();
        if (read > 1) return error.SaveInvalid;
        return read == 1;
    }

    fn word(reader: *Reader) Error!u32 {
        return std.mem.readInt(u32, (try reader.take(4))[0..4], .little);
    }

    fn long(reader: *Reader) Error!u64 {
        return std.mem.readInt(u64, (try reader.take(8))[0..8], .little);
    }

    /// A text of at most `bytes_max` bytes.
    fn text(reader: *Reader, bytes_max: u32) Error![]const u8 {
        const count = try reader.word();
        if (count > bytes_max) return error.SaveInvalid;
        return reader.take(count);
    }

    /// A text of at least one byte and at most `bytes_max`.
    fn name(reader: *Reader, bytes_max: u32) Error![]const u8 {
        const read = try reader.text(bytes_max);
        if (read.len == 0) return error.SaveInvalid;
        return read;
    }

    /// A count of at most `count_max`, as a history's counts and visits are.
    fn history_count(reader: *Reader) Error!u32 {
        const read = try reader.word();
        if (read > count_max) return error.SaveInvalid;
        return read;
    }
};

/// Reads a save, and if `applying`, loads what it reads into the story.
const Loader = struct {
    story: *Story,
    reader: Reader,
    applying: bool,
    dropped: []Dropped = &.{},
    dropped_count: u32 = 0,
    /// The save's pick number, which no last pick is past, and whether its run goes on.
    pick: u32 = 0,
    running: bool = false,
    run_dropped: bool = false,
    /// The current area's key, and whether the save has a visit of it.
    area_key: []const u8 = "",
    area_visited: bool = false,

    fn drop(loader: *Loader, what: Dropped.What, path: []const u8, name: []const u8) void {
        assert(loader.applying);
        if (loader.dropped_count < loader.dropped.len) {
            loader.dropped[loader.dropped_count] = .{ .what = what, .path = path, .name = name };
        }
        loader.dropped_count +|= 1;
    }

    /// A pick number of the save: `none`, or at most its pick.
    fn last_pick(loader: *Loader) Error!u32 {
        const read = try loader.reader.word();
        if (read != none and read > loader.pick) return error.SaveInvalid;
        return read;
    }

    fn read_save(loader: *Loader) Error!void {
        const reader = &loader.reader;
        if (!std.mem.eql(u8, try reader.take(saves.magic.len), saves.magic)) {
            return error.SaveInvalid;
        }
        if (try reader.word() != saves.format_version) return error.SaveVersion;
        const entries = try reader.word();
        loader.pick = try reader.word();
        if (loader.pick > limits.picks_per_story_max) return error.SaveInvalid;
        loader.running = try reader.truth();
        const area = try reader.text(state_keys.key_bytes_max);
        if (loader.running and area.len == 0) return error.SaveInvalid;
        loader.area_key = area;
        if (loader.applying) loader.apply_story(area);
        var previous: []const u8 = "";
        for (0..entries) |index| {
            const kind = std.enums.fromInt(Kind, try reader.byte()) orelse
                return error.SaveInvalid;
            const key = try reader.name(state_keys.key_bytes_max);
            // Keys are sorted, each once.
            if (index > 0 and !std.mem.lessThan(u8, previous, key)) return error.SaveInvalid;
            previous = key;
            try loader.read_entry(kind, key);
        }
        // A run is in a visit of its area.
        if (loader.running and !loader.area_visited) return error.SaveInvalid;
        if (loader.applying) start_area_values(loader.story);
        try read_run(loader);
        try read_queue(loader);
        if (reader.at != reader.bytes.len) return error.SaveInvalid;
    }

    /// The pick number, the current area and whether its run goes on.
    fn apply_story(loader: *Loader, area_key: []const u8) void {
        const state = &loader.story.state;
        state.pick = loader.pick;
        if (area_key.len == 0) return;
        if (find_entry(loader.story, .area, area_key)) |area| {
            state.area = area;
            state.running = loader.running;
            return;
        }
        if (!loader.running) return;
        loader.run_dropped = true;
        loader.drop(.run, area_key, "");
    }

    fn read_entry(loader: *Loader, kind: Kind, key: []const u8) Error!void {
        const found = if (loader.applying) loader.find_saved(kind, key) else null;
        if (loader.applying and found == null) loader.drop(.entry, key, "");
        switch (kind) {
            .variable => try loader.read_variable(found, key),
            .area => try loader.read_area(found, key),
            .cue => try loader.read_cue(found),
            .option => try loader.read_option(found),
            .site => try loader.read_site(found, key),
        }
    }

    /// The record of the entry the save has under `key`. An option's may be from before its
    /// title had a line ID; if another was saved for the option, that one stays.
    fn find_saved(loader: *Loader, kind: Kind, key: []const u8) ?u32 {
        const story = loader.story;
        if (find_entry(story, kind, key)) |record| return record;
        if (kind != .option) return null;
        const option = find_stand_in(story, key) orelse return null;
        const history = story.state.options[option];
        return if (history.count == 0) option else null;
    }

    fn read_variable(loader: *Loader, found: ?u32, key: []const u8) Error!void {
        const held = try loader.reader.truth();
        if (!held) return;
        const variable = found orelse {
            _ = try loader.read_value(null, key, false);
            return;
        };
        const story = loader.story;
        const heap = &story.run.heap;
        assert(loader.applying and heap.top == 0);
        defer heap.top = 0;
        const value = try loader.read_value(heap, key, true) orelse return;
        story.state.store(story.linked.variable_kinds, variable, value, heap) catch |err| {
            switch (err) {
                error.TypeMismatch => loader.drop(.value, key, ""),
            }
            return;
        };
    }

    fn read_cue(loader: *Loader, found: ?u32) Error!void {
        const reader = &loader.reader;
        const own_area = if (found) |cue| loader.story.places.cue_areas[cue] else none;
        const count = try reader.history_count();
        const last = try loader.last_pick();
        const saved = try loader.read_visit(own_area);
        var history: state_module.CueHistory = .{
            .count = count,
            .last_pick = last,
            .visit = saved.visit,
            .visit_count = try reader.history_count(),
            .rows_visit = try reader.history_count(),
        };
        if (history.visit_count > count) return error.SaveInvalid;
        if (saved.gone) history.forget_visit();
        if (found) |cue| loader.story.state.cues[cue] = history;
    }

    fn read_option(loader: *Loader, found: ?u32) Error!void {
        const reader = &loader.reader;
        const own_area = if (found) |option| loader.story.places.option_areas[option] else none;
        const count = try reader.history_count();
        const last = try loader.last_pick();
        const saved = try loader.read_visit(own_area);
        var history: state_module.OptionHistory = .{
            .count = count,
            .last_pick = last,
            .visit = saved.visit,
            .visit_count = try reader.history_count(),
        };
        if (history.visit_count > count) return error.SaveInvalid;
        if (saved.gone) history.forget_visit();
        if (found) |option| loader.story.state.options[option] = history;
    }

    const SavedVisit = struct {
        visit: state_module.Visit,
        /// Its area is gone, or a patch moved the cue between an area and a character.
        gone: bool,
    };

    /// The visit of a cue or an option that stands in `own_area`, or in a character's side
    /// cue for `none`: then the save names the area it joined.
    fn read_visit(loader: *Loader, own_area: u32) Error!SavedVisit {
        const area_key = try loader.reader.text(state_keys.key_bytes_max);
        const number = try loader.reader.history_count();
        if (number == 0) {
            if (area_key.len > 0) return error.SaveInvalid;
            return .{ .visit = .{}, .gone = false };
        }
        const gone: SavedVisit = .{ .visit = .{}, .gone = true };
        if (!loader.applying or (area_key.len == 0) != (own_area != none)) return gone;
        const area = if (area_key.len == 0)
            own_area
        else
            find_entry(loader.story, .area, area_key) orelse return gone;
        return .{ .visit = .{ .area = area, .number = number }, .gone = false };
    }

    fn read_site(loader: *Loader, found: ?u32, key: []const u8) Error!void {
        const count = try loader.reader.word();
        const order = try loader.reader.long();
        const site = found orelse return;
        const record = loader.story.linked.tables.variation_sites[site];
        const shuffle = std.mem.eql(u8, core.builtins.builtins[record.builtin].name, "@shuffle");
        if (shuffle and count > 0 and !is_order(order, record.choices)) {
            loader.drop(.site, key, "");
            return;
        }
        loader.story.state.sites[site] = .{ .count = count, .order = order };
    }

    fn read_area(loader: *Loader, found: ?u32, key: []const u8) Error!void {
        const reader = &loader.reader;
        const history: state_module.AreaHistory = .{
            .visits = try reader.history_count(),
            .visit_pick = try loader.last_pick(),
        };
        if (history.visits > 0 and std.mem.eql(u8, key, loader.area_key)) {
            loader.area_visited = true;
        }
        const stream = try reader.long();
        const left_count = try reader.word();
        if (left_count > limits.cues_per_area_max) return error.SaveInvalid;
        var left: [limits.cues_per_area_max][]const u8 = undefined;
        for (left[0..left_count]) |*name| name.* = try reader.name(limits.line_token_bytes_max);
        const last = try reader.text(limits.line_token_bytes_max);
        const area = found orelse return;
        const state = &loader.story.state;
        state.areas[area] = history;
        state.streams[area] = stream;
        set_round(loader.story, area, left[0..left_count], last);
    }

    /// A value, and with `heap` the value itself, its words there: null when it is gone. A
    /// variable's (`reports`) reports the items and the data that are gone under `path`.
    fn read_value(loader: *Loader, heap: ?*Heap, path: []const u8, reports: bool) Error!?Value {
        const reader = &loader.reader;
        const tag = try reader.byte();
        switch (tag) {
            0 => {
                const whole: i32 = @bitCast(try reader.word());
                return if (heap == null) null else .{ .whole = whole };
            },
            1 => {
                const decimal: f32 = @bitCast(try reader.word());
                return if (heap == null) null else .{ .decimal = decimal };
            },
            2 => {
                const truth = try reader.truth();
                return if (heap == null) null else .{ .truth = truth };
            },
            3 => {
                const bytes = try reader.text(limits.text_value_bytes_max);
                const into = heap orelse return null;
                return try into.add_text(bytes);
            },
            4 => return read_set(loader, heap, path, reports),
            5, 6 => {
                const read = try read_data(loader, heap);
                if (heap == null) return null;
                const wanted: std.meta.Tag(Value) = if (tag == 5) .data else .plural;
                if (read) |value| {
                    if (std.meta.activeTag(value) == wanted) return value;
                }
                if (reports) loader.drop(.value, path, "");
                return null;
            },
            else => return error.SaveInvalid,
        }
    }
};

/// Whether `order` holds each of `choices` places once, in its first `choices` nibbles.
fn is_order(order: u64, choices: u32) bool {
    assert(choices >= 1 and choices <= limits.choices_per_site_max);
    var seen: u32 = 0;
    for (0..limits.choices_per_site_max) |turn| {
        const place: u32 = @intCast((order >> @intCast(4 * turn)) & 0xF);
        if (turn >= choices) {
            if (place != 0) return false;
            continue;
        }
        if (place >= choices) return false;
        seen |= @as(u32, 1) << @intCast(place);
    }
    return seen == (@as(u32, 1) << @intCast(choices)) - 1;
}

/// A set's items' names; with `heap`, the set of those the story still has. Of a setting's
/// or an argument's set, an item that is gone drops the whole value.
fn read_set(loader: *Loader, heap: ?*Heap, path: []const u8, reports: bool) Error!?Value {
    const reader = &loader.reader;
    const count = try reader.word();
    if (count > set_items_max) return error.SaveInvalid;
    const story = loader.story;
    const order = &story.item_order;
    const enums = &story.starting.enums_table;
    if (heap != null) @memset(order.marks, false);
    var lost: u32 = 0;
    for (0..count) |_| {
        const name = try reader.name(limits.line_token_bytes_max);
        if (heap == null) continue;
        const item = order.find(enums, name) orelse {
            lost += 1;
            if (reports) loader.drop(.item, path, name);
            continue;
        };
        order.marks[item] = true;
    }
    const into = heap orelse return null;
    // A set of one item that is gone held an item.
    if (lost > 0 and (count == 1 or !reports)) return null;
    return try build_set(enums, order.marks, into);
}

/// The set of the items `marks` holds, by their places among the story's.
fn build_set(enums: *const values.Enums, marks: []const bool, heap: *Heap) Error!Value {
    assert(marks.len == enums.item_names.len);
    var builder: values.SetBuilder = .init(heap);
    for (0..enums.count()) |enum_index| {
        const items = enums.items(@intCast(enum_index));
        if (items == 0) continue;
        const start = enums.item_starts[enum_index];
        const bitmap = try builder.part(@intCast(enum_index), enums.words(@intCast(enum_index)));
        for (marks[start..][0..items], 0..) |marked, place| {
            if (marked) bitmap[place / 64] |= @as(u64, 1) << @intCast(place % 64);
        }
        builder.keep_if_any(bitmap);
    }
    return builder.finish();
}

/// A data value's path; with `heap`, the value at it, null if it is gone.
fn read_data(loader: *Loader, heap: ?*Heap) Error!?Value {
    const reader = &loader.reader;
    const file_path = try reader.name(saves.data_file_path_bytes_max);
    const steps = try reader.word();
    if (steps > limits.data_nesting_max) return error.SaveInvalid;
    const story = loader.story;
    const starting = &story.starting;
    var value: ?Value = null;
    if (heap) |into| {
        if (find_data_file(story, file_path)) |file| {
            value = starting.data_file_value(file, into) catch null;
        }
    }
    for (0..steps) |_| {
        const kind = std.enums.fromInt(compiler.story_node_paths.StepKind, try reader.byte()) orelse
            return error.SaveInvalid;
        switch (kind) {
            .field, .entry => {
                const name = try reader.text(limits.text_value_bytes_max);
                const base = value orelse continue;
                value = starting.step(base, name, heap.?) catch null;
            },
            .element => {
                const place = try reader.word();
                const base = value orelse continue;
                const index = std.math.cast(i32, place) orelse {
                    value = null;
                    continue;
                };
                value = starting.step_by_key(base, .{ .whole = index }, heap.?) catch null;
            },
        }
    }
    return value;
}

/// The data file whose path is `path`.
fn find_data_file(story: *const Story, path: []const u8) ?u32 {
    const tree = &story.linked.tree;
    assert(tree.data_files.len <= limits.data_files_per_story_max);
    for (0..tree.data_files.len) |data_file| {
        var buffer: [saves.data_file_path_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A data file's path fits its longest.
        saves.write_data_file_path(tree, @intCast(data_file), &writer) catch unreachable;
        if (std.mem.eql(u8, writer.buffered(), path)) return @intCast(data_file);
    }
    return null;
}

/// A body that waits, as the save names it.
const Body = struct { kind: Kind, key: []const u8, ordinal: u32 };

/// What waits (§8.1.7): read, checked, and if the run goes on, loaded.
fn read_run(loader: *Loader) Error!void {
    const reader = &loader.reader;
    const waits = try reader.byte();
    const menu_cue = try read_menu_cue(reader);
    const frames_count = try reader.word();
    if (waits > 2 or frames_count > rows.waiting_frames_max) return error.SaveInvalid;
    if (!loader.running and waits != 0) return error.SaveInvalid;
    const menu_waits = waits == 1 and frames_count == 0;
    if (menu_waits and menu_cue.key.len == 0) return error.SaveInvalid;
    if (waits == 0 and menu_cue.key.len > 0) return error.SaveInvalid;
    if (waits == 2 and frames_count == 0) return error.SaveInvalid;
    if (waits == 0 and frames_count > 0) return error.SaveInvalid;
    var bodies: [rows.waiting_frames_max]Body = undefined;
    for (bodies[0..frames_count]) |*body| {
        const kind = std.enums.fromInt(Kind, try reader.byte()) orelse return error.SaveInvalid;
        if (kind != .cue and kind != .option) return error.SaveInvalid;
        const key = try reader.name(state_keys.key_bytes_max);
        body.* = .{ .kind = kind, .key = key, .ordinal = try reader.word() };
        if (body.ordinal == 0) return error.SaveInvalid;
    }
    const applying = loader.applying and loader.running and !loader.run_dropped;
    const run = &loader.story.run;
    const arguments_count = try reader.word();
    if (waits != 2 and arguments_count > 0) return error.SaveInvalid;
    var arguments_kept = arguments_count <= run.use_arguments.len;
    for (0..arguments_count) |index| {
        const decoding = applying and index < run.use_arguments.len;
        const value = try loader.read_value(if (decoding) &run.heap else null, "", false);
        if (!decoding) continue;
        if (value) |argument| run.use_arguments[index] = argument else arguments_kept = false;
    }
    const played_count = try reader.word();
    if (frames_count == 0 and played_count > 0) return error.SaveInvalid;
    for (0..played_count) |_| {
        const key = try reader.name(state_keys.key_bytes_max);
        if (!applying) continue;
        const cue = find_entry(loader.story, .cue, key) orelse continue;
        if (run.played[cue]) continue;
        run.played[cue] = true;
        run.plays += 1;
    }
    if (!applying or waits == 0) return;
    if (menu_waits) return wait_at_menu(loader, &menu_cue);
    const arguments: ?u32 = if (arguments_kept) arguments_count else null;
    try wait_in_frames(loader, waits == 2, bodies[0..frames_count], &menu_cue, arguments);
}

/// The cue whose own menu waits, or whose side cue's rows do, and the side cues that joined
/// it, as the save names them: none of them for a run in which nothing like it waits.
const MenuCue = struct {
    key: []const u8,
    joined: [limits.side_cues_per_cue_max][]const u8,
    joined_count: u32,

    fn has_joined(menu_cue: *const MenuCue, key: []const u8) bool {
        for (menu_cue.joined[0..menu_cue.joined_count]) |joined| {
            if (std.mem.eql(u8, joined, key)) return true;
        }
        return false;
    }
};

fn read_menu_cue(reader: *Reader) Error!MenuCue {
    var menu_cue: MenuCue = .{
        .key = try reader.text(state_keys.key_bytes_max),
        .joined = undefined,
        .joined_count = try reader.word(),
    };
    if (menu_cue.joined_count > menu_cue.joined.len) return error.SaveInvalid;
    if (menu_cue.key.len == 0 and menu_cue.joined_count > 0) return error.SaveInvalid;
    for (menu_cue.joined[0..menu_cue.joined_count]) |*joined| {
        joined.* = try reader.name(state_keys.key_bytes_max);
    }
    return menu_cue;
}

/// Sets the run's menu cue and the side cues that joined it: those its `with` lines still
/// name, in their order now. False if the cue is gone or plays no more.
fn join_again(story: *Story, menu_cue: *const MenuCue) bool {
    if (menu_cue.key.len == 0) return false;
    const cue = find_entry(story, .cue, menu_cue.key) orelse return false;
    const tables = &story.linked.tables;
    if (tables.cues[cue].flags.side) return false;
    const run = &story.run;
    run.menu_cue = cue;
    run.joined_count = 0;
    const offers = tables.cues[cue].offers;
    run.join_next = offers.count;
    for (tables.offers[offers.start..][0..offers.count]) |offer| {
        if (offer.kind_of() != .join) continue;
        const side_cue = options.side_cue_of(story, offer);
        var buffer: [state_keys.key_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A key fits `key_bytes_max`.
        story.write_state_key(.of(.cue, side_cue), &writer) catch unreachable;
        if (menu_cue.has_joined(writer.buffered())) run.join(side_cue);
    }
    return true;
}

/// The side cue whose rows wait, `side_cue`, joins its cue again, and the `with` lines after
/// it are looked at when they end. False if it doesn't join that cue any more.
fn join_waiting(story: *Story, menu_cue: *const MenuCue, side_cue: u32) bool {
    if (!join_again(story, menu_cue)) return false;
    const run = &story.run;
    if (!run.has_joined(side_cue)) return false;
    const tables = &story.linked.tables;
    const offers = tables.cues[run.menu_cue].offers;
    for (tables.offers[offers.start..][0..offers.count], 1..) |offer, next| {
        if (offer.kind_of() != .join) continue;
        if (options.side_cue_of(story, offer) != side_cue) continue;
        run.join_next = @intCast(next);
        return true;
    }
    unreachable;
}

/// A cue's own menu waits again, rebuilt.
fn wait_at_menu(loader: *Loader, menu_cue: *const MenuCue) Error!void {
    const story = loader.story;
    const run = &story.run;
    if (join_again(story, menu_cue)) {
        if (rebuild_menu(story, story.linked.tables.cues[run.menu_cue].offers)) {
            run.waiting = true;
            return;
        }
    }
    run.menu_cue = none;
    run.joined_count = 0;
    loader.drop(.menu, menu_cue.key, "");
}

/// The frames of the bodies that wait, and the innermost's `ask` with its menu rebuilt, or
/// its use with its `arguments`. One that is gone drops them all.
fn wait_in_frames(
    loader: *Loader,
    use_waits: bool,
    bodies: []const Body,
    menu_cue: *const MenuCue,
    arguments: ?u32,
) Error!void {
    assert(bodies.len >= 1 and bodies.len <= rows.waiting_frames_max);
    const story = loader.story;
    const run = &story.run;
    const tables = &story.linked.tables;
    const innermost = bodies[bodies.len - 1];
    for (bodies, run.frames[0..bodies.len], 0..) |body, *frame, index| {
        const at_use = use_waits and index + 1 == bodies.len;
        frame.* = frame_of(story, body, at_use) orelse {
            loader.drop(if (at_use) .use else .ask, body.key, "");
            return drop_frames(story);
        };
    }
    run.frames_count = @intCast(bodies.len);
    if (saves.is_side_cue(story, run.frames[0])) {
        if (!join_waiting(story, menu_cue, run.frames[0].record)) {
            loader.drop(if (use_waits) .use else .ask, innermost.key, "");
            return drop_frames(story);
        }
    }
    const operand = tables.code_operands[run.frames[bodies.len - 1].at - 1];
    if (!use_waits) {
        if (rebuild_menu(story, tables.asks[operand].offers)) {
            run.waiting = true;
            return;
        }
        loader.drop(.ask, innermost.key, "");
        return drop_frames(story);
    }
    const target: Target = @bitCast(operand);
    assert(target.kind == .routine);
    if (arguments == null or !arguments_fit(story, target.index, arguments.?)) {
        loader.drop(.use, innermost.key, "");
        return drop_frames(story);
    }
    run.use_waiting = true;
    run.use_routine = target.index;
    run.use_arguments_count = arguments.?;
}

/// Whether the `count` arguments loaded are ones the routine takes: as many, and of its
/// parameters' types, which may be others than when the story was saved.
fn arguments_fit(story: *const Story, routine: u32, count: u32) bool {
    const run = &story.run;
    assert(count <= run.use_arguments.len);
    const taking = &story.linked.tables.routines[routine];
    if (count != taking.parameters_count) return false;
    const declaration = taking.declaration.to_int();
    story.starting.check_parameters(declaration, run.use_arguments[0..count], &run.heap) catch
        return false;
    return true;
}

/// Nothing waits: the next step plays the area's next playable cue (§8.11.3).
pub fn drop_frames(story: *Story) void {
    const run = &story.run;
    run.frames_count = 0;
    run.menu_cue = none;
    run.joined_count = 0;
    run.waiting = false;
    run.use_waiting = false;
    run.use_arguments_count = 0;
    run.heap.top = 0;
    @memset(run.played, false);
    run.plays = 0;
    assert(run.offered_count == 0 or !run.waiting);
}

/// The frame of `body`, waiting after its `ask`, or its waiting use, of the body's ordinal.
fn frame_of(story: *const Story, body: Body, at_use: bool) ?rows.Frame {
    const tables = &story.linked.tables;
    const record = find_entry(story, body.kind, body.key) orelse record: {
        if (body.kind != .option) return null;
        break :record find_stand_in(story, body.key) orelse return null;
    };
    const code: CodeRange = switch (body.kind) {
        .cue => tables.cues[record].rows,
        .option => tables.options[record].rows,
        else => unreachable,
    };
    const opcodes = tables.code_opcodes[code.start..][0..code.count];
    const operands = tables.code_operands[code.start..][0..code.count];
    const waiting: Opcode = if (at_use) .run else .ask;
    var seen: u32 = 0;
    for (opcodes, operands, 0..) |byte, operand, index| {
        if (byte != @backingInt(waiting)) continue;
        if (at_use) {
            const target: Target = @bitCast(operand);
            assert(target.kind == .routine);
            if (!tables.routines[target.index].flags.wait) continue;
        }
        seen += 1;
        if (seen < body.ordinal) continue;
        return .{
            .kind = if (body.kind == .cue) .cue else .option,
            .record = record,
            .at = code.start + @as(u32, @intCast(index)) + 1,
            .end = code.start + code.count,
            .heap_base = 0,
        };
    }
    return null;
}

/// Collects the menu that waits again from the state, as a load rebuilds it (§8.8.7,
/// decision 47): a bark or the host's `set_value` while it waits may change what it offers.
/// One that offers nothing now is dropped as a load drops it, and the next step goes on.
pub fn collect_again(story: *Story) void {
    const run = &story.run;
    if (!run.waiting or run.picked != none or run.stepping) return;
    const tables = &story.linked.tables;
    if (run.frames_count > 0) {
        const operand = tables.code_operands[run.frames[run.frames_count - 1].at - 1];
        if (!rebuild_menu(story, tables.asks[operand].offers)) drop_frames(story);
        return;
    }
    assert(run.menu_cue != none);
    if (rebuild_menu(story, tables.cues[run.menu_cue].offers)) return;
    run.waiting = false;
    run.menu_cue = none;
    assert(run.offered_count == 0);
}

/// The menu of `offers` collected again, its titles worked out as a trial run does, so the
/// rebuild counts no variation and rolls no stream: whether it offers anything.
fn rebuild_menu(story: *Story, offers: compiler.unit.unit_tables.Range) bool {
    const run = &story.run;
    const state = &story.state;
    assert(state.area != none and run.mode == .step);
    const stream = state.streams[state.area];
    run.mode = .trial;
    defer {
        run.mode = .step;
        state.streams[state.area] = stream;
    }
    // A menu that no longer works out offers nothing, and is dropped.
    _ = options.collect(story, offers) catch {
        run.offered_count = 0;
        run.menu.clear();
        return false;
    };
    return run.offered_count > 0;
}

/// The events that wait for the run to end (§8.1.8), each queued again if its actor, its item,
/// its settings' names and their values are still there.
fn read_queue(loader: *Loader) Error!void {
    const reader = &loader.reader;
    const count = try reader.word();
    if (count > limits.queued_events_max) return error.SaveInvalid;
    if (!loader.running and count > 0) return error.SaveInvalid;
    const story = loader.story;
    const heap = &story.run.heap;
    for (0..count) |_| {
        const named = try read_event(reader);
        const settings_count = try reader.word();
        if (settings_count > limits.settings_per_event_max) return error.SaveInvalid;
        var settings: [limits.settings_per_event_max]EventSetting = undefined;
        var kept = loader.applying and !loader.run_dropped;
        const top = heap.top;
        defer heap.top = top;
        for (settings[0..settings_count]) |*setting| {
            const name = try reader.name(limits.line_token_bytes_max);
            const value = try loader.read_value(if (kept) heap else null, "", false);
            if (value) |given| setting.* = .{ .name = name, .value = given } else kept = false;
        }
        if (!loader.applying) continue;
        if (kept) kept = queue_again(story, &named, settings[0..settings_count]);
        if (kept) continue;
        if (named.kind == .happen) {
            loader.drop(.event, named.item, "");
        } else {
            loader.drop(.event, named.actor, named.item);
        }
    }
}

/// A queued event as a save names it, its actor or its item empty if it takes none.
const NamedEvent = struct { kind: events.Kind, actor: []const u8, item: []const u8 };

fn read_event(reader: *Reader) Error!NamedEvent {
    const kind_read = try reader.byte();
    const kind = std.enums.fromInt(events.Kind, kind_read) orelse return error.SaveInvalid;
    const actor = try reader.text(state_keys.key_bytes_max);
    const item = try reader.text(limits.line_token_bytes_max);
    if ((actor.len > 0) != events.Event.takes_actor(kind)) return error.SaveInvalid;
    if ((item.len > 0) != events.Event.takes_item(kind)) return error.SaveInvalid;
    return .{ .kind = kind, .actor = actor, .item = item };
}

/// The event `named`, or null if its actor or its item is gone.
fn find_event(story: *const Story, named: *const NamedEvent) ?events.Event {
    var actor: u32 = none;
    var item: u32 = none;
    if (named.actor.len > 0) actor = events.actor_at(story, named.actor) orelse return null;
    if (named.item.len > 0) item = story.find_item(named.item) orelse return null;
    // A patch may have made the character a prop, or the prop a character.
    return .of(&story.linked.tree, named.kind, actor, item);
}

/// Queues the event `named` with `settings` again: false if it can't be.
fn queue_again(story: *Story, named: *const NamedEvent, settings: []const EventSetting) bool {
    const run = &story.run;
    const tree = &story.linked.tree;
    const event = find_event(story, named) orelse return false;
    var words: u32 = 0;
    for (settings) |setting| {
        if (tree.find_string(setting.name) == null) return false;
        words += switch (setting.value) {
            .text => |text| values.words_for(text.bytes),
            .set => |set| set.words,
            else => 0,
        };
    }
    if (words > run.queue_heap.words.len - run.queue_heap.top) return false;
    const sending: events.Sending = .{ .settings = settings, .heap = &run.heap };
    const sent = events.enqueue(story, event, sending) catch return false;
    assert(sent == .queued);
    return true;
}

/// An area's round (§8.4.4): the cues left in it that the area still has, in their order,
/// and the cue it took last, or none.
fn set_round(story: *Story, area: u32, left: []const []const u8, last: []const u8) void {
    const state = &story.state;
    const cues = story.linked.tables.areas[area].cues;
    assert(cues.count <= limits.cues_per_area_max);
    const order = state.round_orders[cues.start..][0..cues.count];
    var taken: [limits.cues_per_area_max]bool = @splat(false);
    var remaining: [limits.cues_per_area_max]u32 = undefined;
    var remaining_count: u32 = 0;
    for (left) |name| {
        const place = cue_place(story, area, name) orelse continue;
        if (taken[place]) continue;
        taken[place] = true;
        remaining[remaining_count] = place;
        remaining_count += 1;
    }
    var at: u32 = 0;
    for (0..cues.count) |place| {
        if (taken[place]) continue;
        order[at] = @intCast(place);
        at += 1;
    }
    @memcpy(order[at..], remaining[0..remaining_count]);
    state.round_turns[area] = cues.count - remaining_count;
    const last_place = cue_place(story, area, last);
    state.round_lasts[area] = if (last_place) |place| cues.start + place else none;
}

/// The place among `area`'s cues of the one named `name`.
fn cue_place(story: *const Story, area: u32, name: []const u8) ?u32 {
    const tree = &story.linked.tree;
    const tables = &story.linked.tables;
    const cues = tables.areas[area].cues;
    for (tables.cues[cues.start..][0..cues.count], 0..) |cue, place| {
        const declaration = tree.declarations[cue.declaration.to_int()];
        if (std.mem.eql(u8, tree.strings.get(declaration.name), name)) return @intCast(place);
    }
    return null;
}

/// Each variable of a visited area that holds no value takes its starting value, worked
/// out in its area (§4.2.5): one the save lacks, or whose value was dropped.
pub fn start_area_values(story: *Story) void {
    const state = &story.state;
    const area_before = state.area;
    defer state.area = area_before;
    for (story.linked.tables.areas, 0..) |area, record| {
        if (state.areas[record].visits == 0) continue;
        state.area = @intCast(record);
        for (area.variables.start..area.variables.start + area.variables.count) |variable| {
            if (state.held[variable]) continue;
            // A starting value that fails leaves the variable without one, as at a visit
            // that fails.
            start_area_value(story, @intCast(variable)) catch continue;
        }
    }
}

fn start_area_value(story: *Story, variable: u32) Error!void {
    const run = &story.run;
    const top = run.heap.top;
    defer run.heap.top = top;
    const linked = story.linked;
    const result = try rows.evaluate_values(story, null, linked.tables.variables[variable].value);
    assert(result.len == 1);
    try story.state.store(linked.variable_kinds, variable, result[0], &run.heap);
}

/// The record of the entry of `kind` under `key`, if the story has one: the state's order
/// is sorted by key, and keys of two kinds may be equal.
fn find_entry(story: *const Story, kind: Kind, key: []const u8) ?u32 {
    const order = story.linked.state_order;
    var buffer: [state_keys.key_bytes_max]u8 = undefined;
    var low: u32 = 0;
    var high: u32 = @intCast(order.len);
    for (0..33) |_| {
        if (low >= high) break;
        const middle = low + (high - low) / 2;
        if (std.mem.lessThan(u8, key_of(story, order[middle], &buffer), key)) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    assert(low >= high);
    var index = low;
    for (0..std.enums.values(Kind).len) |_| {
        if (index == order.len) return null;
        const entry = order[index];
        if (!std.mem.eql(u8, key_of(story, entry, &buffer), key)) return null;
        if (entry.kind_of() == kind) return entry.record;
        index += 1;
    }
    return null;
}

/// The unnamed option that had `key` while its title had no line ID (§8.11.2), if the story
/// has it: its cue's path, and a stand-in worked out from its title as it still is.
fn find_stand_in(story: *const Story, key: []const u8) ?u32 {
    const mark = std.mem.lastIndexOf(u8, key, state_keys.title_mark) orelse return null;
    if (mark == 0) return null;
    const cue = find_entry(story, .cue, key[0..mark]) orelse return null;
    const linked = story.linked;
    const owners = &story.places.owners;
    const keys = linked.state_keys(owners);
    for (linked.tables.options, owners.option_cues, 0..) |option, option_cue, record| {
        if (option_cue != cue) continue;
        if (!option.declaration.is_none() or !option.flags.title) continue;
        var buffer: [state_keys.key_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A key fits its longest.
        keys.write_stand_in(@intCast(record), &writer) catch unreachable;
        if (std.mem.eql(u8, writer.buffered(), key)) return @intCast(record);
    }
    return null;
}

fn key_of(story: *const Story, entry: Entry, buffer: []u8) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    // A key fits its longest.
    story.write_state_key(entry, &writer) catch unreachable;
    return writer.buffered();
}
