//! The view *Variables* (spec §11.6.3): what the story that plays holds. One half has the
//! expressions that the writer watches, its variables and what its extern functions give, whose
//! values are changed where they stand, the other how often each area, cue and option played,
//! which can be marked as seen. What the last turn changed stands out.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const core = @import("core");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const player = @import("player.zig");
const travel = @import("travel.zig");
const watched = @import("watched.zig");

const Fact = boundary.Fact;
const Row = boundary.Row;
const Watch = boundary.Watch;

pub const surface_id = "kreate.variables";
/// As long as an expression is at most.
const value_bytes_max = 1024;
const value_points_max: f32 = 160;
/// An expression, which is text of the writer's, needs more of a row than a name.
const watch_points_max: f32 = 100;

const Half = enum { values, plays };

var list: list_view.List = .{};
var half: Half = .values;
/// Only what has these letters is shown.
var wanted_memory: [128]u8 = @splat(0);
/// What the writer changes: nothing, the value of the fact whose path is in the memory, which
/// is so long, or the watched expression at an index, which is their count for one more.
var edited: union(enum) { nothing, value: u32, watch: u32 } = .nothing;
var edited_memory: [boundary.words_bytes_max]u8 = undefined;
var is_focus_wanted = false;
/// What the rows of this frame are of.
var table: Table = .empty;

pub fn draw_variables(_: ?*anyopaque) anyerror!dvui.App.Result {
    const host = sdk.host();
    if (host.activeDoc()) |document| {
        const path = document.owner.documentPath(document);
        if (language.can_play(path)) player.follow(path);
    }
    if (!player.has_story()) {
        edited = .nothing;
        const is_closed = player.current().state == .closed;
        list_view.note(if (is_closed) "No story is open." else "The story has to link first.");
        return .ok;
    }
    const wanted = draw_head();
    table = try make_table(player.current(), half, wanted, host.arena());
    defer table = .empty;
    const choice = list.draw(.{
        .rows = table.rows,
        .place = .none,
        .draw_end = draw_end,
        .draw_entry = draw_entry,
        // Without letters, the values have at least the row that adds one to watch.
        .nothing = if (wanted.len > 0) "Nothing has these letters." else "The story has no areas.",
    }) orelse return .ok;
    switch (table.items[choice.row]) {
        .heading => {},
        .fact => |fact| travel.go_to(&.{
            .path = fact.file.slice(),
            .line = fact.line,
            .column = fact.column,
        }),
        .watch => |index| edit_watch(index),
        .adding => edit_watch(@intCast(player.current().watches.len)),
    }
    return .ok;
}

/// The halves, and the letters that are looked for.
fn draw_head() []const u8 {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .padding = .{ .x = 6, .y = 4, .w = 6, .h = 4 },
    });
    defer row.deinit();
    for ([_]Half{ .plays, .values }) |one| {
        const title = switch (one) {
            .values => "Values",
            .plays => "Plays",
        };
        if (list_view.choice_button(title, @backingInt(one), one == half)) {
            half = one;
            edited = .nothing;
        }
    }
    var entry: dvui.TextEntryWidget = undefined;
    entry.init(@src(), .{
        .placeholder = "Filter",
        .text = .{ .buffer = &wanted_memory },
    }, .{ .expand = .horizontal, .background = false });
    defer entry.deinit();
    entry.processEvents();
    entry.draw();
    _ = core.widgets.textEntryMenu(&entry);
    return std.mem.trim(u8, entry.getText(), " ");
}

const Table = struct {
    rows: []const Row,
    /// What each row is.
    items: []const Item,

    const empty: Table = .{ .rows = &.{}, .items = &.{} };
};

const Item = union(enum) {
    /// Of a level, or of what is watched.
    heading,
    fact: *const Fact,
    /// The index of an expression that is watched.
    watch: u32,
    /// Adds another.
    adding,
};

