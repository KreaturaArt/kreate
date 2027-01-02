//! What the plugin registers with fizzy: colours for kreate's scripts, the language server's
//! answers for all files of a story, its lists beside the text, and its icon.

const std = @import("std");
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const highlight = @import("src/highlight.zig");
const language = @import("src/language.zig");
const lists = @import("src/lists.zig");
const player_view = @import("src/player_view.zig");
const settings = @import("src/settings.zig");

/// The plugin's identity from plugin.zig.zon. The SDK's own root of the library reads it here.
pub const plugin_options = @import("fizzy_plugin_options");

/// What an app that has the plugin linked in asks for (kreate-app/).
pub const plugin_id = plugin_options.id;

/// What fizzy calls with the plugin's state, which has nothing in it: language.zig keeps its own.
var state: u8 = 0;

var plugin: sdk.Plugin = .{
    .state = undefined,
    .vtable = &.{
        .deinit = deinit,
        .beginFrame = lists.begin_frame,
        .tickKeybinds = lists.tick_keys,
        .settingsChanged = lists.settings_changed,
    },
    .id = plugin_options.id,
    .display_name = plugin_options.name,
};

/// fizzy calls it before it lets go of the library.
fn deinit(_: *anyopaque) void {
    language.stop();
    settings.free();
}

const language_support: sdk.LanguageSupport = .{
    .id = plugin_options.id,
    .owner = &plugin,
    .vtable = &.{
        .supportsPreview = player_view.supports_preview,
        .previewPane = player_view.draw_pane,
        .treeSitterHighlight = highlight.tree_sitter_highlight,
        .documentOpened = language.document_opened,
        .hover = language.hover,
        .completion = language.completion,
        .gotoDefinition = language.definition,
        .supportsFormat = language.supports_format,
        .format = language.format,
    },
};

const icon: dvui.ImageSource = .{
    .imageFile = .{
        .bytes = @embedFile("ICON.png"),
        .name = "ICON.png",
        // The bytes never change, so their address says enough.
        .invalidation = .ptr,
    },
};

/// Shown where fizzy leaves the icon's size to the plugin.
const icon_size_points: f32 = 32;

/// `sdk.Host.Painter.draw`: whether the plugin drew what fizzy asks for. The icon fits itself to
/// the place, a card of the store or a row of the settings.
fn paint(_: ?*anyopaque, subject: sdk.Host.Painter.Subject) bool {
    if (subject != .plugin_logo) return false;
    _ = dvui.image(@src(), .{ .source = icon, .shrink = .ratio }, .{
        .expand = .ratio,
        .gravity_x = 0.5,
        .gravity_y = 0.5,
        .min_size_content = .{ .w = icon_size_points, .h = icon_size_points },
    });
    return true;
}

/// fizzy calls it once, when it has loaded the library.
pub fn register(host: *sdk.Host) !void {
    comptime std.debug.assert(std.mem.eql(u8, plugin_options.id, "kreate"));
    std.debug.assert(state == 0);
    plugin.state = @ptrCast(&state);
    try host.registerPlugin(&plugin);
    try host.registerPainter(.{ .owner = &plugin, .draw = paint });
    try host.registerLanguageSupport(language_support);
    try language.listen(host, &plugin);
    try settings.set_up(host, &plugin);
    try lists.register(host, &plugin);
}

test {
    _ = highlight;
    _ = language;
    _ = lists;
    _ = player_view;
    _ = @import("src/building.zig");
    _ = @import("src/own_snippets.zig");
    _ = @import("src/player.zig");
    _ = @import("src/story_events.zig");
    _ = @import("src/story_numbers.zig");
    _ = @import("src/story_tests.zig");
    _ = @import("src/test_opening.zig");
    _ = @import("src/tutorial_view.zig");
    _ = @import("src/variables.zig");
    _ = @import("src/jumps.zig");
}
