//! The plugin's jumps: to a row of its lists, to a definition, and back (jumps.zig).

const std = @import("std");
const sdk = @import("fizzy_sdk");
const editor = @import("editor.zig");
const jumps_module = @import("jumps.zig");

const Place = jumps_module.Place;

var jumps: jumps_module.Jumps = .empty;

/// Shows `place`, and opens its file where that isn't open.
pub fn go_to(place: *const Place) void {
    if (editor.caret(sdk.host().arena())) |here| jumps.go(&here, place);
    reveal(place);
}

/// Has *Back* know of a jump that fizzy makes.
pub fn note(from: *const Place, to: *const Place) void {
    jumps.go(from, to);
}

fn reveal(place: *const Place) void {
    const is_shown = sdk.host().revealPosition(place.path, place.line, place.column, false) catch
        false;
    if (!is_shown) sdk.host().logLine(.warn, "kreate", "a file that was to be shown can't be");
}

pub fn can_go_back() bool {
    return jumps.has_back();
}

pub fn can_go_forward() bool {
    return jumps.has_forward();
}

pub fn go_back() void {
    const here = editor.caret(sdk.host().arena());
    if (jumps.back(if (here) |*place| place else null)) |place| reveal(&place);
}

pub fn go_forward() void {
    const here = editor.caret(sdk.host().arena());
    if (jumps.forward(if (here) |*place| place else null)) |place| reveal(&place);
}
