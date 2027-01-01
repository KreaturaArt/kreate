//! How the player looks, in the pane beside a script's text, where fizzy has its previews: a
//! bar with what there is to do, what was played as one reads it, and the options below. A
//! story that is an older one, as the newest has errors, is pale below the first error.
//!
//! Two scripts side by side each have a pane, and both show the one session.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const core = @import("core");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const editor = @import("editor.zig");
const player = @import("player.zig");
const player_commands = @import("player_commands.zig");
const problems = @import("problems.zig");
const settings = @import("settings.zig");
const story_events = @import("story_events.zig");
const travel = @import("travel.zig");

const PlayRow = boundary.PlayRow;
const Scene = boundary.Scene;

/// fizzy draws in every frame: of a long session only the newest rows are shown, until the
/// writer asks for more.
const rows_shown_start: u32 = 300;
const rows_shown_step: u32 = 600;
/// How long what is new lights up, in microseconds.
const flash_time_us: i32 = 1_800_000;
/// A row has its place two frames after it was first drawn.
const settling_frames: u8 = 3;
const side_points: f32 = 18;
/// As many as a story may have.
const languages_max = 64;

/// What a pane keeps between two frames.
const Pane = struct {
    scroll: dvui.ScrollInfo = .{ .vertical = .auto },
    rows_shown: u32 = rows_shown_start,
    /// Of the scene that was drawn last.
    number: u64 = 0,
    replays_count: u32 = 0,
    rows_count: u32 = 0,
    /// What to bring into sight, while frames are left to do so.
    wanted: enum { end, first_new } = .end,
    frames_left: u8 = 0,
    /// A widget of the pane has the keys.
    is_focused: bool = false,
};

/// Where rows are in the scrolled area, as far as this frame knows.
const Landmarks = struct {
    last_turn: ?f32 = null,
    first_new: ?f32 = null,
};

pub fn supports_preview(_: *anyopaque, extension: []const u8) bool {
    return is_script(extension) or language.is_story_test(extension);
}

pub fn is_script(extension: []const u8) bool {
    return std.ascii.eqlIgnoreCase(extension, ".krt") or
        std.ascii.eqlIgnoreCase(extension, ".kreate");
}

/// fizzy draws it beside the text of the file at `path`, which is `text` right now.
pub fn draw_pane(
    _: *anyopaque,
    extension: []const u8,
    path: []const u8,
    text: []const u8,
    number: u64,
    _: std.mem.Allocator,
) anyerror!void {
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{
        .id_extra = @truncate(number),
        .expand = .both,
    });
    defer box.deinit();
    const is_told = if (language.is_story_test(extension))
        language.start() and language.can_play(path)
    else
        language.tell(extension, path, text);
    if (!is_told) return list_view.note("Save the file, and its story plays here.");
    if (is_active(path)) player.follow(path);
    const scene = player.current();
    if (!player.plays(path)) {
        if (list_view.button("Play This Story", 0)) player.follow(path);
        return;
    }
    const pane = dvui.dataGetPtrDefault(null, box.data().id, "pane", Pane, .{});
    notice(pane, scene, box.data().id);
    const focused_before = dvui.lastFocusedIdInFrame();
    draw_bar(scene, hides_text(&box.wd));
    if (scene.trouble.text.len > 0) draw_trouble(&scene.trouble);
    switch (scene.state) {
        .closed => list_view.note("The story is being read."),
        .waiting => if (scene.trouble.text.len == 0) list_view.note("The story is being read."),
        .idle, .menu, .use => draw_session(pane, scene, box.data().id),
    }
    pane.is_focused = dvui.lastFocusedIdInFrameSince(focused_before) != null;
    if (pane.is_focused) take_keys(scene);
}

/// Whether fizzy gives the whole place to the pane, as it does for previews until a person
/// chooses *Split*.
fn hides_text(data: *const dvui.WidgetData) bool {
    const beside = data.parent.data();
    const both = beside.parent.data().contentRect().w;
    // The divider is always there.
    return both > 0 and beside.rect.w > 0.9 * both;
}

