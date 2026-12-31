//! The story's state (spec §8.1): what a save holds, in buffers carved once at init.
//!
//! Each variable has words of its own, as many as a value of its kind can take
//! (`value_words`): a text the longest text value's, a set a part for every enum, a kind
//! the link didn't settle the more of the two, and every other kind none. So a store never
//! runs out of room and the state needs no collector. A text or set held in the state names
//! its words there.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");

const values = runtime.values;
const Value = values.Value;
const Heap = values.Heap;
const Linked = compiler.story_linked.Linked;
const VariableKind = compiler.story_linked.VariableKind;
const Tree = compiler.story_tree.Tree;
const Carver = compiler.memory_carver.Carver;
const Target = core.code.Target;
const Site = @import("variations.zig").Site;

pub const none = std.math.maxInt(u32);

/// A visit (§8.1.3): the area, and its visit number then. An area's cue and options count
/// their own area's visits; a character's side cue and its options have no area, and count
/// the visits of each area the cue joins (§8.3.3).
pub const Visit = struct {
    area: u32 = none,
    number: u32 = 0,

    pub fn equals(left: Visit, right: Visit) bool {
        assert((left.area == none) == (left.number == 0));
        assert((right.area == none) == (right.number == 0));
        return left.area == right.area and left.number == right.number;
    }
};

/// A cue's history (§8.1.3).
pub const CueHistory = struct {
    count: u32 = 0,
    /// The pick number at which it last played, `none` if it never did.
    last_pick: u32 = none,
    /// The visit in which it last played, and its count in that visit.
    visit: Visit = .{},
    visit_count: u32 = 0,
    /// The number of the visit in which its rows last ran, 0 if they never did: a visit of
    /// `visit.area`, as a character's side cue has its rows due in each new area.
    rows_visit: u32 = 0,

    /// The cue plays in `visit`, at the pick number `pick`; its rows run if they are due.
    pub fn play(history: *CueHistory, visit: Visit, pick: u32, due: bool) void {
        assert(visit.number > 0);
        history.count += 1;
        history.last_pick = pick;
        if (!history.visit.equals(visit)) {
            history.visit = visit;
            history.visit_count = 0;
        }
        history.visit_count += 1;
        if (due) history.rows_visit = visit.number;
        assert(history.visit_count <= history.count);
    }

    /// Whether the cue's rows have run in `visit`.
    pub fn rows_ran_in(history: *const CueHistory, visit: Visit) bool {
        assert(visit.number > 0);
        return history.visit.area == visit.area and history.rows_visit == visit.number;
    }

    /// The visit it last played in is no more: what it counts beyond visits stays.
    pub fn forget_visit(history: *CueHistory) void {
        history.visit = .{};
        history.visit_count = 0;
        history.rows_visit = 0;
    }
};

/// An option's history (§8.1.4).
pub const OptionHistory = struct {
    count: u32 = 0,
    last_pick: u32 = none,
    /// The visit of its last pick, and its count in that visit.
    visit: Visit = .{},
    visit_count: u32 = 0,

    /// The option is picked in `visit`; the pick number `pick` has gone up already.
    pub fn take(history: *OptionHistory, visit: Visit, pick: u32) void {
        assert(visit.number > 0);
        history.count += 1;
        history.last_pick = pick;
        if (!history.visit.equals(visit)) {
            history.visit = visit;
            history.visit_count = 0;
        }
        history.visit_count += 1;
        assert(history.visit_count <= history.count);
    }

    /// The visit of its last pick is no more: its count and last pick stay.
    pub fn forget_visit(history: *OptionHistory) void {
        history.visit = .{};
        history.visit_count = 0;
    }
};

/// An area's history (§8.1.2): its visit number, and the pick number its latest visit
/// began at, for `@picks_since` (§6.5.4).
pub const AreaHistory = struct {
    visits: u32 = 0,
    visit_pick: u32 = none,
};

pub const Error = error{
    /// A variable given a value of another type than its starting value's (§13.3.3).
    TypeMismatch,
};

/// A history's counts (§6.5): `@times`, `@this_visit` and `@picks_since`.
pub const History = enum { times, this_visit, picks_since };