/// The rows of a half of `scene`: each has the letters `wanted`, in any case.
fn make_table(
    scene: *const boundary.Scene,
    shown: Half,
    wanted: []const u8,
    arena: std.mem.Allocator,
) !Table {
    const facts = scene.facts.slice();
    const watches = scene.watches.slice();
    const rows = try arena.alloc(Row, 2 * facts.len + watches.len + 2);
    const items = try arena.alloc(Item, rows.len);
    const watches_count = if (shown == .values) add_watches(watches, wanted, rows, items) else 0;
    const facts_count =
        add_facts(facts, shown, wanted, rows[watches_count..], items[watches_count..]);
    const count = watches_count + facts_count;
    return .{ .rows = rows[0..count], .items = items[0..count] };
}

/// A row for each expression, with one before them, and after them one that adds another.
fn add_watches(watches: []const Watch, wanted: []const u8, rows: []Row, items: []Item) u32 {
    var count: u32 = 1;
    for (watches, 0..) |*watch, index| {
        const text = watch.text.slice();
        if (std.ascii.findIgnoreCase(text, wanted) == null) continue;
        rows[count] = .{ .text = .of(text), .kind = .value, .depth = 1 };
        items[count] = .{ .watch = @intCast(index) };
        count += 1;
    }
    if (wanted.len == 0 and watches.len < boundary.watches_max) {
        rows[count] = .{ .text = .of("Watch an expression…"), .kind = .add, .depth = 1 };
        items[count] = .adding;
        count += 1;
    }
    if (count == 1) return 0;
    rows[0] = .{ .text = .of("Watched"), .kind = .watch };
    items[0] = .heading;
    return count;
}

/// A row for each fact of the half, with one before those of a level.
fn add_facts(
    facts: []const Fact,
    shown: Half,
    wanted: []const u8,
    rows: []Row,
    items: []Item,
) u32 {
    var count: u32 = 0;
    var level_before: ?[]const u8 = null;
    for (facts) |*fact| {
        if (fact.kind.has_value() != (shown == .values)) continue;
        const path = fact.path.slice();
        if (std.ascii.findIgnoreCase(path, wanted) == null) continue;
        const level = fact.level.slice();
        if (level_before == null or !std.mem.eql(u8, level_before.?, level)) {
            const name = if (level.len > 0) level else "In every level";
            rows[count] = .{ .text = .of(name), .kind = .level };
            items[count] = .heading;
            count += 1;
            level_before = level;
        }
        const within = if (level.len > 0) path[level.len + 1 ..] else path;
        const last = if (std.mem.lastIndexOfScalar(u8, path, '.')) |dot| dot + 1 else 0;
        // A cue stands below its area.
        const is_inner = fact.kind == .cue or fact.kind == .option;
        rows[count] = .{
            .text = .of(if (is_inner) path[last..] else within),
            .kind = switch (fact.kind) {
                .variable => .variable,
                .function => .function,
                .area => .area,
                .cue => .cue,
                .option => .value,
            },
            .depth = if (is_inner) 2 else 1,
        };
        items[count] = .{ .fact = fact };
        count += 1;
    }
    return count;
}

/// What stands at a row's right: the value, or how often it played.
fn draw_end(index: u32, is_hovered: bool) void {
    switch (table.items[index]) {
        .heading, .adding => {},
        .watch => |number| draw_watch(number, is_hovered),
        .fact => |fact| if (fact.kind.has_value())
            draw_fact(fact)
        else
            draw_count(fact, is_hovered),
    }
}

/// The value of an expression, or why it has none, and what takes it away.
fn draw_watch(index: u32, is_hovered: bool) void {
    if (is_watch_edited(index)) return;
    const watch = &player.current().watches.slice()[index];
    const value = watch.value.slice();
    const look: Look = if (watch.is_failure)
        .failure
    else if (watch.is_changed) .changed else .plain;
    if (value.len > 0) {
        const shown = draw_value(value, look, watch_points_max);
        core.widgets.tooltip(@src(), .{
            .active_rect = shown.borderRectScale().r,
        }, "{s}", .{value}, .{});
    }
    if (is_hovered and list_view.small_icon("Watch it no more", lucide.x, 1)) {
        _ = watched.change(index, "");
    }
}