fn is_active(path: []const u8) bool {
    const document = sdk.host().activeDoc() orelse return false;
    return std.mem.eql(u8, document.owner.documentPath(document), path);
}

/// Sees whether the scene is another one than in the last frame.
fn notice(pane: *Pane, scene: *const Scene, id: dvui.Id) void {
    if (pane.number == scene.number) return;
    const was_replayed = pane.number != 0 and pane.replays_count != scene.replays_count;
    if (was_replayed) dvui.animation(id, "flash", .{
        .start_val = 1,
        .end_val = 0,
        .end_time = flash_time_us,
    });
    // An error alone leaves the page where it is.
    if (was_replayed or pane.rows_count != scene.rows.len) {
        pane.wanted = if (was_replayed) .first_new else .end;
        pane.frames_left = settling_frames;
    }
    pane.number = scene.number;
    pane.replays_count = scene.replays_count;
    pane.rows_count = @intCast(scene.rows.len);
}

// The bar.

fn draw_bar(scene: *const Scene, is_text_hidden: bool) void {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .padding = .{ .x = side_points - 4, .y = 4, .w = side_points - 4, .h = 4 },
    });
    defer bar.deinit();
    const has_story = player.has_story();
    if (bar_button("From the start", lucide.@"rotate-ccw", has_story)) player.restart();
    if (bar_button("Play from the caret", lucide.play, has_story)) play_here();
    if (bar_button("Back one turn", lucide.@"undo-2", player.can_go_back())) player.go_back();
    if (bar_button("Copy the text", lucide.copy, has_story)) player.copy_text();
    if (bar_button("Save as a test…", lucide.@"flask-conical", scene.turns_count > 0)) {
        // fizzy asks for the name.
        sdk.host().runCommand(player_commands.save_test_id) catch {};
    }
    const title = if (settings.shows_tags()) "Hide the tags" else "Show the tags";
    if (bar_button(title, lucide.hash, has_story)) {
        settings.set_shows_tags(!settings.shows_tags());
    }
    if (scene.watches.len > 0) draw_watches_button();
    draw_seed(scene, has_story);
    draw_languages(scene);
    var buffer: [64]u8 = undefined;
    const is_begun = scene.turns_count > 1 or scene.waiting_count > 0;
    const said = if (is_text_hidden and !is_begun)
        "Split, above, shows the script beside it."
    else
        state_text(scene, &buffer);
    dvui.labelNoFmt(@src(), said, .{}, .{
        .gravity_x = 1,
        .gravity_y = 0.5,
        .color_text = .{ .color = text_color(0.6) },
    });
}

fn draw_watches_button() void {
    const shows = settings.shows_watches();
    const title = if (shows) "Hide the watched values" else "Show the watched values";
    if (bar_button(title, if (shows) lucide.@"eye-off" else lucide.eye, true)) {
        settings.set_shows_watches(!shows);
    }
}

fn play_here() void {
    const here = editor.caret(sdk.host().arena()) orelse return;
    player.begin_at(here.path, here.line);
}

fn draw_seed(scene: *const Scene, has_story: bool) void {
    var buffer: [64]u8 = undefined;
    const format = "Other random numbers than those of seed {d}";
    const title = if (scene.has_seed)
        std.fmt.bufPrint(&buffer, format, .{scene.seed}) catch unreachable
    else
        "Other random numbers";
    if (bar_button(title, lucide.dices, has_story)) player.change_seed();
}

