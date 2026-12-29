//! The save (spec §8.1, §8.11; docs/save_format.md): the story's state as canonical bytes,
//! every entry under its key, in the state order the link worked out, and their hash
//! (§11.3.6). Items are saved by name and data values by their paths, never by number, so
//! a patch may add, remove or sort them.
//!
//! The run is saved as the bodies that wait, each by its key and the ordinal of the `ask`
//! or the waiting use it waits at, the cue whose own menu waits, the waiting use's
//! arguments and the cues that played in the step that waits; the menu is rebuilt on load.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const rows = @import("rows.zig");
const events = @import("events.zig");
const Story = @import("story.zig").Story;
const Visit = @import("state.zig").Visit;

const values = runtime.values;
const Value = values.Value;
const Heap = values.Heap;
const Opcode = core.code.Opcode;
const Target = core.code.Target;
const CodeRange = compiler.unit.unit_tables.CodeRange;
const Tree = compiler.story_tree.Tree;
const Carver = compiler.memory_carver.Carver;
const Document = kreate_data.document.Document;
const state_keys = compiler.story_state_keys;
const Entry = state_keys.Entry;
const Writer = std.Io.Writer;

const Path = compiler.story_state_keys.Path;
const none = std.math.maxInt(u32);

pub const magic = "KREATESV";
pub const format_version: u32 = 2;

pub const Error = error{
    /// A pick or a `resume` waits for its step (§11.1.1): a save comes before it or after
    /// the step.
    StepPending,
} || Writer.Error;

/// The story's items in their names' order, worked out once at init, so a set is saved
/// sorted without sorting, and a load finds an item by its name.
pub const ItemOrder = struct {
    /// Each item by its place among the story's, an index of `Enums.item_names`.
    by_name: []u32,
    /// Each item's enum, by the item's place among the story's.
    enums: []u32,
    /// A load's marks, an item each, for the set it builds.
    marks: []bool,

    pub fn carve(carver: *Carver, tree: *const Tree) ItemOrder {
        var items: u32 = 0;
        for (tree.declarations) |declaration| items += @intFromBool(declaration.kind == .item);
        return .{
            .by_name = carver.take(u32, items),
            .enums = carver.take(u32, items),
            .marks = carver.take(bool, items),
        };
    }

    /// The place among the story's of the item named `name`.
    pub fn find(order: *const ItemOrder, enums: *const values.Enums, name: []const u8) ?u32 {
        var low: u32 = 0;
        var high: u32 = @intCast(order.by_name.len);
        for (0..33) |_| {
            if (low >= high) break;
            const middle = low + (high - low) / 2;
            const middle_name = enums.item_names[order.by_name[middle]];
            switch (std.mem.order(u8, middle_name, name)) {
                .lt => low = middle + 1,
                .gt => high = middle,
                .eq => return order.by_name[middle],
            }
        }
        assert(low >= high);
        return null;
    }

    pub fn sort(order: *const ItemOrder, enums: *const values.Enums) void {
        assert(order.by_name.len == enums.item_names.len);
        assert(enums.item_starts[enums.count()] == enums.item_names.len);
        for (0..enums.count()) |enum_index| {
            const start = enums.item_starts[enum_index];
            const end = enums.item_starts[enum_index + 1];
            @memset(order.enums[start..end], @intCast(enum_index));
        }
        for (order.by_name, 0..) |*item, place| item.* = @intCast(place);
        std.mem.sort(u32, order.by_name, enums, item_less);
    }

    fn item_less(enums: *const values.Enums, left: u32, right: u32) bool {
        return std.mem.lessThan(u8, enums.item_names[left], enums.item_names[right]);
    }
};

/// Writes the save of `story` (docs/save_format.md).
pub fn save(story: *const Story, writer: *Writer) Error!void {
    const run = &story.run;
    if (run.picked != none or run.resumed) return error.StepPending;
    assert(run.mode == .step and !run.stepping);
    const linked = story.linked;
    const state = &story.state;
    assert(linked.state_order.len == state_keys.entries_count(&linked.tables));
    try writer.writeAll(magic);
    try write_u32(writer, format_version);
    try write_u32(writer, @intCast(linked.state_order.len));
    try write_u32(writer, state.pick);
    try writer.writeByte(@intFromBool(state.running));
    const area: ?Entry = if (state.area == none) null else .of(.area, state.area);
    try write_key(story, area, writer);
    for (linked.state_order) |entry| try write_entry(story, entry, writer);
    try write_run(story, writer);
    try write_queue(story, writer);
}