fn draw_fact(fact: *const Fact) void {
    if (is_edited(fact)) return draw_value_entry(fact);
    const value = fact.value.slice();
    if (value.len == 0) {
        _ = draw_value("not visited yet", .plain, value_points_max);
        return;
    }
    const shown = draw_value(value, if (fact.is_changed) .changed else .plain, value_points_max);
    core.widgets.tooltip(@src(), .{
        .active_rect = shown.borderRectScale().r,
    }, "{s}{s}", .{ fact.type.slice(), keeping_text(fact) }, .{});
    if (dvui.clicked(&shown, .{ .hover_cursor = .ibeam })) edit(fact);
}

fn keeping_text(fact: *const Fact) []const u8 {
    if (fact.kind == .function) return ", from the game";
    return switch (fact.keeping) {
        .story => ", kept for the whole story",
        .level => ", kept until its level is reset",
        .visit => ", kept until its area's next visit",
    };
}

const Look = enum { plain, changed, failure };

/// A value, or what stands in its place.
fn draw_value(text: []const u8, look: Look, points_max: f32) dvui.WidgetData {
    const color = switch (look) {
        .plain => dvui.themeGet().color(.window, .text).opacity(0.75),
        .changed => list_view.color_of(.event),
        .failure => list_view.color_of(.failure),
    };
    const font = dvui.Font.theme(if (look == .failure) .body else .mono);
    var data: dvui.WidgetData = undefined;
    dvui.labelNoFmt(@src(), text, .{ .ellipsize = true }, .{
        .data_out = &data,
        .gravity_x = 1,
        .gravity_y = 0.5,
        .max_size_content = .width(points_max),
        .font = if (look == .changed) font.withWeight(.bold) else font,
        .color_text = .{ .color = color },
    });
    return data;
}

fn draw_count(fact: *const Fact, is_hovered: bool) void {
    if (fact.count == 0 and is_hovered) {
        if (list_view.button("Mark as seen", 0)) command("seen", fact.path.slice(), "", "");
        return;
    }
    var buffer: [16]u8 = undefined;
    const text = if (fact.count == 0)
        "–"
    else
        std.fmt.bufPrint(&buffer, "{d}×", .{fact.count}) catch unreachable;
    _ = draw_value(text, if (fact.is_changed) .changed else .plain, value_points_max);
}

// What is changed where it stands.

fn is_edited(fact: *const Fact) bool {
    return switch (edited) {
        .value => |len| std.mem.eql(u8, edited_memory[0..len], fact.path.slice()),
        .nothing, .watch => false,
    };
}

fn is_watch_edited(index: u32) bool {
    return edited == .watch and edited.watch == index;
}

fn edit(fact: *const Fact) void {
    const path = fact.path.slice();
    if (path.len > edited_memory.len) return;
    @memcpy(edited_memory[0..path.len], path);
    edited = .{ .value = @intCast(path.len) };
    is_focus_wanted = true;
}

fn edit_watch(index: u32) void {
    edited = .{ .watch = index };
    is_focus_wanted = true;
}

fn draw_value_entry(fact: *const Fact) void {
    const text = take_text(@src(), fact.value.slice(), "", .{
        .gravity_x = 1,
        .gravity_y = 0.5,
        .padding = .all(1),
        .margin = .all(0),
        .min_size_content = .width(120),
        .max_size_content = .width(160),
        .font = dvui.Font.theme(.mono),
    }) orelse return;
    command("set", fact.path.slice(), " = ", text);
}