/// The languages that the story is translated to, if there are any.
fn draw_languages(scene: *const Scene) void {
    var codes: [languages_max][]const u8 = undefined;
    var count: u32 = 0;
    var current: usize = 0;
    var tokens = std.mem.tokenizeScalar(u8, scene.languages.slice(), '\n');
    while (tokens.next()) |code| : (count += 1) {
        if (count == codes.len) break;
        codes[count] = code;
        if (std.mem.eql(u8, code, scene.language.slice())) current = count;
    }
    if (count < 2) return;
    var dropdown: core.widgets.DropdownWidget = undefined;
    dropdown.init(@src(), .{ .selected_index = current, .label = codes[current] }, .{
        .gravity_y = 0.5,
        .margin = .{ .x = 4 },
        .padding = .{ .x = 6, .y = 2, .w = 4, .h = 2 },
        .style = .control,
    });
    defer dropdown.deinit();
    if (!dropdown.dropped()) return;
    for (codes[0..count]) |code| {
        if (dropdown.addChoiceLabel(code)) player.speak(code);
    }
}

fn bar_button(title: []const u8, icon: []const u8, is_enabled: bool) bool {
    const fill = dvui.themeGet().color(.control, .fill_hover);
    var button: dvui.WidgetData = undefined;
    const ink: dvui.IconRenderOptions = .{
        .stroke_color = .{ .color = text_color(if (is_enabled) 0.8 else 0.3) },
    };
    const is_clicked = dvui.buttonIcon(@src(), title, icon, .{}, ink, .{
        .data_out = &button,
        // A title may change, and each has its own icon.
        .id_extra = @intFromPtr(icon.ptr),
        .min_size_content = .{ .w = 15, .h = 15 },
        .padding = .all(5),
        .margin = .{ .w = 2 },
        .gravity_y = 0.5,
        .color_fill = .{ .color = core.widgets.hoverRestFill(fill) },
        .color_fill_hover = .{ .color = fill },
        .border = .all(0),
    });
    core.widgets.tooltip(@src(), .{
        .active_rect = button.borderRectScale().r,
    }, "{s}", .{title}, .{ .id_extra = button.id.asUsize() });
    return is_clicked and is_enabled;
}

/// How far the session is, in a few words.
fn state_text(scene: *const Scene, buffer: *[64]u8) []const u8 {
    if (scene.waiting_count > 0) return std.fmt.bufPrint(
        buffer,
        "{d} step{s} can't be played",
        .{ scene.waiting_count, if (scene.waiting_count == 1) "" else "s" },
    ) catch unreachable;
    if (!player.has_story() or scene.turns_count == 0) return "";
    return std.fmt.bufPrint(buffer, "{d} turn{s}", .{
        scene.turns_count, if (scene.turns_count == 1) "" else "s",
    }) catch unreachable;
}

/// Why the story that is shown is an older one; a click goes to the place.
fn draw_trouble(trouble: *const boundary.Row) void {
    const color = list_view.color_of(.failure);
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .margin = .{ .x = side_points, .y = 2, .w = side_points, .h = 6 },
        .padding = .all(7),
        .background = true,
        .corners = .all(5),
        .color_fill = .{ .color = color.opacity(0.14) },
    });
    defer box.deinit();
    const has_place = trouble.path.len > 0;
    if (has_place and dvui.clicked(box.data(), .{})) problems.open(trouble);
    var layout = dvui.textLayout(@src(), .{}, .{
        .expand = .horizontal,
        .background = false,
        .padding = .all(0),
    });
    defer layout.deinit();
    layout.addText(trouble.text.slice(), .{ .color_text = .{ .color = color } });
    if (has_place) layout.format("  {s}:{d}", .{
        std.fs.path.basename(trouble.path.slice()), trouble.line + 1,
    }, .{ .color_text = .{ .color = text_color(0.6) } });
}

// What was played.

