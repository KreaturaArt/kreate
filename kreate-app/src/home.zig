//! What Kreate shows while nothing is open, where fizzy has a page with its own sign: how to
//! begin, the stories opened last, and whose work else is in the app.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const core = @import("core");
const about = @import("about");

/// What fizzy knows a plugin by. This one is the app's alone.
pub const plugin_id = "home";

/// Its manifest, which fizzy shows in the settings. Every other plugin has one as a file.
pub const plugin_options = struct {
    pub const manifest_zon: []const u8 =
        ".{ .id = \"" ++ plugin_id ++ "\", .name = \"Home\", .version = \"" ++ about.version ++
        "\", .description = \"Kreate's first page.\" }";
};

const surface_id = "home.start";

/// What fizzy calls the plugin with, which has nothing in it.
var state: u8 = 0;

var plugin: sdk.Plugin = .{
    .state = undefined,
    .vtable = &.{ .beginFrame = shut_panel },
    .id = plugin_id,
    .display_name = "Home",
};

const icon: dvui.ImageSource = .{
    .imageFile = .{
        .bytes = @embedFile("icon"),
        .name = "ICON.png",
        // The bytes never change, so their address says enough.
        .invalidation = .ptr,
    },
};

const licences = @embedFile("licences");

const icon_side_points: f32 = 96;
const column_points: f32 = 260;
const text_points: f32 = 640;
const recent_max: u32 = 5;

const Row = struct {
    title: []const u8,
    command: []const u8,
    /// The name of its keys among fizzy's.
    keys: []const u8 = "",
};

const rows = [_]Row{
    .{ .title = "New Story…", .command = "kreate.newStory" },
    .{ .title = "Open Folder", .command = "fizzy.openFolder", .keys = "open_folder" },
    // The plugin's tour says which of the two it can (spec §11.6.11).
    .{ .title = "Start the kreatelings Tutorial…", .command = "kreate.startTutorial" },
    .{ .title = "Continue the kreatelings Tutorial", .command = "kreate.continueTutorial" },
    .{ .title = "The Writer's Guide", .command = "kreate.showGuide" },
};

/// Whether the page has the licences in place of everything else.
var shows_licences = false;

/// fizzy declares its places in the first frame, and the Panel shows a view from the next.
const panel_frames_max: u32 = 8;

/// The frames in which a first start may still shut the Panel, and zero once it has.
var panel_frames_left: u32 = 0;

pub fn register(host: *sdk.Host) !void {
    assert(state == 0);
    assert(panel_frames_left == 0);
    if (is_first_start(host)) panel_frames_left = panel_frames_max;
    plugin.state = @ptrCast(&state);
    try host.registerPlugin(&plugin);
    try host.registerSurface(.{
        .id = surface_id,
        .owner = &plugin,
        .title = "Start",
        .keywords = sdk.keywords.ide.home,
        .scrolls_itself = true,
        .draw = draw,
    });
}

/// Whether the profile has no layout yet, which fizzy writes once it has drawn.
fn is_first_start(host: *const sdk.Host) bool {
    const plugins = host.plugins_dir orelse return false;
    assert(std.fs.path.isAbsolute(plugins));
    const profile = std.fs.path.dirname(plugins) orelse return false;
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&buffer, "{s}/layout.zon", .{profile}) catch return false;
    std.Io.Dir.accessAbsolute(dvui.io, path, .{}) catch |err| return err == error.FileNotFound;
    return false;
}

/// Shuts the Panel on a first start, as a person would, so that `layout.zon` keeps it shut.
/// shortcut: fizzy opens it first and the app shuts it after, until fizzy takes a layout to begin
/// with from the app (issue cf54c9e).
fn shut_panel(_: *anyopaque) void {
    if (panel_frames_left == 0) return;
    assert(panel_frames_left <= panel_frames_max);
    panel_frames_left -= 1;
    const host = sdk.host();
    for (host.surfaces.items) |*surface| {
        if (!sdk.keywords.accepts(sdk.keywords.ide.panel, surface.keywords)) continue;
        // Only the view that the Panel shows shuts it.
        if (host.hideSurface(surface.id)) {
            panel_frames_left = 0;
            return;
        }
    }
}