/// The bytes `save` writes.
pub fn save_bytes(story: *const Story) error{StepPending}!u64 {
    var discarding: Writer.Discarding = .init(&.{});
    save(story, &discarding.writer) catch |err| switch (err) {
        error.StepPending => return error.StepPending,
        // Discarding never fails.
        error.WriteFailed => unreachable,
    };
    const count = discarding.fullCount();
    assert(count > magic.len);
    return count;
}

/// `std.hash.Wyhash` with seed 0 over the bytes `save` writes, without writing them.
pub fn state_hash(story: *const Story) error{StepPending}!u64 {
    var buffer: [256]u8 = undefined;
    var hashing: Writer.Hashing(std.hash.Wyhash) = .initHasher(.init(0), &buffer);
    save(story, &hashing.writer) catch |err| switch (err) {
        error.StepPending => return error.StepPending,
        // Hashing never fails.
        error.WriteFailed => unreachable,
    };
    hashing.writer.flush() catch unreachable;
    assert(hashing.writer.end == 0);
    return hashing.hasher.final();
}

fn write_entry(story: *const Story, entry: Entry, writer: *Writer) Writer.Error!void {
    const state = &story.state;
    const record = entry.record;
    try writer.writeByte(@intCast(entry.kind));
    try write_key(story, entry, writer);
    switch (entry.kind_of()) {
        .variable => {
            const held = state.held[record];
            try writer.writeByte(@intFromBool(held));
            const heap = state.words_heap();
            if (held) try write_value(story, state.values[record], &heap, writer);
        },
        .area => try write_area(story, record, writer),
        .cue => {
            const cue = state.cues[record];
            try write_u32(writer, cue.count);
            try write_u32(writer, cue.last_pick);
            try write_visit(story, cue.visit, story.places.cue_areas[record], writer);
            try write_u32(writer, cue.visit_count);
            try write_u32(writer, cue.rows_visit);
        },
        .option => {
            const option = state.options[record];
            try write_u32(writer, option.count);
            try write_u32(writer, option.last_pick);
            try write_visit(story, option.visit, story.places.option_areas[record], writer);
            try write_u32(writer, option.visit_count);
        },
        .site => {
            const site = state.sites[record];
            try write_u32(writer, site.count);
            try writer.writeInt(u64, site.order, .little);
        },
    }
}

/// A visit: its area's key, empty for one of `own_area`, the area the cue or the option
/// stands in, and its number.
fn write_visit(
    story: *const Story,
    visit: Visit,
    own_area: u32,
    writer: *Writer,
) Writer.Error!void {
    assert((visit.area == none) == (visit.number == 0));
    assert(visit.area == none or own_area == none or visit.area == own_area);
    const joined: ?Entry = if (own_area == none and visit.area != none)
        .of(.area, visit.area)
    else
        null;
    try write_key(story, joined, writer);
    try write_u32(writer, visit.number);
}

/// An area's history, its stream and its round: the cues left in it, and the last taken.
fn write_area(story: *const Story, area: u32, writer: *Writer) Writer.Error!void {
    const state = &story.state;
    assert(state.streams.len == state.areas.len);
    const history = state.areas[area];
    try write_u32(writer, history.visits);
    try write_u32(writer, history.visit_pick);
    try writer.writeInt(u64, state.streams[area], .little);
    const cues = story.linked.tables.areas[area].cues;
    const turn = state.round_turns[area];
    assert(turn <= cues.count);
    const left = state.round_orders[cues.start..][0..cues.count][turn..];
    try write_u32(writer, @intCast(left.len));
    for (left) |place| try write_text(writer, cue_name(story, cues.start + place));
    const last = state.round_lasts[area];
    try write_text(writer, if (last == none) "" else cue_name(story, last));
}

fn cue_name(story: *const Story, cue: u32) []const u8 {
    const tree = &story.linked.tree;
    const declaration = story.linked.tables.cues[cue].declaration.to_int();
    return tree.strings.get(tree.declarations[declaration].name);
}