fn draw_session(pane: *Pane, scene: *const Scene, id: dvui.Id) void {
    const is_older = scene.trouble.text.len > 0;
    const alpha_before = dvui.alpha(if (is_older) 0.5 else 1);
    defer dvui.alphaSet(alpha_before);
    const flash: f32 = if (dvui.animationGet(id, "flash")) |animation| animation.value() else 0;
    var marks: Landmarks = .{};
    {
        var area = dvui.scrollArea(@src(), .{
            .scroll_info = &pane.scroll,
            .vertical_bar = .auto_overlay,
        }, .{ .expand = .both, .background = false });
        defer area.deinit();
        defer core.widgets.scrollShadows(area);
        var page = dvui.box(@src(), .{ .dir = .vertical }, .{
            .expand = .horizontal,
            .padding = .{ .x = side_points, .y = 4, .w = side_points, .h = 24 },
        });
        defer page.deinit();
        if (scene.is_right_to_left) dim_text(
            "This language is written from right to left, which fizzy doesn't do yet.",
            1,
        );
        const rows = scene.rows.slice();
        const first = first_shown(rows, pane.rows_shown);
        if (first > 0) {
            if (list_view.button("Show Earlier Turns", 1)) pane.rows_shown += rows_shown_step;
        } else if (scene.is_cut) dim_text("The first turns are too long ago to be shown.", 0);
        var index: u32 = first;
        while (index < rows.len) index = draw_paragraph(rows, index, flash, &marks);
        draw_end(scene);
        for (scene.options.slice(), 1..) |*option, number| {
            draw_option(option, @intCast(number), flash);
        }
    }
    settle(pane, &marks);
}

/// The first row to show so that not many more than `count` are: a turn's.
fn first_shown(rows: []const PlayRow, count: u32) u32 {
    if (rows.len <= count) return 0;
    var index: u32 = @intCast(rows.len - count);
    while (index > 0 and !rows[index].kind.is_turn()) index -= 1;
    return index;
}

/// Brings what was just played into sight, once the rows have their places.
fn settle(pane: *Pane, marks: *const Landmarks) void {
    if (pane.frames_left == 0) return;
    pane.frames_left -= 1;
    dvui.refresh(null, @src(), null);
    const view = pane.scroll.viewport;
    switch (pane.wanted) {
        // A long turn is read from its start.
        .end => {
            const start = (marks.last_turn orelse 0) - 8;
            const end = pane.scroll.scrollMax(.vertical);
            pane.scroll.scrollToOffset(.vertical, @min(start, end));
        },
        .first_new => {
            const top = marks.first_new orelse return;
            const is_in_sight = top >= view.y and top < view.y + view.h * 0.9;
            if (!is_in_sight) pane.scroll.scrollToOffset(.vertical, top - view.h / 3);
        },
    }
}

/// Draws the row at `start`, with those that continue its text, and returns the next one.
fn draw_paragraph(rows: []const PlayRow, start: u32, flash: f32, marks: *Landmarks) u32 {
    const row = &rows[start];
    var end = start + 1;
    const is_text = row.kind == .line or row.kind == .bark;
    while (is_text and end < rows.len and rows[end - 1].glue and rows[end].kind == row.kind) {
        end += 1;
    }
    var is_new = false;
    for (rows[start..end]) |*part| is_new = is_new or part.is_new;
    const space: f32 = switch (row.kind) {
        .pick, .turn => 10,
        .line, .bark => 3,
        else => 1,
    };
    const glow = dvui.themeGet().color(.highlight, .fill).opacity(0.35 * flash);
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .id_extra = start,
        .expand = .horizontal,
        .margin = .{ .y = space, .h = space },
        .background = is_new and flash > 0,
        .corners = .all(4),
        .color_fill = .{ .color = glow },
    });
    defer box.deinit();
    const top = box.data().rect.y;
    if (row.kind.is_turn()) marks.last_turn = top;
    if (is_new and marks.first_new == null) marks.first_new = top;
    take_journey(box.data(), row);
    switch (row.kind) {
        .pick, .turn => draw_turn(row),
        .line, .bark => draw_text(rows[start..end]),
        else => draw_remark(row),
    }
    return end;
}

