//! How the plugin's lists look: a row for each place, with its icon, what it says, what can be
//! done about it and where it is. A list has thousands of rows at times and fizzy draws in every
//! frame, so all rows have one height and only those in sight are made.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const icons = @import("icons");
const core = @import("core");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");

const Row = boundary.Row;
const RowKind = boundary.RowKind;

pub const buttons_max = 8;
/// The titles of a row's buttons, of which there are as many as it returns.
const ButtonsOf = fn (row: *const Row, titles: *[buttons_max][]const u8) u32;

/// What a person did in a list: `row` is the one's index in its rows.
pub const Choice = struct {
    row: u32,
    act: union(enum) { open, button: u32 },
};

pub const Options = struct {
    rows: []const Row,
    /// The ones to show, as indices, or all of them.
    shown: ?[]const u32 = null,
    /// The one to mark, as an index in `rows`.
    current: ?u32 = null,
    /// What a row says of its place: nothing, the file's name where the row is a line of it, or
    /// its path.
    place: enum { none, name, path } = .path,
    buttons_of: ?*const ButtonsOf = null,
    /// Only the row under the pointer has its buttons, where the text needs the room.
    hides_buttons: bool = false,
    /// Draws what else stands at the right of the row at `index`, in the row's box.
    draw_end: ?*const fn (index: u32, is_hovered: bool) void = null,
    /// Draws an entry in the place of the text of the row at `index`; false, and nothing, for
    /// a row that isn't written in.
    draw_entry: ?*const fn (index: u32) bool = null,
    /// What a list without rows says.
    nothing: []const u8,
};

/// How far within a row an inner one is, in points.
const indent_points: f32 = 14;
const row_padding_points: f32 = 3;
/// Of what came of a test before something changed.
const old_opacity: f32 = 0.5;

/// Where a list is scrolled to. It must stay where it is.
pub const List = struct {
    scroll: dvui.ScrollInfo = .{ .vertical = .given },
    /// The position of a row to bring into sight.
    wanted: ?u32 = null,

    pub fn draw(list: *List, options: Options) ?Choice {
        const count = if (options.shown) |shown| shown.len else options.rows.len;
        if (count == 0) {
            note(options.nothing);
            return null;
        }
        const height = row_height();
        list.scroll.virtual_size.h = height * @as(f32, @floatFromInt(count));
        list.bring_into_sight(count, height);
        var area = dvui.scrollArea(@src(), .{
            .scroll_info = &list.scroll,
            .vertical_bar = .auto_overlay,
        }, .{ .expand = .both, .background = false });
        defer area.deinit();
        defer core.widgets.scrollShadows(area);

        var choice: ?Choice = null;
        const first = position_at(list.scroll.viewport.y, height, count);
        const last = position_at(list.scroll.viewport.y + list.scroll.viewport.h, height, count);
        for (first..@min(last + 1, count)) |position| {
            const index: u32 = if (options.shown) |shown|
                shown[position]
            else
                @intCast(position);
            const top = height * @as(f32, @floatFromInt(position));
            const place: dvui.Rect = .{
                .y = top,
                .w = list.scroll.viewport.w,
                .h = height,
            };
            if (draw_row(&options, index, place)) |act| choice = .{ .row = index, .act = act };
        }
        return choice;
    }

    fn bring_into_sight(list: *List, count: usize, height: f32) void {
        const position = list.wanted orelse return;
        // Its size isn't known before it was drawn once.
        if (list.scroll.viewport.h == 0) return dvui.refresh(null, @src(), null);
        list.wanted = null;
        if (position >= count) return;
        const top = height * @as(f32, @floatFromInt(position));
        const view = &list.scroll.viewport;
        if (top < view.y) list.scroll.scrollToOffset(.vertical, top);
        const bottom = top + height;
        if (bottom > view.y + view.h) list.scroll.scrollToOffset(.vertical, bottom - view.h);
    }
};

/// The row at `offset` points from the top.
fn position_at(offset: f32, height: f32, count: usize) usize {
    assert(height > 0 and count > 0);
    const limit: f32 = @floatFromInt(count);
    return @intFromFloat(std.math.clamp(@floor(offset / height), 0, limit));
}

fn row_height() f32 {
    const text = dvui.Font.theme(.body).lineHeight();
    return @round(@max(text, core.widgets.treeRowGlyphSize().h) + 2 * row_padding_points);
}