/// What waits (§8.1.7): its kind, the cue whose own menu it is or whose side cue's rows
/// wait, the side cues that joined it, the bodies that wait, the use's arguments and the
/// cues that played in the step.
fn write_run(story: *const Story, writer: *Writer) Writer.Error!void {
    const run = &story.run;
    const waits: u8 = if (run.use_waiting) 2 else if (run.waiting) 1 else 0;
    assert(story.state.running or waits == 0);
    try writer.writeByte(waits);
    const frames = if (waits == 0) 0 else run.frames_count;
    assert(frames <= limits.waiting_asks_max);
    assert(waits != 2 or frames > 0);
    // The cue whose own menu waits, or whose side cue's rows do.
    const in_menu = waits == 1 and frames == 0;
    const joining = frames > 0 and is_side_cue(story, run.frames[0]);
    const menu_cue: ?Entry = if (in_menu or joining) .of(.cue, run.menu_cue) else null;
    try write_key(story, menu_cue, writer);
    const joined = if (menu_cue == null) &.{} else run.joined_cues();
    assert(!joining or run.has_joined(run.frames[0].record));
    try write_u32(writer, @intCast(joined.len));
    for (joined) |cue| try write_key(story, .of(.cue, cue), writer);
    try write_u32(writer, frames);
    for (run.frames[0..frames], 0..) |frame, index| {
        const use_waits = run.use_waiting and index + 1 == frames;
        try write_body(story, frame, use_waits, writer);
    }
    const arguments = if (run.use_waiting) run.use_arguments[0..run.use_arguments_count] else &.{};
    try write_u32(writer, @intCast(arguments.len));
    for (arguments) |argument| try write_value(story, argument, &run.heap, writer);
    // A cue's own menu begins a new step with its pick; an `ask`'s goes on in its own.
    var played: u32 = 0;
    if (frames > 0) {
        for (run.played) |cue_played| played += @intFromBool(cue_played);
    }
    try write_u32(writer, played);
    if (played == 0) return;
    for (story.linked.state_order) |entry| {
        if (entry.kind_of() != .cue or !run.played[entry.record]) continue;
        try write_key(story, entry, writer);
    }
}

/// Whether `frame` holds a side cue's rows, which joined `Run.menu_cue`.
pub fn is_side_cue(story: *const Story, frame: rows.Frame) bool {
    return frame.kind == .cue and story.linked.tables.cues[frame.record].flags.side;
}

/// A body that waits: a cue's or an option's rows, and the ordinal of the `ask`, or of the
/// waiting use, its frame waits after.
fn write_body(
    story: *const Story,
    frame: rows.Frame,
    use_waits: bool,
    writer: *Writer,
) Writer.Error!void {
    const tables = &story.linked.tables;
    const entry: Entry, const body: CodeRange = switch (frame.kind) {
        .cue => .{ .of(.cue, frame.record), tables.cues[frame.record].rows },
        .option => .{ .of(.option, frame.record), tables.options[frame.record].rows },
        // Neither an `ask` nor a waiting use stands in a routine (§5.4), and a refusal's
        // frame ends before its menu waits again.
        .refusal, .routine => unreachable,
    };
    assert(frame.at > body.start and frame.at <= body.start + body.count);
    try writer.writeByte(@intCast(entry.kind));
    try write_key(story, entry, writer);
    try write_u32(writer, ordinal(story, body.start, frame.at, use_waits));
}

/// The ordinal of the row before `at` among the rows from `start` like it: `ask` rows, or
/// uses of waiting routines.
fn ordinal(story: *const Story, start: u32, at: u32, use_waits: bool) u32 {
    const tables = &story.linked.tables;
    const opcodes = tables.code_opcodes[start..at];
    const operands = tables.code_operands[start..at];
    const waiting: Opcode = if (use_waits) .run else .ask;
    assert(opcodes[opcodes.len - 1] == @backingInt(waiting));
    var count: u32 = 0;
    for (opcodes, operands) |byte, operand| {
        if (byte != @backingInt(waiting)) continue;
        if (!use_waits) {
            count += 1;
            continue;
        }
        const target: Target = @bitCast(operand);
        assert(target.kind == .routine);
        count += @intFromBool(tables.routines[target.index].flags.wait);
    }
    assert(count >= 1);
    return count;
}