/// The divider before a turn, with what the writer did, and the way back to before it. Before
/// the first there is nothing, so it is played again.
fn draw_turn(row: *const PlayRow) void {
    const color = dvui.themeGet().color(.highlight, .fill);
    if (row.turns_before > 0) {
        if (list_view.small_icon("Back to before this", lucide.@"undo-2", 0)) {
            player.go_back_to(row.turns_before);
        }
    } else if (player.can_go_back()) {
        if (list_view.small_icon("Again from here", lucide.@"rotate-ccw", 0)) {
            player.go_back_to(1);
        }
    }
    const font = if (row.kind == .pick)
        dvui.Font.theme(.body).withWeight(.bold)
    else
        dvui.Font.theme(.mono);
    var layout = dvui.textLayout(@src(), .{}, .{
        .background = false,
        .padding = .all(0),
        .gravity_y = 0.5,
    });
    layout.addText(row.text.slice(), .{ .font = font, .color_text = .{ .color = color } });
    layout.deinit();
    _ = dvui.separator(@src(), .{
        .expand = .horizontal,
        .gravity_y = 0.5,
        .margin = .{ .x = 8 },
        .color_fill = .{ .color = color.opacity(0.35) },
    });
}

/// A line of the story's, with the ones that are glued to it.
fn draw_text(parts: []const PlayRow) void {
    const row = &parts[0];
    if (row.kind == .bark) {
        // It is said beside the run.
        _ = dvui.separator(@src(), .{
            .expand = .vertical,
            .min_size_content = .{ .w = 2 },
            .margin = .{ .x = 4, .w = 8 },
            .color_fill = .{ .color = text_color(0.3) },
        });
    }
    var layout = dvui.textLayout(@src(), .{}, .{
        .expand = .horizontal,
        .background = false,
        .padding = .all(0),
    });
    defer layout.deinit();
    const body = dvui.Font.theme(.body).larger(1);
    const dim: dvui.Options = .{
        .font = body.larger(-1),
        .color_text = .{ .color = text_color(0.55) },
    };
    if (row.name.len > 0) layout.addText(row.name.slice(), .{
        .font = body.withWeight(.bold),
        .color_text = .{ .color = text_color(1) },
    });
    if (row.tone.len > 0) layout.format(" ({s})", .{row.tone.slice()}, dim);
    if (row.name.len > 0 or row.tone.len > 0) layout.addText("  ", .{ .font = body });
    for (parts) |*part| add_spans(layout, part, body, text_color(1));
    if (!settings.shows_tags()) return;
    for (parts) |*part| add_tags(layout, part, dim);
}

fn add_tags(layout: *dvui.TextLayoutWidget, row: *const PlayRow, options: dvui.Options) void {
    var tags = std.mem.tokenizeScalar(u8, row.tags.slice(), '\n');
    while (tags.next()) |tag| layout.format("   # {s}", .{tag}, options);
}

/// Adds the text of a line, its stressed words slanted and those of a style in a colour.
fn add_spans(
    layout: *dvui.TextLayoutWidget,
    row: *const PlayRow,
    font: dvui.Font,
    color: dvui.Color,
) void {
    const text = row.text.slice();
    var at: u32 = 0;
    // Each turn adds the letters up to the next end of a span.
    while (at < text.len) {
        const end = next_edge(row.spans.slice(), at, @intCast(text.len));
        assert(end > at and end <= text.len);
        const look = look_of(row.spans.slice(), at);
        layout.addText(text[at..end], .{
            .font = if (look.is_stressed) font.withStyle(.italic) else font,
            .color_text = .{ .color = if (look.is_styled) style_color() else color },
        });
        at = end;
    }
}

const Look = struct { is_stressed: bool, is_styled: bool };

fn look_of(spans: []const boundary.Span, at: u32) Look {
    var look: Look = .{ .is_stressed = false, .is_styled = false };
    for (spans) |span| {
        if (at < span.start or at >= span.end) continue;
        // Emphasis has no name.
        if (span.style.len == 0) look.is_stressed = true else look.is_styled = true;
    }
    return look;
}