fn draw(_: ?*anyopaque) anyerror!dvui.App.Result {
    comptime assert(licences.len > 0);
    var scroll = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{
        .expand = .both,
        .background = false,
        // Each page begins at its top.
        .id_extra = @intFromBool(shows_licences),
    });
    defer scroll.deinit();
    if (shows_licences) draw_licences() else try draw_start(sdk.host());
    return .ok;
}

fn draw_start(host: *sdk.Host) !void {
    assert(!shows_licences);
    var column = dvui.box(@src(), .{ .dir = .vertical }, .{
        .gravity_x = 0.5,
        .gravity_y = 0.5,
        .min_size_content = .{ .w = column_points },
        .max_size_content = .width(column_points),
    });
    defer column.deinit();
    _ = dvui.image(@src(), .{ .source = icon, .shrink = .ratio }, .{
        .gravity_x = 0.5,
        .min_size_content = .{ .w = icon_side_points, .h = icon_side_points },
        .max_size_content = .{ .w = icon_side_points, .h = icon_side_points },
        .margin = .{ .h = 24 },
    });

    const keybinds = &dvui.currentWindow().keybinds;
    for (rows, 0..) |row, index| {
        if (is_tour(row) and !host.commandEnabled(row.command)) continue;
        const keys = keybinds.get(row.keys) orelse dvui.enums.Keybind{};
        if (row_button(row.title, keys, index)) try host.runCommand(row.command);
    }
    try draw_recent(host);

    dvui.labelNoFmt(@src(), "Kreate " ++ about.version ++ ", based on Fizzy", .{}, .{
        .gravity_x = 0.5,
        .margin = .{ .y = 24 },
        .color_text = .{ .color = dim_text() },
        .font = dvui.Font.theme(.body).larger(-2),
    });
    if (small_button("Licences")) shows_licences = true;
}

/// Whether the row is one of the tour's, of which only the one that can run shows.
fn is_tour(row: Row) bool {
    return std.mem.endsWith(u8, row.command, "Tutorial");
}

/// The stories opened last, by their folders' names.
fn draw_recent(host: *sdk.Host) !void {
    const count: u32 = @intCast(@min(host.recentFolderCount(), recent_max));
    if (count == 0) return;
    dvui.labelNoFmt(@src(), "Recent", .{}, .{
        .margin = .{ .y = 16 },
        .color_text = .{ .color = dim_text() },
    });
    for (0..count) |index| {
        const folder = host.recentFolderAt(index) orelse break;
        if (!row_button(std.fs.path.basename(folder), .{}, rows.len + index)) continue;
        // Opening it changes the list that the path is from.
        const path = try host.arena().dupe(u8, folder);
        return host.setProjectFolder(path);
    }
}

fn draw_licences() void {
    assert(shows_licences);
    var column = dvui.box(@src(), .{ .dir = .vertical }, .{
        .gravity_x = 0.5,
        .max_size_content = .width(text_points),
        .padding = dvui.Rect.all(16),
    });
    defer column.deinit();
    if (small_button("Back")) shows_licences = false;
    var layout = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false });
    defer layout.deinit();
    layout.addText(licences, .{ .font = dvui.Font.theme(.mono) });
}

/// A row as wide as the page's column, with its keys at the end. Whether it was clicked.
fn row_button(title: []const u8, keys: dvui.enums.Keybind, index: usize) bool {
    assert(title.len > 0);
    assert(index < rows.len + recent_max);
    const theme = dvui.themeGet();
    var button: dvui.ButtonWidget = undefined;
    button.init(@src(), .{ .draw_focus = true }, .{
        .id_extra = index,
        .expand = .horizontal,
        .padding = dvui.Rect.all(2),
        .color_fill = .{
            .color = core.widgets.hoverRestFill(theme.color(.window, .fill_hover)),
        },
        .color_fill_hover = .{ .color = theme.color(.window, .fill_hover) },
        .color_fill_press = .{ .color = theme.color(.window, .fill_press) },
    });
    defer button.deinit();
    button.processEvents();
    button.drawBackground();
    const padding: dvui.Options = .{ .padding = dvui.Rect.all(4) };
    core.draw.labelWithKeybind(title, keys, true, padding, padding);
    return button.clicked();
}

fn small_button(title: []const u8) bool {
    assert(title.len > 0);
    return dvui.button(@src(), title, .{}, .{
        .gravity_x = 0.5,
        .font = dvui.Font.theme(.body).larger(-2),
    });
}

fn dim_text() dvui.Color {
    return dvui.themeGet().color(.window, .text).opacity(0.6);
}