/// The events that wait for the run to end (§8.1.8), in arrival order, each its kind, its
/// actor's path, its item's name, and its settings by their names' order.
fn write_queue(story: *const Story, writer: *Writer) Writer.Error!void {
    const run = &story.run;
    const tree = &story.linked.tree;
    assert(run.queue_count <= run.queue.len);
    try write_u32(writer, run.queue_count);
    for (run.queue[0..run.queue_count]) |queued| {
        const event = queued.event;
        try writer.writeByte(@intCast(@backingInt(event.kind)));
        try write_actor(story, event.actor, writer);
        const item = if (event.item == none) "" else item_name: {
            assert(tree.declarations[event.item].kind == .item);
            break :item_name tree.strings.get(tree.declarations[event.item].name);
        };
        try write_text(writer, item);
        const settings = run.queue_settings[queued.settings.start..][0..queued.settings.count];
        try write_u32(writer, @intCast(settings.len));
        var previous: ?[]const u8 = null;
        for (settings) |_| {
            const setting = settings[next_setting(settings, previous)];
            try write_text(writer, setting.name);
            try write_value(story, setting.value, &run.queue_heap, writer);
            previous = setting.name;
        }
    }
}

/// The path of an event's `actor`, a character or a prop, empty for `none`.
fn write_actor(story: *const Story, actor: u32, writer: *Writer) Writer.Error!void {
    if (actor == none) return write_text(writer, "");
    const tree = &story.linked.tree;
    var buffer: [Path.bytes_max]u8 = undefined;
    var fixed: Writer = .fixed(&buffer);
    const path: Path = .of(tree, actor);
    // A path fits `bytes_max`.
    path.write(tree, &fixed) catch unreachable;
    try write_text(writer, fixed.buffered());
}

/// The place of the setting whose name comes first after `previous`; names are distinct.
fn next_setting(settings: []const events.EventSetting, previous: ?[]const u8) u32 {
    assert(settings.len <= limits.settings_per_event_max);
    var best: u32 = none;
    for (settings, 0..) |setting, place| {
        if (previous) |name| {
            if (!std.mem.lessThan(u8, name, setting.name)) continue;
        }
        if (best == none or std.mem.lessThan(u8, setting.name, settings[best].name)) {
            best = @intCast(place);
        }
    }
    assert(best != none);
    return best;
}

fn write_value(
    story: *const Story,
    value: Value,
    heap: *const Heap,
    writer: *Writer,
) Writer.Error!void {
    const tag: u8 = switch (value) {
        .whole => 0,
        .decimal => 1,
        .truth => 2,
        .text => 3,
        .set => 4,
        .data => 5,
        .plural => 6,
        .reference => unreachable,
    };
    try writer.writeByte(tag);
    switch (value) {
        .whole => |whole| try writer.writeInt(i32, whole, .little),
        .decimal => |decimal| try write_u32(writer, @bitCast(decimal)),
        .truth => |truth| try writer.writeByte(@intFromBool(truth)),
        .text => |text| try write_text(writer, heap.text_bytes(text)),
        .set => |set| try write_set(story, heap.words[set.start..][0..set.words], writer),
        .data, .plural => |node| try write_data_path(story, node, writer),
        .reference => unreachable,
    }
}

/// A set's items' names, in their order.
fn write_set(story: *const Story, words: []const u64, writer: *Writer) Writer.Error!void {
    const enums = &story.starting.enums_table;
    const order = &story.item_order;
    var count: u32 = 0;
    for (order.by_name) |item| {
        const enum_index = order.enums[item];
        count += @intFromBool(holds(words, enum_index, item - enums.item_starts[enum_index]));
    }
    try write_u32(writer, count);
    for (order.by_name) |item| {
        const enum_index = order.enums[item];
        if (!holds(words, enum_index, item - enums.item_starts[enum_index])) continue;
        try write_text(writer, enums.item_names[item]);
    }
}

/// Whether the set of `words` holds the item at `place` of `enum_index`.
fn holds(words: []const u64, enum_index: u32, place: u32) bool {
    var parts: values.Parts = .{ .words = words };
    for (0..limits.enums_max + 1) |_| {
        const part = parts.next() orelse return false;
        if (part.enum_index != enum_index) continue;
        assert(place / 64 < part.bitmap.len);
        return part.bitmap[place / 64] & (@as(u64, 1) << @intCast(place % 64)) != 0;
    }
    unreachable;
}

