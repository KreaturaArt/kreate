//! The view *Tutorial* (spec §11.6.11), which stands in for `kreate learn`: the lesson's number
//! and title, what it asks, what is wrong with it while it isn't solved, a hint at the writer's
//! asking, the part of the editor that helps, and once it is solved, its solution and the next.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const list_view = @import("list_view.zig");
const jumps = @import("jumps.zig");
const travel = @import("travel.zig");
const tutorial = @import("tutorial.zig");

const Lesson = boundary.Lesson;
const view = tutorial.view;

/// What a pointer's button opens, by cli's `lessons.views`, with its title and its command.
const Part = struct { view: []const u8, title: []const u8, command: []const u8 };
const parts = [_]Part{
    .{ .view = "player", .title = "Play from the Start", .command = "kreate.playFromStart" },
    .{ .view = "problems", .title = "Show Problems", .command = "kreate.showProblems" },
    .{ .view = "outline", .title = "Show Outline", .command = "kreate.showOutline" },
    .{ .view = "events", .title = "Show Events", .command = "kreate.showEvents" },
    .{ .view = "variables", .title = "Show Variables", .command = "kreate.showVariables" },
    .{ .view = "tests", .title = "Show Tests", .command = "kreate.showTests" },
    .{ .view = "word_count", .title = "Show Word Count", .command = "kreate.showWordCount" },
    .{ .view = "go_to_anything", .title = "Go to Anything", .command = "kreate.goToAnything" },
    .{ .view = "build", .title = "Build Story", .command = "kreate.buildStory" },
};

fn part_of(name: []const u8) ?*const Part {
    for (&parts) |*part| {
        if (std.mem.eql(u8, part.view, name)) return part;
    }
    return null;
}

pub fn draw(_: ?*anyopaque) anyerror!dvui.App.Result {
    var scroll = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{
        .expand = .both,
        .background = false,
    });
    defer scroll.deinit();
    var column = dvui.box(@src(), .{ .dir = .vertical }, .{
        .expand = .horizontal,
        .padding = .all(8),
    });
    defer column.deinit();
    if (tutorial.followed() == null) {
        draw_invitation();
        return .ok;
    }
    const lesson = view.lesson();
    switch (lesson.state) {
        .none => list_view.note("The lesson is being checked."),
        .broken => text(lesson.report.slice(), 0.8, 0),
        .unsolved, .solved, .done => try draw_lesson(lesson),
    }
    return .ok;
}

fn draw_invitation() void {
    text("kreatelings teaches kreate's language lesson by lesson, in Saltmarrow, a harbour " ++
        "village: each lesson is a small story with something missing or wrong. Its folder " ++
        "is written once you start.", 0.8, 0);
    const title = if (view.can_continue()) tutorial.continue_title else tutorial.start_title;
    if (wide_button(title, 0)) view.start_or_continue();
}

fn draw_lesson(lesson: *const Lesson) !void {
    assert(lesson.count > 0 and lesson.index < lesson.count);
    const arena = sdk.host().arena();
    const heading = try std.fmt.allocPrint(arena, "Lesson {d:0>2} of {d}: {s}", .{
        lesson.index + 1,
        lesson.count,
        lesson.title.slice(),
    });
    dvui.labelNoFmt(@src(), heading, .{}, .{
        .font = dvui.Font.theme(.heading),
        .margin = .{ .h = 4 },
    });
    const state = switch (lesson.state) {
        .unsolved => "To do: mend the lesson, and it is checked as you type.",
        .solved => "Solved.",
        .done => "Solved, and so is every lesson: the tutorial is done.",
        .none, .broken => unreachable,
    };
    text(state, 0.6, 1);
    if (wide_button("Open the Lesson", 1)) view.open_lesson();
    text(lesson.task.slice(), 1, 2);
    if (lesson.state == .unsolved) draw_report(lesson);
    draw_hint(lesson);
    draw_pointer(lesson);
    if (lesson.state == .unsolved) return;
    if (wide_button("Compare with the Solution", 2)) view.compare();
    if (lesson.state == .solved and wide_button("Next Lesson", 3)) view.go_on();
    if (lesson.state == .done) text(done_words, 0.8, 3);
}

const done_words = "Go on with the writer's guide, and the samples beside it. " ++
    "*New Story* in the menu Kreate begins a story of your own.";

/// What kreate says of the lesson, and a button to the place of the first problem.
fn draw_report(lesson: *const Lesson) void {
    const report = lesson.report.slice();
    if (report.len == 0) return;
    text(report, 0.8, 4);
    const arena = sdk.host().arena();
    const place = first_place(arena, lesson, report) orelse return;
    if (wide_button("Go to the Problem", 4)) travel.go_to(&place);
}