pub const State = struct {
    /// Each variable's value, by its record, if `held`: an area's variable holds one from
    /// its area's first visit on.
    values: []Value,
    held: []bool,
    /// Variable `v`'s words are `words[value_starts[v]..value_starts[v + 1]]`.
    value_starts: []u32,
    words: []u64,
    areas: []AreaHistory,
    cues: []CueHistory,
    options: []OptionHistory,
    /// One random stream per area (§8.13).
    streams: []u64,
    /// A shuffled area's round (§8.4.4): its cues in the round's order, each by its place
    /// among the area's, at the area's cues' records; the place in it of the next turn, the
    /// area's cue count once the round is over; and the cue the area took last, or `none`.
    round_orders: []u32,
    round_turns: []u32,
    round_lasts: []u32,
    /// Each variation site's counter and shuffle order (§8.1.6).
    sites: []Site,
    /// The pick number, `@turns()`.
    pick: u32 = 0,
    /// The current area, `none` before the first run.
    area: u32 = none,
    running: bool = false,

    /// The state's buffers for `linked`, fresh: no variable holds a value, and every history
    /// is empty.
    pub fn carve(carver: *Carver, linked: *const Linked) State {
        const sizes = linked.sizes();
        const set_words = set_words_max(&linked.tree);
        var words_total: u64 = 0;
        for (linked.variable_kinds) |kind| words_total += value_words(kind, set_words);
        const state: State = .{
            .values = carver.take(Value, sizes.variables),
            .held = carver.take(bool, sizes.variables),
            .value_starts = carver.take(u32, sizes.variables + 1),
            .words = carver.take(u64, words_total),
            .areas = carver.take(AreaHistory, sizes.areas),
            .cues = carver.take(CueHistory, sizes.cues),
            .options = carver.take(OptionHistory, sizes.options),
            .streams = carver.take(u64, sizes.streams),
            .round_orders = carver.take(u32, sizes.cues),
            .round_turns = carver.take(u32, sizes.areas),
            .round_lasts = carver.take(u32, sizes.areas),
            .sites = carver.take(Site, linked.tables.variation_sites.len),
        };
        if (carver.counting) return state;
        var start: u32 = 0;
        for (linked.variable_kinds, 0..) |kind, variable| {
            state.value_starts[variable] = start;
            start += value_words(kind, set_words);
        }
        state.value_starts[sizes.variables] = start;
        assert(start == state.words.len);
        var cleared = state;
        cleared.clear(linked);
        return cleared;
    }

    /// No variable holds a value, every history is empty, and no run was ever made.
    pub fn clear(state: *State, linked: *const Linked) void {
        assert(state.round_turns.len == linked.tables.areas.len);
        @memset(state.held, false);
        @memset(state.words, 0);
        @memset(state.areas, .{});
        @memset(state.cues, .{});
        @memset(state.options, .{});
        @memset(state.streams, 0);
        @memset(state.round_orders, 0);
        for (linked.tables.areas, state.round_turns) |area, *turn| turn.* = area.cues.count;
        @memset(state.round_lasts, none);
        @memset(state.sites, .{});
        state.pick = 0;
        state.area = none;
        state.running = false;
    }

    /// Everything `from` holds, a state of the same linked story, in this one's buffers.
    pub fn copy_from(state: *State, from: *const State) void {
        assert(state.values.ptr != from.values.ptr or state.values.len == 0);
        assert(std.mem.eql(u32, state.value_starts, from.value_starts));
        inline for (@typeInfo(State).@"struct".field_names) |name| {
            const field = &@field(state, name);
            if (@typeInfo(@TypeOf(field.*)) == .pointer) {
                @memcpy(field.*, @field(from, name));
            } else {
                field.* = @field(from, name);
            }
        }
    }

    /// The latest visit of `area`, a cue's or an option's; of the current area for `none`, a
    /// character's side cue's, which counts the area it joins (§8.3.3).
    pub fn visit_of(state: *const State, area: u32) Visit {
        const counted = if (area == none) state.area else area;
        assert(counted != none);
        const visits = state.areas[counted].visits;
        return if (visits == 0) .{} else .{ .area = counted, .number = visits };
    }

    /// Variable `variable` set to `value`, whose text or set is in `heap`: its type must be
    /// the variable's (§6.3), its kind's or, once it holds one, its value's.
    pub fn store(
        state: *State,
        kinds: []const VariableKind,
        variable: u32,
        value: Value,
        heap: *const Heap,
    ) Error!void {
        assert(variable < state.values.len);
        const kind = kinds[variable];
        if (kind != .unknown and kind != kind_of(value)) return error.TypeMismatch;
        if (state.held[variable] and kind_of(state.values[variable]) != kind_of(value)) {
            return error.TypeMismatch;
        }
        const start = state.value_starts[variable];
        const room = state.words[start..state.value_starts[variable + 1]];
        state.values[variable] = switch (value) {
            .text => |text| text: {
                const count = values.words_for(text.bytes);
                // A variable set to its own value copies onto itself.
                std.mem.copyForwards(u64, room[0..count], heap.words[text.start..][0..count]);
                break :text .{ .text = .{ .start = start, .bytes = text.bytes } };
            },
            .set => |set| set: {
                const words = heap.words[set.start..][0..set.words];
                std.mem.copyForwards(u64, room[0..set.words], words);
                break :set .{ .set = .{ .start = start, .words = set.words } };
            },
            .reference => unreachable,
            else => value,
        };
        state.held[variable] = true;
    }

    /// Variable `variable`'s value, its text or set copied onto `heap`; null if it holds none.
    pub fn read(state: *const State, variable: u32, heap: *Heap) values.Error!?Value {
        if (!state.held[variable]) return null;
        const value = state.values[variable];
        switch (value) {
            .text => return try heap.add_text(state.words_heap().text_bytes(value.text)),
            .set => |set| {
                const start = try heap.take(set.words);
                @memcpy(heap.words[start..][0..set.words], state.words[set.start..][0..set.words]);
                return .{ .set = .{ .start = start, .words = set.words } };
            },
            else => return value,
        }
    }

    /// `@times`, `@this_visit` or `@picks_since` of a cue, an option or an area (§6.5.2–4).
    pub fn history(state: *const State, which: History, target: Target) Error!i32 {
        const Counts = struct { count: u32, last_pick: u32, visit: Visit, visit_count: u32 };
        const counts: Counts = switch (target.kind) {
            .cue => counts: {
                const cue = state.cues[target.index];
                break :counts .{
                    .count = cue.count,
                    .last_pick = cue.last_pick,
                    .visit = cue.visit,
                    .visit_count = cue.visit_count,
                };
            },
            .option => counts: {
                const option = state.options[target.index];
                break :counts .{
                    .count = option.count,
                    .last_pick = option.last_pick,
                    .visit = option.visit,
                    .visit_count = option.visit_count,
                };
            },
            .area => .{
                .count = state.areas[target.index].visits,
                .last_pick = state.areas[target.index].visit_pick,
                .visit = .{},
                .visit_count = 0,
            },
            else => return error.TypeMismatch,
        };
        switch (which) {
            .times => return @intCast(counts.count),
            .this_visit => {
                // `@this_visit` of an area is a link error (§6.5.3).
                if (target.kind == .area) return error.TypeMismatch;
                // Of its area's latest visit; a character's side cue's, of the area it joined
                // last.
                if (counts.visit.area == none) return 0;
                const latest = state.visit_of(counts.visit.area);
                return if (counts.visit.equals(latest)) @intCast(counts.visit_count) else 0;
            },
            .picks_since => {
                if (counts.last_pick == none) return -1;
                return @intCast(state.pick - counts.last_pick);
            },
        }
    }

    /// The state's words as a heap, read only, for the values it holds.
    pub fn words_heap(state: *const State) Heap {
        return .{ .words = state.words, .top = @intCast(state.words.len) };
    }
};