fn draw_row(options: *const Options, index: u32, place: dvui.Rect) ?@FieldType(Choice, "act") {
    const row = &options.rows[index];
    const theme = dvui.themeGet();
    var box = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .id_extra = index,
        .rect = place,
        .padding = .{ .x = 6 + indent_points * @as(f32, @floatFromInt(row.depth)), .w = 12 },
        .role = .list_item,
    });
    defer box.deinit();
    const is_current = if (options.current) |current| current == index else false;
    const is_hovered = core.widgets.hovered(box.data());
    if (is_current or is_hovered) {
        // By the text's colour, as a panel is filled as the controls are.
        const strength: f32 = if (is_current) 0.14 else 0.07;
        const color = theme.color(.window, .text).opacity(strength);
        box.data().borderRectScale().r.fill(.all(4), .{ .color = .{ .color = color } });
    }

    icon(row.kind, row.is_old);
    // What stands on the right first: a long text is the one that is cut short.
    switch (options.place) {
        .none => {},
        .name => if (row.kind == .text) draw_place(row, std.fs.path.basename(row.path.slice())),
        .path => draw_place(row, path_shown(row.path.slice())),
    }
    if (options.draw_end) |draw_end| draw_end(index, is_hovered);
    var act: ?@FieldType(Choice, "act") = null;
    if (options.buttons_of) |buttons_of| if (is_hovered or !options.hides_buttons) {
        var titles: [buttons_max][]const u8 = undefined;
        const count = buttons_of(row, &titles);
        for (titles[0..count], 0..) |title, number| {
            if (button(title, number)) act = .{ .button = @intCast(number) };
        }
    };
    if (options.draw_entry) |draw_entry| if (draw_entry(index)) return act;
    var label: dvui.WidgetData = undefined;
    dvui.labelNoFmt(@src(), row.text.slice(), .{ .align_y = 0.5 }, .{
        .data_out = &label,
        .expand = .horizontal,
        .gravity_y = 0.5,
        .padding = .{ .x = 5 },
        .color_text = .{
            .color = theme.color(.window, .text).opacity(if (row.is_old) old_opacity else 1),
        },
    });
    if (dvui.clicked(box.data(), .{}) and act == null) act = .open;
    const width = label.options.fontGet().textSize(row.text.slice()).w;
    if (width > label.contentRect().w + 1) {
        // What stands at the right may have one of its own.
        const hovered = if (options.draw_end != null) &label else box.data();
        core.widgets.tooltip(@src(), .{
            .active_rect = hovered.borderRectScale().r,
        }, "{s}", .{row.text.slice()}, .{ .id_extra = index });
    }
    return act;
}

/// The path from the open folder on.
fn path_shown(path: []const u8) []const u8 {
    const folder = sdk.host().folder() orelse return path;
    if (!std.mem.startsWith(u8, path, folder)) return path;
    return std.mem.trimStart(u8, path[folder.len..], "/\\");
}

/// The file, and the line as a person counts it.
fn draw_place(row: *const Row, file: []const u8) void {
    const shown = dim(dvui.themeGet().color(.window, .text));
    dvui.label(@src(), "{s}:{d}", .{ file, row.line + 1 }, .{
        .gravity_x = 1,
        .gravity_y = 0.5,
        .padding = .{ .x = 8 },
        .color_text = .{ .color = shown },
    });
}

/// A small button of a row or a header.
pub fn button(title: []const u8, number: usize) bool {
    return dvui.button(@src(), title, .{}, .{
        .id_extra = number,
        .gravity_x = 1,
        .gravity_y = 0.5,
        .margin = .{ .x = 6 },
        .padding = .{ .x = 6, .w = 6 },
        .style = .control,
    });
}

/// A small icon to click, which a tooltip explains. At a `side` of 1 it stands at the right.
pub fn small_icon(title: []const u8, drawing: []const u8, side: f32) bool {
    const ink_color = dvui.themeGet().color(.window, .text).opacity(0.45);
    const ink: dvui.IconRenderOptions = .{ .stroke_color = .{ .color = ink_color } };
    const fill = dvui.themeGet().color(.control, .fill_hover);
    var shown: dvui.WidgetData = undefined;
    const is_clicked = dvui.buttonIcon(@src(), title, drawing, .{}, ink, .{
        .data_out = &shown,
        .min_size_content = .all(12),
        .padding = .all(3),
        .margin = .{ .w = 5 },
        .gravity_x = side,
        .gravity_y = 0.5,
        .color_fill = .{ .color = core.widgets.hoverRestFill(fill) },
        .color_fill_hover = .{ .color = fill },
        .border = .all(0),
    });
    core.widgets.tooltip(@src(), .{
        .active_rect = shown.borderRectScale().r,
    }, "{s}", .{title}, .{});
    return is_clicked;
}