fn draw_hint(lesson: *const Lesson) void {
    if (lesson.hint.len == 0 or lesson.state != .unsolved) return;
    if (view.is_hint_shown()) return text(lesson.hint.slice(), 1, 5);
    if (wide_button("Show the Hint", 5)) view.show_hint();
}

fn draw_pointer(lesson: *const Lesson) void {
    if (lesson.pointer_text.len == 0) return;
    text(lesson.pointer_text.slice(), 0.8, 6);
    const part = part_of(lesson.pointer_view.slice()) orelse return;
    if (wide_button(part.title, 6)) sdk.host().runCommand(part.command) catch {};
}

/// Text that wraps, at `alpha` of the text's colour.
fn text(words: []const u8, alpha: f32, number: usize) void {
    if (words.len == 0) return;
    var layout = dvui.textLayout(@src(), .{}, .{
        .id_extra = number,
        .expand = .horizontal,
        .background = false,
        .margin = .{ .y = 4, .h = 4 },
    });
    defer layout.deinit();
    const color = dvui.themeGet().color(.window, .text).opacity(alpha);
    layout.addText(words, .{ .color_text = .{ .color = color } });
}

fn wide_button(title: []const u8, number: usize) bool {
    assert(title.len > 0);
    return dvui.button(@src(), title, .{}, .{
        .id_extra = number,
        .expand = .horizontal,
        .margin = .{ .y = 4, .h = 4 },
        .style = .control,
    });
}

/// The place that the report's first line with one names: `PATH:LINE:COLUMN: ` or `PATH:LINE: `,
/// from 1, where a path that isn't absolute is the lesson's folder's.
fn first_place(
    arena: std.mem.Allocator,
    lesson: *const Lesson,
    report: []const u8,
) ?jumps.Place {
    const path = lesson.path.slice();
    const is_folder = !std.mem.eql(u8, lesson.script.slice(), path);
    const folder = if (is_folder) path else std.fs.path.dirname(path) orelse return null;
    var lines = std.mem.splitScalar(u8, report, '\n');
    while (lines.next()) |line| {
        const found = place_of(line) orelse continue;
        const full = if (std.fs.path.isAbsolute(found.path))
            found.path
        else
            std.fs.path.join(arena, &.{ folder, found.path }) catch return null;
        return .{ .path = full, .line = found.line, .column = found.column };
    }
    return null;
}

const Found = struct { path: []const u8, line: u32, column: u32 };

/// `PATH:LINE:COLUMN: …` or `PATH:LINE: …`, with a line and a column from 0.
fn place_of(line: []const u8) ?Found {
    if (std.mem.startsWith(u8, line, "kreate: ")) return null;
    // A path on Windows has a colon of its own: `C:\…`.
    const start: usize = if (line.len > 2 and line[1] == ':') 2 else 0;
    const colon = std.mem.indexOfScalarPos(u8, line, start, ':') orelse return null;
    if (colon == 0) return null;
    var numbers = std.mem.splitScalar(u8, line[colon + 1 ..], ':');
    const row = std.fmt.parseInt(u32, numbers.next() orelse return null, 10) catch return null;
    const column = std.fmt.parseInt(u32, numbers.next() orelse "1", 10) catch 1;
    if (row == 0) return null;
    return .{ .path = line[0..colon], .line = row - 1, .column = column -| 1 };
}

test "a report's place is its first line's with one" {
    const found = place_of("01_first_light.krt:3:9: a text line starts with '|'").?;
    try std.testing.expectEqualStrings("01_first_light.krt", found.path);
    try std.testing.expectEqual(2, found.line);
    try std.testing.expectEqual(8, found.column);
    const test_line = place_of("/tmp/k/lessons/tests/01.krtest:2: expected the lamp").?;
    try std.testing.expectEqual(1, test_line.line);
    try std.testing.expectEqual(0, test_line.column);
    try std.testing.expectEqualStrings("C:\\k\\a.krt", place_of("C:\\k\\a.krt:4:1: no").?.path);
    try std.testing.expectEqual(null, place_of("kreate: 1 of 1 tests failed"));
    try std.testing.expectEqual(null, place_of("expected | The lamp"));
}

test "each view a pointer may name has a button" {
    for ([_][]const u8{ "player", "problems", "variables", "tests", "build" }) |name| {
        try std.testing.expect(part_of(name) != null);
    }
    try std.testing.expectEqual(null, part_of("inspector"));
}