/// Where a span begins or ends next after `at`, or `len`.
fn next_edge(spans: []const boundary.Span, at: u32, len: u32) u32 {
    var next = len;
    for (spans) |span| {
        if (span.start > at) next = @min(next, span.start);
        if (span.end > at) next = @min(next, span.end);
    }
    return next;
}

fn style_color() dvui.Color {
    const theme = dvui.themeGet();
    return theme.color(.highlight, .fill).lerp(theme.color(.window, .text), 0.3);
}

/// What is no text of the story's: a call of the host's, a setting, why a run ended.
fn draw_remark(row: *const PlayRow) void {
    const mono = dvui.Font.theme(.mono);
    const body = dvui.Font.theme(.body);
    const before, const font = switch (row.kind) {
        .setting => .{ "", mono },
        .call => .{ "→ ", mono },
        .wait => .{ "… ", mono },
        .ended => .{ "The run has ended.", body.withStyle(.italic) },
        .ran_out => .{ "The run has ended: nothing is left in ", body.withStyle(.italic) },
        .remark, .answer => .{ "", body },
        .watch => .{ " = ", mono },
        .pick, .turn, .line, .bark, .option, .option_greyed => unreachable,
    };
    const color = if (row.kind == .remark) list_view.color_of(.failure) else text_color(0.55);
    var layout = dvui.textLayout(@src(), .{}, .{
        .expand = .horizontal,
        .background = false,
        .padding = .all(0),
    });
    defer layout.deinit();
    const options: dvui.Options = .{ .font = font, .color_text = .{ .color = color } };
    // Only a watched expression has a name.
    layout.addText(row.name.slice(), options);
    layout.addText(before, options);
    layout.addText(row.text.slice(), options);
}

/// What there is to do where no option waits.
fn draw_end(scene: *const Scene) void {
    switch (scene.state) {
        .use => if (big_button("Resume", 2)) player.end_use(),
        .idle => if (scene.turns_count == 0) {
            if (scene.has_start and big_button("Play from the Start", 3)) player.restart();
            if (scene.events.len > 0 and big_button("Show the Events", 4)) {
                _ = sdk.host().revealSurface(story_events.surface_id);
            }
        },
        .menu, .closed, .waiting => {},
    }
}

fn big_button(title: []const u8, number: usize) bool {
    const color = dvui.themeGet().color(.highlight, .fill);
    return dvui.button(@src(), title, .{}, .{
        .id_extra = number,
        .corners = .all(5),
        .border = .all(0),
        .color_fill = .{ .color = color.opacity(0.18) },
        .color_fill_hover = .{ .color = color.opacity(0.3) },
        .margin = .{ .y = 10 },
        .padding = .{ .x = 10, .y = 5, .w = 10, .h = 5 },
        .style = .control,
    });
}

fn draw_option(option: *const PlayRow, number: u32, flash: f32) void {
    assert(option.kind == .option or option.kind == .option_greyed);
    // Many a theme has the same fill for its controls as for what is behind them.
    const color = dvui.themeGet().color(.highlight, .fill);
    const strength: f32 = if (option.is_new) 0.1 + 0.4 * flash else 0.1;
    var button: dvui.ButtonWidget = undefined;
    button.init(@src(), .{}, .{
        .id_extra = number,
        .expand = .horizontal,
        .margin = .{ .y = if (number == 1) 12 else 3, .h = 3 },
        .padding = .{ .x = 10, .y = 6, .w = 10, .h = 6 },
        .corners = .all(5),
        .style = .control,
        .color_fill = .{ .color = color.opacity(strength) },
        .color_fill_hover = .{ .color = color.opacity(strength + 0.12) },
        .color_fill_press = .{ .color = color.opacity(strength + 0.2) },
        .border = .all(0),
    });
    defer button.deinit();
    take_journey(button.data(), option);
    button.processEvents();
    button.drawBackground();
    button.drawFocus();
    draw_title(option, number);
    if (button.clicked()) _ = player.pick(number);
}

