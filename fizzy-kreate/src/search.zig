//! The view *Go to Anything* (spec §11.6.5): the story's files, what they declare and the lines
//! of their text that have what is typed.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const icons = @import("icons");
const core = @import("core");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const travel = @import("travel.zig");

const calls = boundary.calls;

pub const surface_id = "kreate.search";

var found: boundary.Found = .empty;
var list: list_view.List = .{};
/// The row that Enter opens.
var current: u32 = 0;
/// The hash of the words that were searched for last.
var searched_for: u64 = 0;
var is_focus_wanted: bool = false;

pub fn receive() void {
    if (calls.kreate_service_receive(.search, &found) != .found) return;
    current = 0;
    list.wanted = 0;
}

/// The text of a file is another one now, and lines may stand elsewhere.
pub fn text_changed() void {
    searched_for = 0;
}

pub fn show() void {
    is_focus_wanted = true;
    _ = sdk.host().revealSurface(surface_id);
}

pub fn draw_search(_: ?*anyopaque) anyerror!dvui.App.Result {
    if (!language.is_running()) {
        list_view.note(language.nothing_open);
        return .ok;
    }
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
    defer box.deinit();
    const rows = found.rows.slice();
    const entered = draw_words(@intCast(rows.len));
    if (entered.words.len == 0) {
        list_view.note("Type the name of a file, an area or a cue, or some of the text.");
        return .ok;
    }
    search(entered.words);
    const choice = list.draw(.{
        .rows = rows,
        .current = current,
        .place = .name,
        .nothing = if (found.message.len > 0) found.message.slice() else "Nothing has that.",
    });
    if (choice) |chosen| current = chosen.row;
    if (choice == null and !(entered.is_done and current < rows.len)) return .ok;
    const row = &rows[current];
    travel.go_to(&.{ .path = row.path.slice(), .line = row.line, .column = row.column });
    return .ok;
}

const Entered = struct { words: []const u8, is_done: bool };

fn draw_words(count: u32) Entered {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .padding = .{ .x = 6, .y = 4, .w = 6, .h = 4 },
    });
    defer row.deinit();
    {
        var slot = core.widgets.treeRowGlyph(@src(), .{});
        defer slot.deinit();
        const color = dvui.themeGet().color(.window, .text);
        const colors: dvui.IconRenderOptions = .{ .stroke_color = .{ .color = color } };
        const options = core.widgets.treeRowIconOptions(.{});
        dvui.icon(@src(), "search", icons.tvg.lucide.search, colors, options);
    }
    var entry: dvui.TextEntryWidget = undefined;
    entry.init(@src(), .{
        .placeholder = "Go to anything",
        .text = .{ .internal = .{ .limit = boundary.words_bytes_max } },
    }, .{ .expand = .horizontal, .background = false });
    defer entry.deinit();
    if (is_focus_wanted) {
        is_focus_wanted = false;
        dvui.focusWidget(entry.data().id, null, null);
        entry.textLayout.selection.selectAll();
    }
    // Before the text takes the keys.
    for (dvui.events()) |*event| {
        if (event.evt != .key or !entry.matchEvent(event)) continue;
        const key = &event.evt.key;
        if (key.action == .up or (key.code != .up and key.code != .down)) continue;
        event.handle(@src(), entry.data());
        move(key.code == .down, count);
    }
    entry.processEvents();
    entry.draw();
    _ = core.widgets.textEntryMenu(&entry);
    return .{ .words = entry.getText(), .is_done = entry.enter_pressed };
}

/// Marks the row after or before.
fn move(is_down: bool, count: u32) void {
    if (count == 0) return;
    current = @min(current, count - 1);
    if (is_down) current = @min(current + 1, count - 1) else current -|= 1;
    list.wanted = current;
    assert(current < count);
}

fn search(words: []const u8) void {
    assert(words.len > 0 and words.len <= boundary.words_bytes_max);
    const hash = boundary.hash_of(words);
    if (hash == searched_for) return;
    const nowhere: boundary.Place = .{ .path = .empty, .text = .empty, .offset = 0 };
    calls.kreate_service_send(.search, &nowhere, .of(words));
    searched_for = hash;
}