/// A small drawing at the right of a row, which a tooltip explains.
pub fn mark(title: []const u8, drawing: []const u8) void {
    const color = dim(dvui.themeGet().color(.window, .text));
    var shown: dvui.WidgetData = undefined;
    dvui.icon(@src(), title, drawing, .{ .stroke_color = .{ .color = color } }, .{
        .data_out = &shown,
        .min_size_content = .all(12),
        .gravity_x = 1,
        .gravity_y = 0.5,
    });
    core.widgets.tooltip(@src(), .{
        .active_rect = shown.borderRectScale().r,
    }, "{s}", .{title}, .{});
}

/// One of a few that a list shows one of, which is `is_chosen` or not.
pub fn choice_button(title: []const u8, number: usize, is_chosen: bool) bool {
    return dvui.button(@src(), title, .{}, .{
        .id_extra = number,
        .gravity_x = 1,
        .gravity_y = 0.5,
        .margin = .{ .x = 4 },
        .padding = .{ .x = 6, .w = 6 },
        .style = if (is_chosen) .highlight else .control,
    });
}

/// A line of text in a list's place.
pub fn note(text: []const u8) void {
    dvui.labelNoFmt(@src(), text, .{}, .{
        .padding = .all(8),
        .color_text = .{ .color = dim(dvui.themeGet().color(.window, .text)) },
    });
}

fn dim(color: dvui.Color) dvui.Color {
    return color.opacity(0.6);
}

/// The kind's icon, where a tree's icon would be. fizzy's own way to draw one keeps what it drew
/// first, which in a panel that slides open is a part of it.
pub fn icon(kind: RowKind, is_old: bool) void {
    var slot = core.widgets.treeRowGlyph(@src(), .{});
    defer slot.deinit();
    const color = color_of(kind).opacity(if (is_old) old_opacity else 1);
    const colors: dvui.IconRenderOptions = .{ .stroke_color = .{ .color = color } };
    const options = core.widgets.treeRowIconOptions(.{});
    dvui.icon(@src(), @tagName(kind), icon_of(kind), colors, options);
}

fn icon_of(kind: RowKind) []const u8 {
    const lucide = icons.tvg.lucide;
    return switch (kind) {
        .failure => lucide.@"circle-x",
        .information => lucide.info,
        .todo => lucide.flag,
        .area => lucide.@"map-pin",
        .cue => lucide.@"message-square",
        .function => lucide.@"square-function",
        .variable => lucide.variable,
        .type => lucide.shapes,
        .value => lucide.dot,
        .constant => lucide.tag,
        .field => lucide.minus,
        .file => lucide.@"file-text",
        .text => lucide.text,
        .level => lucide.map,
        .event => lucide.zap,
        .watch => lucide.eye,
        .add => lucide.plus,
        .test_unrun => lucide.circle,
        .test_waiting => lucide.hourglass,
        .test_passed => lucide.@"circle-check",
        .test_failed => lucide.@"circle-x",
        .missed => lucide.@"eye-off",
        .heading => lucide.@"chevron-down",
        .speaker => lucide.@"user-round",
        .folder => lucide.folder,
    };
}

pub fn color_of(kind: RowKind) dvui.Color {
    const theme = dvui.themeGet();
    return switch (kind) {
        // The red alone is hard to read as a line or a digit on fizzy's dark themes.
        .failure, .test_failed => theme.color(.err, .fill).lerp(theme.color(.window, .text), 0.35),
        .information, .area, .cue, .event, .test_passed, .heading => theme.color(.highlight, .fill),
        else => dim(theme.color(.window, .text)),
    };
}

test "the rows in sight" {
    try std.testing.expectEqual(0, position_at(-5, 10, 3));
    try std.testing.expectEqual(0, position_at(9, 10, 3));
    try std.testing.expectEqual(2, position_at(20, 10, 3));
    try std.testing.expectEqual(3, position_at(1000, 10, 3));
}
