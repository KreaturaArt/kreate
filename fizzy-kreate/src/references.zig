//! The panel *References* (spec §11.6.5): the lines that name what stands at the caret.

const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const editor = @import("editor.zig");
const list_view = @import("list_view.zig");
const travel = @import("travel.zig");

const calls = boundary.calls;

pub const surface_id = "kreate.references";
const nothing_yet = "Find References, in the menu of the text, lists where a name is used.";

var found: boundary.Found = .empty;
var list: list_view.List = .{};
var current: ?u32 = null;

pub fn receive() void {
    if (calls.kreate_service_receive(.references, &found) != .found) return;
    current = null;
    list.wanted = 0;
}

/// Looks for what stands at the caret.
pub fn find() void {
    const arena = sdk.host().arena();
    const here = editor.caret(arena) orelse return;
    const text = editor.text_of(here.path, arena) orelse return;
    calls.kreate_service_send(.references, &.{
        .path = .of(here.path),
        .text = .of(text),
        .offset = editor.offset_of(text, here.line, here.column),
    }, .empty);
    _ = sdk.host().revealSurface(surface_id);
}

pub fn draw_references(_: ?*anyopaque) anyerror!dvui.App.Result {
    const rows = found.rows.slice();
    const choice = list.draw(.{
        .rows = rows,
        .current = current,
        .nothing = if (found.message.len > 0) found.message.slice() else nothing_yet,
    }) orelse return .ok;
    current = choice.row;
    const row = &rows[choice.row];
    travel.go_to(&.{ .path = row.path.slice(), .line = row.line, .column = row.column });
    return .ok;
}
