//! The panel *Word Count* (spec §11.6.3): what `kreate stats` counts of the story, by what the
//! texts are, by who speaks them and by folder, in the language that the player has too. A click
//! on a folder shows the numbers of that one.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const list_view = @import("list_view.zig");
const player = @import("player.zig");
const story_tests = @import("story_tests.zig");

const NumberRow = boundary.NumberRow;
const Numbers = boundary.Numbers;
const Row = boundary.Row;
const calls = boundary.calls;

pub const surface_id = "kreate.numbers";
const whole_story = "The whole story";

var numbers: Numbers = .empty;
var list: list_view.List = .{};
/// The panel was drawn since the last frame began, and what the service was told of that.
var is_drawn = false;
var is_told = false;

/// The rows of the list: a head before each table, whose line has no number here.
const Line = struct { row: Row, source: ?u32 };

/// Of the frame that is drawn.
var lines_shown: []const Line = &.{};

/// Takes what was counted since the last frame, and has the service count only while the panel
/// is in sight.
pub fn receive() void {
    const folder_hash = boundary.hash_of(numbers.folder.slice());
    if (calls.kreate_service_numbers(&numbers) == .found) {
        // The numbers of another folder are read from the first on.
        if (boundary.hash_of(numbers.folder.slice()) != folder_hash) list.wanted = 0;
        // Cells that are new have their place in the next frame.
        dvui.refresh(null, @src(), null);
    }
    if (is_drawn != is_told) tell(numbers.folder.slice(), is_drawn);
    is_drawn = false;
}

fn tell(folder: []const u8, is_wanted: bool) void {
    is_told = is_wanted;
    calls.kreate_service_play(&.{
        .order = .count,
        .number = @intFromBool(is_wanted),
        .words = .of(folder),
    });
}

pub fn draw_numbers(_: ?*anyopaque) anyerror!dvui.App.Result {
    if (!is_drawn and !is_told) dvui.refresh(null, @src(), null);
    is_drawn = true;
    story_tests.follow_document();
    if (player.current().state == .closed) {
        list_view.note("No story is open.");
        return .ok;
    }
    const arena = sdk.host().arena();
    lines_shown = try lines_of(&numbers, arena);
    defer lines_shown = &.{};
    const rows = try arena.alloc(Row, lines_shown.len);
    for (rows, lines_shown) |*row, *line| row.* = line.row;
    if (rows.len > 0) draw_header();
    const choice = list.draw(.{
        .rows = rows,
        .current = current_of(&numbers, lines_shown),
        .place = .none,
        .draw_end = draw_cells,
        .nothing = if (numbers.message.len > 0)
            numbers.message.slice()
        else
            "The story is counted once it links.",
    }) orelse return .ok;
    const source = lines_shown[choice.row].source orelse return .ok;
    const row = &numbers.slice()[source];
    if (row.kind == .folder) tell(std.mem.trimEnd(u8, row.name.slice(), "/"), true);
    return .ok;
}

/// How many areas and so on there are, and why a translation isn't counted.
fn draw_header() void {
    list_view.note(numbers.declared.slice());
    if (numbers.message.len > 0) list_view.note(numbers.message.slice());
}

fn lines_of(shown: *const Numbers, arena: std.mem.Allocator) ![]const Line {
    const all = shown.slice();
    var lines: std.ArrayList(Line) = try .initCapacity(arena, all.len + 3);
    var last: ?boundary.NumberKind = null;
    const folder = shown.folder.slice();
    for (all, 0..) |*number, index| {
        const kind: boundary.NumberKind = if (number.kind == .total) .group else number.kind;
        if (last != kind) lines.appendAssumeCapacity(.{ .source = null, .row = .{
            .kind = .heading,
            .text = .of(switch (kind) {
                .group, .total => if (folder.len == 0)
                    "Texts"
                else
                    try std.fmt.allocPrint(arena, "Texts in {s}/", .{folder}),
                .speaker => "Lines spoken by",
                .folder => "Folders",
            }),
        } });
        last = kind;
        const name = if (number.kind == .folder and number.name.len == 0)
            whole_story
        else
            number.name.slice();
        lines.appendAssumeCapacity(.{ .source = @intCast(index), .row = .{
            .text = .of(name),
            .depth = 1,
            .kind = switch (number.kind) {
                .group, .total => .text,
                .speaker => .speaker,
                .folder => .folder,
            },
        } });
    }
    assert(lines.items.len <= all.len + 3);
    return lines.items;
}

/// The folder whose numbers are shown.
fn current_of(shown: *const Numbers, lines: []const Line) ?u32 {
    const folder = shown.folder.slice();
    for (lines, 0..) |*line, index| {
        const row = &shown.slice()[line.source orelse continue];
        if (row.kind != .folder) continue;
        if (std.mem.eql(u8, std.mem.trimEnd(u8, row.name.slice(), "/"), folder)) {
            return @intCast(index);
        }
    }
    return null;
}

const cells_max = 6;

/// The numbers of the line at `index`, or what they are for a head.
fn draw_cells(index: u32, _: bool) void {
    const line = &lines_shown[index];
    const language = numbers.language.slice();
    var buffers: [cells_max][32]u8 = undefined;
    var cells: [cells_max][]const u8 = .{
        "texts", "words", "characters", language, "words", "characters",
    };
    if (line.source) |source| {
        const row = &numbers.slice()[source];
        const values = [cells_max]u32{
            row.texts,
            row.words,
            row.characters,
            row.percent_translated,
            row.words_translated,
            row.characters_translated,
        };
        for (&cells, &buffers, values, 0..) |*cell, *buffer, value, column| {
            const sign = if (column == 3) " %" else "";
            cell.* = std.fmt.bufPrint(buffer, "{d}{s}", .{ value, sign }) catch unreachable;
        }
    }
    const count: u32 = if (language.len > 0) cells_max else cells_max / 2;
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .expand = .vertical });
    defer box.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    const width = dvui.Font.theme(.body).textSize("characters").w + 14;
    for (cells[0..count], 0..) |cell, column| {
        var slot = dvui.box(@src(), .{}, .{
            .id_extra = column,
            .expand = .vertical,
            .min_size_content = .{ .w = width },
            .max_size_content = .width(width),
        });
        defer slot.deinit();
        dvui.labelNoFmt(@src(), cell, .{}, .{
            .gravity_x = 1,
            .gravity_y = 0.5,
            .padding = .all(0),
            .color_text = .{ .color = ink.opacity(if (line.source == null) 0.6 else 1) },
        });
    }
}

test "each table has a head, and the folder that is shown is marked" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const all = [_]NumberRow{
        .{ .kind = .group, .name = .of("lines") },
        .{ .kind = .total, .name = .of("in all") },
        .{ .kind = .folder },
        .{ .kind = .folder, .name = .of("town/") },
    };
    var shown: Numbers = .{ .first = &all, .len = all.len };
    const whole = try lines_of(&shown, arena);
    try std.testing.expectEqual(6, whole.len);
    try std.testing.expectEqualStrings("Texts", whole[0].row.text.slice());
    try std.testing.expectEqualStrings("Folders", whole[3].row.text.slice());
    try std.testing.expectEqualStrings(whole_story, whole[4].row.text.slice());
    try std.testing.expectEqual(4, current_of(&shown, whole));
    shown.folder = .of("town");
    const town = try lines_of(&shown, arena);
    try std.testing.expectEqualStrings("Texts in town/", town[0].row.text.slice());
    try std.testing.expectEqual(5, current_of(&shown, town));
    try std.testing.expectEqual(0, (try lines_of(&.empty, arena)).len);
}
