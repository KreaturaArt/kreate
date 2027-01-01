//! The view *Variables* (spec §11.6.3): what the story that plays holds. One half has its
//! variables and what its extern functions give, whose values are changed where they stand, the
//! other how often each area, cue and option played, which can be marked as seen. What the last
//! turn changed stands out.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const core = @import("core");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const player = @import("player.zig");
const travel = @import("travel.zig");

const Fact = boundary.Fact;
const Row = boundary.Row;

pub const surface_id = "kreate.variables";

const Half = enum { values, plays };

var list: list_view.List = .{};
var half: Half = .values;
/// Only what has these letters is shown.
var wanted_memory: [128]u8 = @splat(0);
/// The path of the fact whose value the writer changes; empty for none.
var edited_memory: [boundary.words_bytes_max]u8 = undefined;
var edited_len: u32 = 0;
var is_focus_wanted = false;
/// What the rows of this frame are of.
var table: Table = .empty;

pub fn draw_variables(_: ?*anyopaque) anyerror!dvui.App.Result {
    const host = sdk.host();
    if (host.activeDoc()) |document| {
        const path = document.owner.documentPath(document);
        if (language.serves(path)) player.follow(path);
    }
    if (!player.has_story()) {
        edited_len = 0;
        const is_closed = player.current().state == .closed;
        list_view.note(if (is_closed) "No story is open." else "The story has to link first.");
        return .ok;
    }
    const wanted = draw_head();
    table = try make_table(player.current().facts.slice(), half, wanted, host.arena());
    defer table = .empty;
    const choice = list.draw(.{
        .rows = table.rows,
        .place = .none,
        .draw_end = draw_end,
        .nothing = if (wanted.len > 0) "Nothing has these letters." else switch (half) {
            .values => "The story has no variables.",
            .plays => "The story has no areas.",
        },
    }) orelse return .ok;
    const fact = table.facts[choice.row] orelse return .ok;
    travel.go_to(&.{ .path = fact.file.slice(), .line = fact.line, .column = fact.column });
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
            edited_len = 0;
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
    /// The fact of each row, or null for a level's.
    facts: []const ?*const Fact,

    const empty: Table = .{ .rows = &.{}, .facts = &.{} };
};

/// A row for each fact of the half whose path has the letters `wanted`, in any case, with one
/// before those of a level.
fn make_table(
    facts: []const Fact,
    shown: Half,
    wanted: []const u8,
    arena: std.mem.Allocator,
) !Table {
    const rows = try arena.alloc(Row, 2 * facts.len);
    const of_rows = try arena.alloc(?*const Fact, rows.len);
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
            of_rows[count] = null;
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
        of_rows[count] = fact;
        count += 1;
    }
    return .{ .rows = rows[0..count], .facts = of_rows[0..count] };
}

/// What stands at a row's right: the value, or how often it played.
fn draw_end(index: u32, is_hovered: bool) void {
    const fact = table.facts[index] orelse return;
    if (!fact.kind.has_value()) return draw_count(fact, is_hovered);
    if (is_edited(fact)) return draw_entry(fact);
    const value = fact.value.slice();
    if (value.len == 0) {
        _ = draw_value("not visited yet", false);
        return;
    }
    const shown = draw_value(value, fact.is_changed);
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

/// A value, or what stands in its place.
fn draw_value(text: []const u8, is_changed: bool) dvui.WidgetData {
    const theme = dvui.themeGet();
    const plain = theme.color(.window, .text);
    const color = if (is_changed) list_view.color_of(.event) else plain.opacity(0.75);
    const font = dvui.Font.theme(.mono);
    var data: dvui.WidgetData = undefined;
    dvui.labelNoFmt(@src(), text, .{ .ellipsize = true }, .{
        .data_out = &data,
        .gravity_x = 1,
        .gravity_y = 0.5,
        .max_size_content = .width(160),
        .font = if (is_changed) font.withWeight(.bold) else font,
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
    _ = draw_value(text, fact.is_changed);
}

// A value that is changed.

fn is_edited(fact: *const Fact) bool {
    return edited_len > 0 and std.mem.eql(u8, edited_memory[0..edited_len], fact.path.slice());
}

fn edit(fact: *const Fact) void {
    const path = fact.path.slice();
    if (path.len > edited_memory.len) return;
    @memcpy(edited_memory[0..path.len], path);
    edited_len = @intCast(path.len);
    is_focus_wanted = true;
}

/// Enter sets the value, and Esc or a click elsewhere leaves it.
fn draw_entry(fact: *const Fact) void {
    var entry: dvui.TextEntryWidget = undefined;
    entry.init(@src(), .{
        .text = .{ .internal = .{ .limit = boundary.words_bytes_max / 2 } },
        .text_initial = fact.value.slice(),
    }, .{
        .gravity_x = 1,
        .gravity_y = 0.5,
        .padding = .all(1),
        .margin = .all(0),
        .min_size_content = .width(120),
        .max_size_content = .width(160),
        .font = dvui.Font.theme(.mono),
    });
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
        edited_len = 0;
    }
    entry.processEvents();
    entry.draw();
    if (entry.enter_pressed) {
        command("set", fact.path.slice(), " = ", std.mem.trim(u8, entry.getText(), " "));
        edited_len = 0;
    } else if (!is_first and dvui.focusedWidgetId() != id) edited_len = 0;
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
    const cases = [_]struct { Half, []const u8, []const u8 }{
        .{ .values, "", "fair; coins; stall.spent; In every level; day; hours; " },
        .{ .plays, "", "fair; stall; greeting; " },
        .{ .values, "STALL", "fair; stall.spent; " },
        .{ .plays, "day", "" },
    };
    for (cases) |case| {
        const shown, const wanted, const expected = case;
        const found = try make_table(&facts, shown, wanted, arena_state.allocator());
        var text: std.Io.Writer.Allocating = .init(arena_state.allocator());
        for (found.rows, found.facts) |*row, fact| {
            assert((fact == null) == (row.kind == .level));
            try text.writer.print("{s}; ", .{row.text.slice()});
        }
        try std.testing.expectEqualStrings(expected, text.written());
    }
}