/// The entry of the expression that is written, in the place of its row's text. An empty one is
/// watched no more.
fn draw_entry(row: u32) bool {
    const count: u32 = @intCast(player.current().watches.len);
    const index = switch (table.items[row]) {
        .heading, .fact => return false,
        .watch => |index| index,
        .adding => count,
    };
    if (!is_watch_edited(index)) return false;
    const text = take_text(@src(), if (index < count) table.rows[row].text.slice() else "", hint, .{
        .expand = .horizontal,
        .gravity_y = 0.5,
        .padding = .{ .x = 5, .y = 1, .w = 5, .h = 1 },
        .margin = .all(0),
    }) orelse return true;
    if (text.len == 0 and index == count) return true;
    if (watched.change(index, text) == .no_room) dvui.toast(@src(), .{
        .message = "There is no room for it: watch fewer expressions, or shorter ones.",
    });
    return true;
}

const hint = "coins > 3";

/// An entry for what is changed: its text once Enter takes it. Esc or a click elsewhere leaves
/// all as it was.
fn take_text(
    source: std.lang.SourceLocation,
    initial: []const u8,
    placeholder: []const u8,
    options: dvui.Options,
) ?[]const u8 {
    assert(edited != .nothing);
    var entry: dvui.TextEntryWidget = undefined;
    entry.init(source, .{
        .text = .{ .internal = .{ .limit = value_bytes_max } },
        .text_initial = initial,
        .placeholder = placeholder,
    }, options);
    defer entry.deinit();
    const id = entry.data().id;
    const is_first = is_focus_wanted;
    if (is_first) {
        is_focus_wanted = false;
        dvui.focusWidget(id, null, null);
        entry.textLayout.selection.selectAll();
    }
    for (dvui.events()) |*event| {
        if (event.evt != .key or !entry.matchEvent(event)) continue;
        const key = &event.evt.key;
        if (key.action != .down or key.code != .escape) continue;
        event.handle(@src(), entry.data());
        edited = .nothing;
    }
    entry.processEvents();
    entry.draw();
    if (!entry.enter_pressed) {
        if (!is_first and dvui.focusedWidgetId() != id) edited = .nothing;
        return null;
    }
    edited = .nothing;
    // The entry goes with its text.
    const text = std.mem.trim(u8, entry.getText(), " ");
    return sdk.host().arena().dupe(u8, text) catch null;
}

fn command(verb: []const u8, path: []const u8, middle: []const u8, value: []const u8) void {
    const arena = sdk.host().arena();
    const parts = .{ verb, path, middle, value };
    const line = std.fmt.allocPrint(arena, "{s} {s}{s}{s}", parts) catch return;
    player.type_line(line);
}

test "the rows of each half, by their levels" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const facts = [_]Fact{
        .{ .path = .of("fair.coins"), .level = .of("fair") },
        .{ .path = .of("fair.stall"), .level = .of("fair"), .kind = .area },
        .{ .path = .of("fair.stall.spent"), .level = .of("fair") },
        .{ .path = .of("fair.stall.greeting"), .level = .of("fair"), .kind = .cue },
        .{ .path = .of("day") },
        .{ .path = .of("hours"), .kind = .function },
    };
    const watches = [_]Watch{.{ .text = .of("coins * 2") }};
    const cases = [_]struct { Half, []const u8, []const u8 }{
        .{
            .values, "",
            "Watched; coins * 2; Watch an expression…; " ++
                "fair; coins; stall.spent; In every level; day; hours; ",
        },
        .{ .values, "coins", "Watched; coins * 2; fair; coins; " },
        .{ .plays, "", "fair; stall; greeting; " },
        .{ .values, "STALL", "fair; stall.spent; " },
        .{ .plays, "day", "" },
    };
    for (cases) |case| {
        const shown, const wanted, const expected = case;
        const scene: boundary.Scene = .{
            .facts = .{ .first = &facts, .len = facts.len },
            .watches = .{ .first = &watches, .len = watches.len },
        };
        const found = try make_table(&scene, shown, wanted, arena_state.allocator());
        var text: std.Io.Writer.Allocating = .init(arena_state.allocator());
        for (found.rows, found.items) |*row, item| {
            assert((item == .heading) == (row.kind == .level or row.kind == .watch));
            try text.writer.print("{s}; ", .{row.text.slice()});
        }
        try std.testing.expectEqualStrings(expected, text.written());
    }
}
