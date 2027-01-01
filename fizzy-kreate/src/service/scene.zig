//! What the player (player.zig) plays, as fizzy draws it: the page's rows, the options that wait
//! and how the story stands, with all they point to in one memory.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const events = @import("events.zig");
const facts = @import("facts.zig");
const marks_module = @import("marks.zig");
const Link = @import("stage.zig").Link;
const Player = @import("player.zig").Player;
const Sheet = @import("tray.zig").Sheet;

const Bytes = boundary.Bytes;
const PlayKind = boundary.PlayKind;
const PlayRow = boundary.PlayRow;
const Scene = boundary.Scene;
const Spans = boundary.Spans;
const Rows = Sheet(PlayRow);
const Failure = error{NoRoom};
const path_bytes_max = @import("desk.zig").path_bytes_max;
/// The codes of more languages than a story may have.
const codes_bytes_max = 1024;

/// The scene in `memory`, without the oldest rows if there isn't the room for them.
pub fn make(player: *Player, memory: []align(8) u8) Scene {
    const rows_count = player.page.rows_count;
    var first: u32 = 0;
    // Each try leaves half of the rows out.
    for (0..@bitSizeOf(u32)) |_| {
        return fill(player, memory, first) catch {
            assert(first < rows_count);
            first += (rows_count - first + 1) / 2;
            continue;
        };
    }
    unreachable;
}

fn fill(player: *Player, memory: []align(8) u8, first: u32) Failure!Scene {
    var rows: Rows = .init(memory);
    var scene: Scene = .{
        .number = player.number,
        .state = player.state(),
        .turns_count = player.session.turns_count(),
        .waiting_count = player.session.waiting_count(),
        .replays_count = player.replays_count,
        .is_cut = player.page.is_cut or first > 0,
        .story = try rows.copy(player.story_path()),
    };
    const trouble = &player.trouble;
    if (trouble.text().len > 0) scene.trouble = .{
        .path = try rows.copy(trouble.path()),
        .line = trouble.line,
        .column = trouble.column,
        .text = try rows.copy(trouble.text()),
        .kind = .failure,
    };
    scene.watches = try player.watches.show(&rows);
    scene.has_watches_below = player.watches.are_below;
    const take = player.take orelse return scene;
    const story = take.story_of();
    try set_story(player, story, &rows, &scene);
    const link = player.link.?;
    scene.facts = try facts.show(&rows, link, &take.changes, &player.asks, story, player.root());
    for (player.page.list()[first..]) |*row| try add_row(player, &rows, row);
    const rows_count = rows.count;
    try add_options(player, &rows);
    const all = rows.list();
    scene.rows = .{ .first = all.ptr, .len = rows_count };
    scene.options = .{ .first = all[rows_count..].ptr, .len = rows.count - rows_count };
    return scene;
}

/// What the writer can choose from.
fn set_story(
    player: *const Player,
    story: *const kreate.Story,
    rows: *Rows,
    scene: *Scene,
) Failure!void {
    const linked = story.linked;
    scene.events = try events.list(rows, player.link.?, player.root());
    scene.has_start = linked.start() != null;
    scene.has_seed = player.seed != null;
    scene.seed = player.seed orelse 0;
    const source = kreate.languages.source_code(linked);
    scene.language = try rows.copy(kreate.languages.code_of(story) orelse source);
    scene.is_right_to_left = kreate.languages.direction_of(story) == .right_to_left;
    var buffer: [codes_bytes_max]u8 = undefined;
    var codes: std.Io.Writer = .fixed(&buffer);
    for (linked.languages) |*language| codes.print("{s}\n", .{language.text()}) catch break;
    scene.languages = try rows.copy(codes.buffered());
}

fn add_row(player: *const Player, rows: *Rows, row: *const kreate.page.Row) Failure!void {
    const page = &player.page;
    const parts = page.parts_of(row);
    var shown: PlayRow = .{
        .text = try rows.copy(parts.text),
        .name = try rows.copy(parts.name),
        .tone = try rows.copy(parts.tone),
        .tags = try rows.copy(parts.tags),
        .spans = try copy_spans(rows, page.spans_of(row)),
        .turns_before = row.turns_before,
        .kind = switch (row.kind) {
            inline else => |kind| @field(PlayKind, @tagName(kind)),
        },
        .glue = row.glue,
        .is_new = player.marks.is_new_row(row.kind, &parts),
    };
    if (row.place) |place| try set_place(player, rows, &shown, place);
    try rows.add(shown);
}

fn add_options(player: *const Player, rows: *Rows) Failure!void {
    const story = player.take.?.story_of();
    for (story.offered(), 0..) |option, position| {
        const menu = &story.run.menu;
        const title = &menu.lines[option.title];
        const parts = marks_module.parts_of_option(story, option);
        var shown: PlayRow = .{
            .text = try rows.copy(parts.text),
            .tone = try rows.copy(parts.tone),
            .spans = try copy_spans(rows, menu.spans[title.spans.start..][0..title.spans.count]),
            .turns_before = player.session.turns_count(),
            .kind = if (option.available) .option else .option_greyed,
            .is_new = player.marks.is_new_option(option.available, &parts),
        };
        const place = kreate.page.option_place(story, @intCast(position));
        try set_place(player, rows, &shown, place);
        try rows.add(shown);
    }
}

fn set_place(
    player: *const Player,
    rows: *Rows,
    shown: *PlayRow,
    place: kreate.page.Place,
) Failure!void {
    const spot = player.link.?.spot_of(place);
    var buffer: [2 * path_bytes_max]u8 = undefined;
    const path = board.join(&buffer, player.root(), spot.path) orelse return;
    shown.path = try rows.copy_path(path);
    shown.line = spot.line;
    shown.column = spot.column;
}

fn copy_spans(rows: *Rows, spans: []const kreate.output.Span) Failure!Spans {
    if (spans.len == 0) return .{};
    const styles = try rows.reserve_list(boundary.Span, @intCast(spans.len));
    for (styles, spans) |*shown, span| {
        assert(span.start <= span.end);
        shown.* = .{ .start = span.start, .end = span.end, .style = try rows.copy(span.style) };
    }
    return .{ .first = styles.ptr, .len = styles.len };
}
