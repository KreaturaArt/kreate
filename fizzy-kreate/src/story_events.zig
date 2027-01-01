//! The view *Events* (spec §11.6.3): what a game can send to the story, by the level that
//! answers it, with the areas that it reaches. One is played from a fresh story, or sent to the
//! one that plays.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const player = @import("player.zig");
const travel = @import("travel.zig");

const Event = boundary.Event;
const Row = boundary.Row;

pub const surface_id = "kreate.events";

const Button = enum(u32) { play, send };

var list: list_view.List = .{};

pub fn draw_events(_: ?*anyopaque) anyerror!dvui.App.Result {
    const host = sdk.host();
    if (host.activeDoc()) |document| {
        const path = document.owner.documentPath(document);
        if (language.can_play(path)) player.follow(path);
    }
    if (!player.has_story()) {
        const is_closed = player.current().state == .closed;
        list_view.note(if (is_closed) "No story is open." else "The story has to link first.");
        return .ok;
    }
    const events = player.current().events.slice();
    const table = try make_table(events, host.arena());
    const choice = list.draw(.{
        .rows = table.rows,
        .place = .none,
        .buttons_of = buttons_of,
        .hides_buttons = true,
        .nothing = "The story answers no events: no line of it begins with 'on'.",
    }) orelse return .ok;
    const index = table.events[choice.row] orelse return .ok;
    const event = &events[index];
    switch (choice.act) {
        .open => travel.go_to(&.{
            .path = event.path.slice(),
            .line = event.line,
            .column = event.column,
        }),
        .button => |number| switch (@as(Button, @fromBackingInt(number))) {
            .play => player.begin(event.opening.slice()),
            .send => player.send_event(event),
        },
    }
    return .ok;
}

const Table = struct {
    rows: []const Row,
    /// The event of each row, or null for a level's.
    events: []const ?u32,
};

/// A row for each event, with one before those of a level. They are in the order of the files.
fn make_table(events: []const Event, arena: std.mem.Allocator) !Table {
    const rows = try arena.alloc(Row, 2 * events.len);
    const indices = try arena.alloc(?u32, rows.len);
    var count: u32 = 0;
    for (events, 0..) |*event, index| {
        const level = event.level.slice();
        const is_first = index == 0 or !std.mem.eql(u8, events[index - 1].level.slice(), level);
        if (is_first) {
            const name = if (level.len > 0) level else "In every level";
            rows[count] = .{ .text = .of(name), .kind = .level };
            indices[count] = null;
            count += 1;
        }
        rows[count] = .{
            .text = .of(try text_of(event, arena)),
            .kind = .event,
            .depth = 1,
            // One without an opening has no buttons.
            .code = event.opening,
        };
        indices[count] = @intCast(index);
        count += 1;
    }
    assert(count <= rows.len);
    return .{ .rows = rows[0..count], .events = indices[0..count] };
}

/// As the line is written, without the level that it stands below: `talk(fenn): quarrel, stall`.
fn text_of(event: *const Event, arena: std.mem.Allocator) ![]const u8 {
    const whole = try std.fmt.allocPrint(arena, "{s}: {s}", .{
        event.text.slice(), event.areas.slice(),
    });
    const level = event.level.slice();
    if (level.len == 0) return whole;
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    var index: usize = 0;
    // Each turn goes on by a letter, or over the level's name and its dot.
    while (index < whole.len) {
        const is_start = index > 0 and (whole[index - 1] == '(' or whole[index - 1] == ' ');
        const rest = whole[index..];
        const is_level = is_start and rest.len > level.len and rest[level.len] == '.' and
            std.mem.startsWith(u8, rest, level);
        if (is_level) {
            index += level.len + 1;
            continue;
        }
        try writer.writeByte(whole[index]);
        index += 1;
    }
    return text.written();
}

/// From the right to the left.
fn buttons_of(row: *const Row, titles: *[list_view.buttons_max][]const u8) u32 {
    if (row.kind != .event or row.code.len == 0) return 0;
    titles[@backingInt(Button.play)] = "Play";
    titles[@backingInt(Button.send)] = "Send";
    return if (player.can_send()) 2 else 1;
}

test "the events by their levels" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const events = [_]Event{
        .{
            .text = .of("talk(fair.fenn)"),
            .areas = .of("fair.quarrel, affair.stall"),
            .level = .of("fair"),
        },
        .{ .text = .of("near(pip)"), .areas = .of("fair.calls"), .level = .of("fair") },
        .{ .text = .of("happen(.dawn)"), .areas = .of("morning") },
    };
    const table = try make_table(&events, arena_state.allocator());
    const expected = [_]struct { []const u8, ?u32 }{
        .{ "fair", null },
        .{ "talk(fenn): quarrel, affair.stall", 0 },
        .{ "near(pip): calls", 1 },
        .{ "In every level", null },
        .{ "happen(.dawn): morning", 2 },
    };
    try std.testing.expectEqual(expected.len, table.rows.len);
    for (expected, table.rows, table.events) |want, *row, event| {
        try std.testing.expectEqualStrings(want[0], row.text.slice());
        try std.testing.expectEqual(want[1], event);
    }
}