/// The kind a value is of.
pub fn kind_of(value: Value) VariableKind {
    return switch (value) {
        .whole => .whole,
        .decimal => .decimal,
        .truth => .truth,
        .text => .text,
        .set => .set,
        .plural => .plural,
        .data => .data,
        .reference => unreachable,
    };
}

/// The words a variable of `kind` takes, where a set takes at most `set_words`.
pub fn value_words(kind: VariableKind, set_words: u32) u32 {
    const text_words = values.words_for(limits.text_value_bytes_max);
    return switch (kind) {
        .whole, .decimal, .truth, .plural, .data => 0,
        .text => text_words,
        .set => set_words,
        .unknown => @max(text_words, set_words),
    };
}

/// The words of a set that holds every item: a part for each enum, its header word and its
/// bitmap.
pub fn set_words_max(tree: *const Tree) u32 {
    var enum_declarations: [limits.enums_max]u32 = undefined;
    var items: [limits.enums_max]u32 = @splat(0);
    var enums: u32 = 0;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        assert(enums < limits.enums_max);
        enum_declarations[enums] = @intCast(index);
        enums += 1;
    }
    for (tree.declarations) |declaration| {
        if (declaration.kind != .item) continue;
        const place = std.mem.indexOfScalar(u32, enum_declarations[0..enums], declaration.scope);
        items[place.?] += 1;
    }
    var total: u32 = 0;
    for (items[0..enums]) |count| total += 1 + (count + 63) / 64;
    assert(total <= enums * (1 + limits.items_per_enum_max / 64));
    return total;
}