/// A data value's path: its data file's path as a text, then its steps from the document's
/// root (docs/save_format.md).
fn write_data_path(story: *const Story, node: values.Node, writer: *Writer) Writer.Error!void {
    const linked = story.linked;
    var discarding: Writer.Discarding = .init(&.{});
    // Discarding never fails.
    write_data_file_path(&linked.tree, node.data_file, &discarding.writer) catch unreachable;
    try write_u32(writer, @intCast(discarding.fullCount()));
    try write_data_file_path(&linked.tree, node.data_file, writer);
    const document = &linked.documents.reads[node.data_file].?.document;
    var steps: [limits.data_nesting_max]DataStep = undefined;
    var count: u32 = 0;
    var at: u32 = Document.root;
    while (at != node.node) {
        assert(count < steps.len);
        steps[count] = data_step(document, at, node.node);
        at = steps[count].value;
        count += 1;
    }
    try write_u32(writer, count);
    for (steps[0..count]) |step_taken| {
        try writer.writeByte(@backingInt(step_taken.kind));
        switch (step_taken.kind) {
            .field => try write_text(writer, document.name(step_taken.child)),
            .entry => {
                var buffer: [limits.text_value_bytes_max]u8 = undefined;
                const span = document.text(step_taken.child);
                // A key the check read fits.
                const key = kreate_data.values.decode_string(.string_escaped, span, &buffer) catch
                    unreachable;
                try write_text(writer, key);
            },
            .element => try write_u32(writer, step_taken.place),
        }
    }
}

/// The bytes of a data file's path, at most: its folders' names and its own, and the dots.
pub const data_file_path_bytes_max = (limits.folder_depth_max + 1) *
    (limits.line_token_bytes_max + 1);

/// A data file's folders' names and its own, joined by `.`.
pub fn write_data_file_path(tree: *const Tree, data_file: u32, writer: *Writer) Writer.Error!void {
    const file = tree.data_files[data_file];
    try write_folders(tree, file.folder, writer);
    try writer.writeAll(tree.strings.get(file.name));
}

/// A step into a data value: a struct's field, a map's entry or an array's element.
pub const DataStepKind = enum(u8) { field, entry, element };

const DataStep = struct {
    kind: DataStepKind,
    /// The field, entry or element node, its place among its container's children, and
    /// the value it steps to.
    child: u32,
    place: u32,
    value: u32,
};

/// The step from the node at `at` toward `target`, below it: a node's children follow it,
/// each child's own nodes before the next child, so it is the last child at or before
/// `target`. A data value never stands in a union: a union's value is an item.
fn data_step(document: *const Document, at: u32, target: u32) DataStep {
    assert(at < target);
    const found = document.node(at);
    assert(found.tag.is_container());
    var child = found.first_child;
    var chosen: u32 = none;
    var place: u32 = 0;
    for (0..found.child_count) |index| {
        if (child > target) break;
        chosen = child;
        place = @intCast(index);
        child = document.node(child).next_sibling;
    }
    assert(chosen != none);
    const kind: DataStepKind = switch (found.tag) {
        .@"struct" => .field,
        .map => .entry,
        .array => .element,
        else => unreachable,
    };
    const value = if (kind == .element) chosen else document.value(chosen);
    return .{ .kind = kind, .child = chosen, .place = place, .value = value };
}

/// The names of `folder` and the folders above it, the root's excepted, each with a `.`.
fn write_folders(tree: *const Tree, folder: u32, writer: *Writer) Writer.Error!void {
    var folders: [limits.folder_depth_max + 1]u32 = undefined;
    var count: u32 = 0;
    var at = folder;
    while (tree.folders[at].parent != none) : (at = tree.folders[at].parent) {
        assert(count < folders.len);
        folders[count] = at;
        count += 1;
    }
    for (0..count) |back| {
        try writer.writeAll(tree.strings.get(tree.folders[folders[count - 1 - back]].name));
        try writer.writeAll(".");
    }
}

/// An entry's key as a text, or an empty text for none.
fn write_key(story: *const Story, entry: ?Entry, writer: *Writer) Writer.Error!void {
    const given = entry orelse return write_text(writer, "");
    var buffer: [state_keys.key_bytes_max]u8 = undefined;
    var fixed: Writer = .fixed(&buffer);
    // A key fits its longest.
    story.write_state_key(given, &fixed) catch unreachable;
    assert(fixed.end > 0);
    try write_text(writer, fixed.buffered());
}

fn write_text(writer: *Writer, bytes: []const u8) Writer.Error!void {
    assert(bytes.len <= std.math.maxInt(u32));
    try write_u32(writer, @intCast(bytes.len));
    try writer.writeAll(bytes);
}

fn write_u32(writer: *Writer, value: u32) Writer.Error!void {
    try writer.writeInt(u32, value, .little);
}
