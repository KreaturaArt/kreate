//! The panel *Problems* (spec §11.6.4): the errors of the open stories, what else there is to
//! know of them, of which each kind can be hidden, and the TODOs in their comments.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const settings = @import("settings.zig");
const travel = @import("travel.zig");
const Place = @import("jumps.zig").Place;

const Row = boundary.Row;

/// As the service has them: the errors first, then the information, then the TODOs.
var rows: []const Row = &.{};
/// Those of a kind that isn't hidden, as indices.
var shown_memory: [boundary.rows_max]u32 = undefined;
var shown: []const u32 = &.{};
var list: list_view.List = .{};

/// Takes what the service has found since the last frame.
pub fn receive() void {
    var found: boundary.Found = .empty;
    if (boundary.calls.kreate_service_problems(&found) != .found) return;
    rows = found.rows.slice();
    show_again();
}

/// Chooses the rows to show, also after a change of the settings.
pub fn show_again() void {
    shown = select(rows, settings.hidden_information(), &shown_memory);
}

fn select(all: []const Row, hidden: []const u8, memory: []u32) []const u32 {
    assert(all.len <= memory.len);
    var count: u32 = 0;
    for (all, 0..) |*row, index| {
        if (row.kind == .information and is_in(hidden, row.code.slice())) continue;
        memory[count] = @intCast(index);
        count += 1;
    }
    return memory[0..count];
}

/// Whether `code` is one of `kinds`.
fn is_in(kinds: []const u8, code: []const u8) bool {
    var words = std.mem.tokenizeAny(u8, kinds, " ,");
    while (words.next()) |word| {
        if (std.mem.eql(u8, word, code)) return true;
    }
    return false;
}

/// How many errors the file has.
pub fn failures_in(path: []const u8) u32 {
    return count_in(rows, path);
}

fn count_in(all: []const Row, path: []const u8) u32 {
    var count: u32 = 0;
    for (all) |*row| {
        // The errors are the first.
        if (row.kind != .failure) break;
        if (std.mem.eql(u8, row.path.slice(), path)) count += 1;
    }
    return count;
}

pub const Direction = enum { next, previous };

/// Goes to the error after or before the caret, from the last one to the first. While there is
/// none, to the information that is shown.
pub fn go(direction: Direction) void {
    const here = editor.caret(sdk.host().arena());
    const index = next_of(rows, shown, if (here) |*place| place else null, direction) orelse
        return;
    list.wanted = @intCast(std.mem.indexOfScalar(u32, shown, index).?);
    open(&rows[index]);
}

pub fn open(row: *const Row) void {
    travel.go_to(&place_of(row));
}

fn place_of(row: *const Row) Place {
    return .{ .path = row.path.slice(), .line = row.line, .column = row.column };
}

/// Of the rows `indices`, the error nearest to `here` in `direction`, or around the end the first
/// there is.
fn next_of(
    all: []const Row,
    indices: []const u32,
    here: ?*const Place,
    direction: Direction,
) ?u32 {
    if (indices.len == 0) return null;
    // They are in the order of their kinds.
    const kind = all[indices[0]].kind;
    if (kind == .todo) return null;
    const wanted: std.math.Order = if (direction == .next) .gt else .lt;
    var nearest: ?u32 = null;
    var first: ?u32 = null;
    for (indices) |index| {
        const row = &all[index];
        if (row.kind != kind) break;
        if (is_better(all, index, first, wanted)) first = index;
        const from_here = if (here) |place| order(&place_of(row), place) else continue;
        if (from_here != wanted) continue;
        if (is_better(all, index, nearest, wanted)) nearest = index;
    }
    return nearest orelse first;
}

/// The first row of the caret's line.
fn row_at_line(all: []const Row, indices: []const u32, here: *const Place) ?u32 {
    for (indices) |index| {
        const row = &all[index];
        if (row.line == here.line and std.mem.eql(u8, row.path.slice(), here.path)) return index;
    }
    return null;
}

/// Whether a person who goes the way `wanted` comes to `index` before `other`.
fn is_better(all: []const Row, index: u32, other: ?u32, wanted: std.math.Order) bool {
    const best = other orelse return true;
    return order(&place_of(&all[best]), &place_of(&all[index])) == wanted;
}

/// By the file, then by the place in it.
fn order(a: *const Place, b: *const Place) std.math.Order {
    const by_path = std.mem.order(u8, a.path, b.path);
    if (by_path != .eq) return by_path;
    const by_line = std.math.order(a.line, b.line);
    return if (by_line != .eq) by_line else std.math.order(a.column, b.column);
}

pub fn draw_problems(_: ?*anyopaque) anyerror!dvui.App.Result {
    if (!language.is_running()) {
        list_view.note(language.nothing_open);
        return .ok;
    }
    draw_header();
    const here = editor.caret(sdk.host().arena());
    const choice = list.draw(.{
        .rows = rows,
        .shown = shown,
        .current = if (here) |*place| row_at_line(rows, shown, place) else null,
        .buttons_of = buttons_of,
        .nothing = if (rows.len == 0) "No problems." else "All that there is to know is hidden.",
    }) orelse return .ok;
    const row = &rows[choice.row];
    switch (choice.act) {
        .open => open(row),
        .button => |number| if (row.kind == .failure) {
            changes.fix(&place_of(row), title_of(row, number));
        } else hide(row.code.slice()),
    }
    return .ok;
}