fn draw_title(option: *const PlayRow, number: u32) void {
    const body = dvui.Font.theme(.body);
    const strength: f32 = if (option.kind == .option) 1 else 0.45;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    dvui.label(@src(), "{d}", .{number}, .{
        .padding = .{ .w = 10 },
        .font = body,
        .color_text = .{ .color = text_color(0.5 * strength) },
    });
    // The button has the events.
    var layout = dvui.textLayout(@src(), .{ .process_events_in_deinit = false }, .{
        .expand = .horizontal,
        .background = false,
        .padding = .all(0),
        .gravity_y = 0.5,
    });
    defer layout.deinit();
    if (option.tone.len > 0) layout.format("({s}) ", .{option.tone.slice()}, .{
        .color_text = .{ .color = text_color(0.55 * strength) },
    });
    add_spans(layout, option, body, text_color(strength));
}

// What the writer does.

/// A click with Ctrl, or Cmd on a Mac, goes to the place where the row is written.
fn take_journey(data: *dvui.WidgetData, row: *const PlayRow) void {
    if (row.path.len == 0) return;
    for (dvui.events()) |*event| {
        if (event.evt != .mouse or !dvui.eventMatchSimple(event, data)) continue;
        const mouse = &event.evt.mouse;
        if (!mouse.mod.matchBind("ctrl/cmd")) continue;
        switch (mouse.action) {
            .press => if (mouse.button.pointer()) {
                event.handle(@src(), data);
                travel.go_to(&.{
                    .path = row.path.slice(),
                    .line = row.line,
                    .column = row.column,
                });
            },
            .position => dvui.cursorSet(.hand),
            else => {},
        }
    }
}

/// The digits pick while the writer is in the pane, and not in a text.
fn take_keys(scene: *const Scene) void {
    for (dvui.events()) |*event| {
        if (event.handled or event.evt != .key) continue;
        const key = &event.evt.key;
        if (key.action != .down or key.mod != .none) continue;
        const number = digit_of(key.code) orelse continue;
        if (scene.state != .menu or !player.pick(number)) continue;
        event.handled = true;
        return;
    }
}

fn digit_of(code: dvui.enums.Key) ?u32 {
    return switch (code) {
        .one, .kp_1 => 1,
        .two, .kp_2 => 2,
        .three, .kp_3 => 3,
        .four, .kp_4 => 4,
        .five, .kp_5 => 5,
        .six, .kp_6 => 6,
        .seven, .kp_7 => 7,
        .eight, .kp_8 => 8,
        .nine, .kp_9 => 9,
        else => null,
    };
}

fn text_color(strength: f32) dvui.Color {
    return dvui.themeGet().color(.window, .text).opacity(strength);
}

fn dim_text(text: []const u8, number: usize) void {
    dvui.labelNoFmt(@src(), text, .{}, .{
        .id_extra = number,
        .color_text = .{ .color = text_color(0.5) },
    });
}

const testing = std.testing;

test "the letters of a line by their spans" {
    const spans = [_]boundary.Span{
        .{ .start = 2, .end = 6, .style = .of("") },
        .{ .start = 4, .end = 8, .style = .of("loud") },
    };
    var at: u32 = 0;
    for ([_]u32{ 2, 4, 6, 8, 10 }, 0..) |edge, turn| {
        const look = look_of(&spans, at);
        try testing.expectEqual(turn == 1 or turn == 2, look.is_stressed);
        try testing.expectEqual(turn == 2 or turn == 3, look.is_styled);
        at = next_edge(&spans, at, 10);
        try testing.expectEqual(edge, at);
    }
}

test "a long session is shown from a turn on" {
    var rows: [10]PlayRow = @splat(.{});
    rows[0].kind = .turn;
    rows[4].kind = .pick;
    try testing.expectEqual(0, first_shown(&rows, 10));
    try testing.expectEqual(4, first_shown(&rows, 5));
    try testing.expectEqual(4, first_shown(&rows, 3));
    try testing.expectEqual(0, first_shown(&rows, 8));
}
