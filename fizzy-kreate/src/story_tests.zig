//! The view *Tests* (spec §11.6.3): the story's tests (§11.2) and what came of them, with the
//! failures of each below it, and then what none of them reaches. The service runs them, all or
//! one, and after each change if the setting says so.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const player = @import("player.zig");
const settings = @import("settings.zig");
const travel = @import("travel.zig");

const Row = boundary.Row;
const Tests = boundary.Tests;
const calls = boundary.calls;

pub const surface_id = "kreate.tests";

var tests: Tests = .empty;
/// What the service was last told of the setting, which it starts without.
var told_always = false;
var list: list_view.List = .{};

/// Takes what the service found since the last frame, and tells it what the setting says.
pub fn receive() void {
    _ = calls.kreate_service_tests(&tests);
    const always = settings.runs_tests_always();
    if (always == told_always) return;
    told_always = always;
    calls.kreate_service_play(&.{ .order = .run_tests_always, .number = @intFromBool(always) });
}

/// Runs the test at `path`, or all for an empty one.
fn run(path: []const u8) void {
    calls.kreate_service_play(&.{ .order = .run_tests, .words = .of(path) });
}

/// Runs all tests of the story that plays, or of the one that the writer is at.
pub fn run_all() void {
    follow_document();
    run("");
}

/// Whether the line `line` at `path` has a cue or an option that no test reaches. Once something
/// changed the lines are others, and it isn't known.
pub fn is_missed(path: []const u8, line: u32) bool {
    if (tests.is_missed_old) return false;
    for (tests.missed.slice()) |*row| {
        if (row.line == line and std.mem.eql(u8, row.path.slice(), path)) return true;
    }
    return false;
}

/// Has the player play the story of the file that the writer is at.
pub fn follow_document() void {
    const document = sdk.host().activeDoc() orelse return;
    const path = document.owner.documentPath(document);
    if (language.can_play(path)) player.follow(path);
}

pub fn draw_tests(_: ?*anyopaque) anyerror!dvui.App.Result {
    follow_document();
    if (player.current().state == .closed) {
        list_view.note("No story is open.");
        return .ok;
    }
    const rows = try rows_of(&tests, sdk.host().arena());
    if (rows.len > 0) draw_header();
    const choice = list.draw(.{
        .rows = rows,
        .place = .none,
        .buttons_of = buttons_of,
        .hides_buttons = true,
        .nothing = "The story has no tests: 'Save as a Test…' in the player writes one.",
    }) orelse return .ok;
    const row = &rows[choice.row];
    switch (choice.act) {
        .open => if (row.path.len > 0) travel.go_to(&.{
            .path = row.path.slice(),
            .line = row.line,
            .column = row.column,
        }),
        .button => |number| {
            assert(number == 0);
            run(row.path.slice());
        },
    }
    return .ok;
}

/// The tests, then what they leave out, below a row that says how much it is.
fn rows_of(shown: *const Tests, arena: std.mem.Allocator) ![]const Row {
    const count = shown.rows.len + shown.missed.len + 1;
    var rows: std.ArrayList(Row) = try .initCapacity(arena, count);
    rows.appendSliceAssumeCapacity(shown.rows.slice());
    if (!shown.has_missed) return rows.items;
    const text = if (shown.cues_missed + shown.options_missed == 0)
        "The tests reach every cue and option."
    else
        try std.fmt.allocPrint(arena, "Left out: {d} of {d} cues, {d} of {d} options", .{
            shown.cues_missed,
            shown.cues_count,
            shown.options_missed,
            shown.options_count,
        });
    rows.appendAssumeCapacity(.{
        .text = .of(text),
        .kind = .information,
        .is_old = shown.is_missed_old,
    });
    rows.appendSliceAssumeCapacity(shown.missed.slice());
    return rows.items;
}

fn draw_header() void {
    const trouble = player.current().trouble.text.slice();
    if (tests.waiting_count > 0 and trouble.len > 0) {
        list_view.note("The tests wait until the story links.");
    }
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .padding = .{ .x = 6, .y = 3, .w = 6, .h = 3 },
    });
    defer box.deinit();
    if (list_view.button("Run All", 0)) run("");
    const always = settings.runs_tests_always();
    if (list_view.choice_button("Always", 1, always)) settings.set_runs_tests_always(!always);
    var buffer: [96]u8 = undefined;
    dvui.labelNoFmt(@src(), text_of(&tests, &buffer), .{}, .{
        .expand = .horizontal,
        .gravity_y = 0.5,
        .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) },
    });
}

/// How many passed and failed, and how many are to run.
fn text_of(shown: *const Tests, buffer: []u8) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    const counts = [_]struct { u32, []const u8 }{
        .{ shown.failed_count, "failed" },
        .{ shown.passed_count, "passed" },
        .{ shown.waiting_count, "to run" },
    };
    for (counts) |entry| {
        const count, const word = entry;
        if (count == 0) continue;
        const separator = if (writer.end > 0) ", " else "";
        writer.print("{s}{d} {s}", .{ separator, count, word }) catch break;
    }
    return if (writer.end > 0) writer.buffered() else "None ran yet";
}

fn buttons_of(row: *const Row, titles: *[list_view.buttons_max][]const u8) u32 {
    switch (row.kind) {
        .test_unrun, .test_waiting, .test_passed, .test_failed => {},
        else => return 0,
    }
    titles[0] = "Run";
    return 1;
}

test "what the tests leave out stands below them" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ran = [_]Row{.{ .kind = .test_passed }};
    const missed = [_]Row{.{ .kind = .missed, .path = .of("a.krt"), .line = 4 }};
    var shown: Tests = .{ .rows = .{ .first = &ran, .len = 1 } };
    try std.testing.expectEqual(1, (try rows_of(&shown, arena)).len);
    shown.has_missed = true;
    const all = try rows_of(&shown, arena);
    const every = "The tests reach every cue and option.";
    try std.testing.expectEqualStrings(every, all[1].text.slice());
    shown.missed = .{ .first = &missed, .len = 1 };
    shown.cues_missed = 1;
    shown.cues_count = 9;
    const some = try rows_of(&shown, arena);
    const expected = "Left out: 1 of 9 cues, 0 of 0 options";
    try std.testing.expectEqualStrings(expected, some[1].text.slice());
    try std.testing.expectEqual(.missed, some[2].kind);

    tests = shown;
    defer tests = .empty;
    try std.testing.expect(is_missed("a.krt", 4));
    try std.testing.expect(!is_missed("a.krt", 5) and !is_missed("b.krt", 4));
    tests.is_missed_old = true;
    try std.testing.expect(!is_missed("a.krt", 4));
}

test "what is said of the tests, and which rows run" {
    var buffer: [96]u8 = undefined;
    try std.testing.expectEqualStrings("None ran yet", text_of(&.empty, &buffer));
    const some: Tests = .{ .waiting_count = 1, .passed_count = 12, .failed_count = 3 };
    try std.testing.expectEqualStrings("3 failed, 12 passed, 1 to run", text_of(&some, &buffer));
    var titles: [list_view.buttons_max][]const u8 = undefined;
    try std.testing.expectEqual(1, buttons_of(&.{ .kind = .test_failed }, &titles));
    try std.testing.expectEqual(0, buttons_of(&.{ .kind = .failure }, &titles));
}