/// What is hidden, and a way to have it back.
fn draw_header() void {
    const hidden_count = rows.len - shown.len;
    if (hidden_count == 0) return;
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .padding = .{ .x = 6, .y = 3, .w = 6, .h = 3 },
    });
    defer box.deinit();
    const is_wanted = list_view.button("Show All", 0);
    dvui.label(@src(), "Hidden: {d} ({s})", .{ hidden_count, settings.hidden_information() }, .{
        .expand = .horizontal,
        .gravity_y = 0.5,
        .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) },
    });
    if (!is_wanted) return;
    settings.set_hidden_information("");
    show_again();
}

const button_hide = "Hide These";

fn buttons_of(row: *const Row, titles: *[list_view.buttons_max][]const u8) u32 {
    switch (row.kind) {
        .failure => {},
        .information => {
            titles[0] = button_hide;
            return 1;
        },
        else => return 0,
    }
    var count: u32 = 0;
    var lines = std.mem.tokenizeScalar(u8, row.fixes.slice(), '\n');
    while (lines.next()) |title| {
        if (count == titles.len) break;
        titles[count] = title;
        count += 1;
    }
    return count;
}

fn title_of(row: *const Row, number: u32) []const u8 {
    var titles: [list_view.buttons_max][]const u8 = undefined;
    const count = buttons_of(row, &titles);
    assert(number < count);
    return titles[number];
}

/// Leaves out what is of the kind `code` from now on.
fn hide(code: []const u8) void {
    const hidden = settings.hidden_information();
    if (code.len == 0 or is_in(hidden, code)) return;
    const separator = if (hidden.len == 0) "" else " ";
    const kinds = std.fmt.allocPrint(sdk.host().arena(), "{s}{s}{s}", .{ hidden, separator, code });
    settings.set_hidden_information(kinds catch return);
    show_again();
}

const testing = std.testing;

fn row_at(kind: boundary.RowKind, path: []const u8, line: u32, code: []const u8) Row {
    return .{ .kind = kind, .path = .of(path), .line = line, .code = .of(code) };
}

const sample = [_]Row{
    row_at(.failure, "a", 3, "x"),
    row_at(.failure, "a", 9, "x"),
    row_at(.failure, "b", 1, "y"),
    row_at(.information, "a", 1, "runs_out"),
    row_at(.information, "a", 2, "never_read"),
    row_at(.todo, "a", 5, ""),
};

test "a kind of information is hidden, and an error never" {
    var memory: [sample.len]u32 = undefined;
    try testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 4, 5 }, select(&sample, "", &memory));
    try testing.expectEqualSlices(
        u32,
        &.{ 0, 1, 2, 4, 5 },
        select(&sample, "x runs_out, never", &memory),
    );
    try testing.expectEqual(2, count_in(&sample, "a"));
    try testing.expectEqual(0, count_in(&sample, "c"));
}

test "the next problem from the caret on, and around the end" {
    const all = [_]u32{ 0, 1, 2, 3, 4, 5 };
    const cases = [_]struct { []const u8, u32, u32, u32 }{
        // Where the caret is, then the next one and the one before.
        .{ "a", 0, 0, 2 },
        .{ "a", 3, 1, 2 },
        .{ "a", 5, 1, 0 },
        .{ "a", 9, 2, 0 },
        .{ "b", 1, 0, 1 },
        .{ "c", 0, 0, 2 },
    };
    for (cases) |case| {
        const path, const line, const next, const previous = case;
        const here: Place = .{ .path = path, .line = line, .column = 0 };
        try testing.expectEqual(next, next_of(&sample, &all, &here, .next));
        try testing.expectEqual(previous, next_of(&sample, &all, &here, .previous));
        const marked: ?u32 = if (line == 3) 0 else if (line == 9) 1 else null;
        if (path[0] == 'a' and line != 5) {
            try testing.expectEqual(marked, row_at_line(&sample, &all, &here));
        }
    }
    try testing.expectEqual(0, next_of(&sample, &all, null, .next));
    try testing.expectEqual(2, next_of(&sample, &all, null, .previous));
    // Without an error the information, and a TODO never.
    try testing.expectEqual(3, next_of(&sample, all[3..], null, .next));
    try testing.expectEqual(null, next_of(&sample, all[5..], null, .next));
    try testing.expectEqual(null, next_of(&sample, &.{}, null, .next));
}

test "the fixes of an error are its buttons" {
    var titles: [list_view.buttons_max][]const u8 = undefined;
    var row = sample[0];
    try testing.expectEqual(0, buttons_of(&row, &titles));
    row.fixes = .of("one\ntwo\n");
    try testing.expectEqual(2, buttons_of(&row, &titles));
    try testing.expectEqualStrings("two", title_of(&row, 1));
    try testing.expectEqual(1, buttons_of(&sample[3], &titles));
    try testing.expectEqual(0, buttons_of(&sample[5], &titles));
}
