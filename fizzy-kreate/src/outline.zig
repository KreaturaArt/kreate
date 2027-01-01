//! The view *Outline* (spec §11.6.5): what the open file declares, one within the other, with
//! the one marked that the caret is in.

const std = @import("std");
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const editor = @import("editor.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const story_tests = @import("story_tests.zig");
const travel = @import("travel.zig");
const Place = @import("jumps.zig").Place;

const Row = boundary.Row;
const calls = boundary.calls;

var rows: []const Row = &.{};
var list: list_view.List = .{};
/// The hash of the path of the file that it was sent for, or 0.
var asked_for: u64 = 0;
var current: ?u32 = null;

pub fn receive() void {
    var found: boundary.Found = .empty;
    if (calls.kreate_service_receive(.outline, &found) != .found) return;
    rows = found.rows.slice();
    current = null;
}

/// An open file's text is another one now.
pub fn text_changed(path: []const u8) void {
    if (boundary.hash_of(path) == asked_for) asked_for = 0;
}

pub fn draw_outline(_: ?*anyopaque) anyerror!dvui.App.Result {
    const here = editor.caret(sdk.host().arena()) orelse {
        list_view.note("No text is open.");
        return .ok;
    };
    if (!language.serves(here.path)) {
        list_view.note("The open file isn't one of a story's.");
        return .ok;
    }
    fetch(&here);
    // Until its own come, there are those of the file before.
    const is_own = rows.len > 0 and std.mem.eql(u8, rows[0].path.slice(), here.path);
    const shown: []const Row = if (is_own) rows else &.{};
    const row_here = row_of(shown, here.line);
    if (row_here != current) list.wanted = row_here;
    current = row_here;
    const choice = list.draw(.{
        .rows = shown,
        .current = row_here,
        .place = .none,
        .draw_end = draw_end,
        .nothing = "The file declares nothing.",
    }) orelse return .ok;
    const row = &shown[choice.row];
    travel.go_to(&.{ .path = row.path.slice(), .line = row.line, .column = row.column });
    return .ok;
}

/// Marks what no story test reaches. The list shows all of `rows`.
fn draw_end(index: u32, _: bool) void {
    const row = &rows[index];
    if (!story_tests.is_missed(row.path.slice(), row.line)) return;
    list_view.mark("No story test reaches it.", lucide.@"eye-off");
}

fn fetch(here: *const Place) void {
    const hash = boundary.hash_of(here.path);
    if (hash == asked_for) return;
    const text = editor.text_of(here.path, sdk.host().arena()) orelse return;
    const place: boundary.Place = .{ .path = .of(here.path), .text = .of(text), .offset = 0 };
    calls.kreate_service_send(.outline, &place, .empty);
    asked_for = hash;
}

/// The last one that begins before the end of `line`. They are in the order of the text.
fn row_of(all: []const Row, line: u32) ?u32 {
    var found: ?u32 = null;
    for (all, 0..) |*row, index| {
        if (row.line > line) break;
        found = @intCast(index);
    }
    return found;
}

test "the declaration that the caret is in" {
    const all = [_]Row{ .{ .line = 2 }, .{ .line = 5 }, .{ .line = 5 }, .{ .line = 9 } };
    const cases = [_]struct { u32, ?u32 }{
        .{ 0, null }, .{ 2, 0 }, .{ 4, 0 }, .{ 5, 2 }, .{ 99, 3 },
    };
    for (cases) |case| try std.testing.expectEqual(case[1], row_of(&all, case[0]));
}
