//! What the plugin adds to fizzy beside the text: its views and panels, their commands, the marks
//! in the file tree, and the key for the next problem.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const core = @import("core");
const sdk = @import("fizzy_sdk");
const building = @import("building.zig");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const help = @import("help.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const menu = @import("menu.zig");
const new_files = @import("new_files.zig");
const outline = @import("outline.zig");
const own_snippets = @import("own_snippets.zig");
const player_commands = @import("player_commands.zig");
const player = @import("player.zig");
const problems = @import("problems.zig");
const references = @import("references.zig");
const search = @import("search.zig");
const settings = @import("settings.zig");
const story_events = @import("story_events.zig");
const story_numbers = @import("story_numbers.zig");
const story_tests = @import("story_tests.zig");
const travel = @import("travel.zig");
const tutorial = @import("tutorial.zig");
const variables = @import("variables.zig");
const watched = @import("watched.zig");

const Host = sdk.Host;

const problems_id = "kreate.problems";
const outline_id = "kreate.outline";

pub fn register(host: *Host, owner: *sdk.Plugin) !void {
    try register_surfaces(host, owner);
    try register_commands(host, owner);
    try player_commands.register(host, owner);
    try new_files.register(host, owner);
    try help.register(host, owner);
    try building.register(host, owner);
    try own_snippets.register(host, owner);
    try menu.register(host, owner);
    try tutorial.register(host, owner);
    try host.registerFileRowDecorator(.{ .owner = owner, .draw = draw_mark });
    try host.registerMenuSection(.{
        .id = "kreate.menu.document",
        .parent_menu_id = "text.menu.document",
        .owner = owner,
        .draw = draw_menu,
    });
}

fn register_surfaces(host: *Host, owner: *sdk.Plugin) !void {
    const Surface = sdk.Surface;
    const surfaces = [_]Surface{
        .{
            .id = problems_id,
            .title = "Problems",
            .icon = .{ .tvg = lucide.@"triangle-alert" },
            .keywords = sdk.keywords.ide.panel,
            .draw = problems.draw_problems,
        },
        .{
            .id = references.surface_id,
            .title = "References",
            .icon = .{ .tvg = lucide.link },
            .keywords = sdk.keywords.ide.panel,
            .draw = references.draw_references,
        },
        .{
            .id = story_numbers.surface_id,
            .title = "Word Count",
            .icon = .{ .tvg = lucide.@"chart-column" },
            .keywords = sdk.keywords.ide.panel,
            .draw = story_numbers.draw_numbers,
        },
        .{
            .id = outline_id,
            .title = "Outline",
            .icon = .{ .tvg = lucide.@"list-tree" },
            .keywords = sdk.keywords.ide.sidebar,
            .draw = outline.draw_outline,
        },
        .{
            .id = story_events.surface_id,
            .title = "Events",
            .icon = .{ .tvg = lucide.zap },
            .keywords = sdk.keywords.ide.sidebar,
            .draw = story_events.draw_events,
        },
        .{
            .id = variables.surface_id,
            .title = "Variables",
            .icon = .{ .tvg = lucide.variable },
            .keywords = sdk.keywords.ide.sidebar,
            .draw = variables.draw_variables,
        },
        .{
            .id = story_tests.surface_id,
            .title = "Tests",
            .icon = .{ .tvg = lucide.@"flask-conical" },
            .keywords = sdk.keywords.ide.sidebar,
            .draw = story_tests.draw_tests,
        },
        .{
            .id = search.surface_id,
            .title = "Go to Anything",
            .icon = .{ .tvg = lucide.search },
            .keywords = sdk.keywords.ide.sidebar,
            .draw = search.draw_search,
        },
        .{
            .id = tutorial.surface_id,
            .title = "Tutorial",
            .icon = .{ .tvg = lucide.@"graduation-cap" },
            .keywords = sdk.keywords.ide.sidebar,
            .draw = tutorial.draw_tutorial,
        },
    };
    comptime assert(surfaces.len == scopes.len);
    for (surfaces, 0..) |surface, index| try register_scoped(host, owner, surface, @intCast(index));
}

/// Registers `surface` to draw in a scope of its own, the one at `index`.
fn register_scoped(host: *Host, owner: *sdk.Plugin, surface: sdk.Surface, index: u32) !void {
    assert(index < scopes.len);
    assert(surface.ctx == null);
    const scope = &scopes[index];
    scope.* = .{ .draw = surface.draw, .id_extra = index + 1 };
    var registered = surface;
    registered.owner = owner;
    registered.scrolls_itself = true;
    registered.ctx = scope;
    registered.draw = draw_scoped;
    try host.registerSurface(registered);
}

/// A surface's own draw, and the widget ids it has apart from the others'.
const Scope = struct {
    draw: *const fn (ctx: ?*anyopaque) anyerror!dvui.App.Result,
    id_extra: u32,
};

/// One for each of the surfaces above.
var scopes: [9]Scope = undefined;

/// Draws a surface in a box of its own. When a region swaps one view for another, fizzy draws
/// the one going out again in the same place, and the lists of two views would have the same
/// widget ids (`list_view.zig`).
fn draw_scoped(ctx: ?*anyopaque) anyerror!dvui.App.Result {
    const scope: *const Scope = @ptrCast(@alignCast(ctx.?));
    assert(scope.id_extra > 0 and scope.id_extra <= scopes.len);
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{
        .expand = .both,
        .background = false,
        .id_extra = scope.id_extra,
    });
    defer box.deinit();
    return scope.draw(null);
}

const Rename = sdk.Command.Params(struct {
    name: sdk.Command.Arg([]const u8, .{
        .description = "The new name of what stands at the caret, in every file of the story.",
    }),
});

fn register_commands(host: *Host, owner: *sdk.Plugin) !void {
    const commands = [_]sdk.Command{
        .{ .id = "kreate.showProblems", .title = "Show Problems", .run = show_problems },
        .{ .id = "kreate.nextProblem", .title = "Next Problem", .run = next_problem },
        .{ .id = "kreate.previousProblem", .title = "Previous Problem", .run = previous_problem },
        .{ .id = "kreate.showOutline", .title = "Show Outline", .run = show_outline },
        .{ .id = "kreate.showEvents", .title = "Show Events", .run = show_events },
        .{ .id = "kreate.showVariables", .title = "Show Variables", .run = show_variables },
        .{ .id = "kreate.showTests", .title = "Show Tests", .run = show_tests },
        .{ .id = "kreate.runTests", .title = "Run the Story's Tests", .run = run_tests },
        .{ .id = "kreate.showWordCount", .title = "Show Word Count", .run = show_numbers },
        .{ .id = "kreate.goToAnything", .title = "Go to Anything…", .run = go_to_anything },
        .{
            .id = "kreate.references",
            .title = "Find References",
            .run = find_references,
            .isEnabled = is_in_story,
        },
        .{
            .id = "kreate.rename",
            .title = "Rename…",
            .params = Rename.params,
            .runWith = Rename.bind(rename),
            .isEnabled = is_in_story,
        },
        .{ .id = "kreate.back", .title = "Back", .run = step_back, .isEnabled = has_back },
        .{
            .id = "kreate.forward",
            .title = "Forward",
            .run = step_forward,
            .isEnabled = has_forward,
        },
    };
    const command_icons = [commands.len][]const u8{
        lucide.@"triangle-alert",
        lucide.@"chevron-down",
        lucide.@"chevron-up",
        lucide.@"list-tree",
        lucide.zap,
        lucide.variable,
        lucide.@"flask-conical",
        lucide.@"list-checks",
        lucide.@"chart-column",
        lucide.search,
        lucide.link,
        lucide.pencil,
        lucide.@"arrow-left",
        lucide.@"arrow-right",
    };
    for (commands, command_icons) |command, icon| {
        var registered = command;
        registered.owner = owner;
        registered.icon = icon;
        try host.registerCommand(registered);
    }
}

fn show_problems(_: *anyopaque) anyerror!void {
    _ = sdk.host().revealSurface(problems_id);
}

fn show_outline(_: *anyopaque) anyerror!void {
    _ = sdk.host().revealSurface(outline_id);
}

fn show_events(_: *anyopaque) anyerror!void {
    _ = sdk.host().revealSurface(story_events.surface_id);
}

fn show_variables(_: *anyopaque) anyerror!void {
    _ = sdk.host().revealSurface(variables.surface_id);
}

fn show_tests(_: *anyopaque) anyerror!void {
    _ = sdk.host().revealSurface(story_tests.surface_id);
}

fn show_numbers(_: *anyopaque) anyerror!void {
    _ = sdk.host().revealSurface(story_numbers.surface_id);
}

fn run_tests(state: *anyopaque) anyerror!void {
    story_tests.run_all();
    try show_tests(state);
}

fn next_problem(_: *anyopaque) anyerror!void {
    problems.go(.next);
}

fn previous_problem(_: *anyopaque) anyerror!void {
    problems.go(.previous);
}

fn go_to_anything(_: *anyopaque) anyerror!void {
    search.show();
}

fn find_references(_: *anyopaque) anyerror!void {
    references.find();
}

fn rename(_: *anyopaque, args: Rename.Args, call: *sdk.Command.Call) anyerror!void {
    const name = std.mem.trim(u8, args.name, " \t");
    if (name.len == 0) return call.fail("a name has letters", .{});
    const here = editor.caret(call.arena) orelse return call.fail("no text is open", .{});
    try changes.rename(&here, name, call);
}

fn step_back(_: *anyopaque) anyerror!void {
    travel.go_back();
}

fn step_forward(_: *anyopaque) anyerror!void {
    travel.go_forward();
}

fn has_back(_: *anyopaque) bool {
    return travel.can_go_back();
}

fn has_forward(_: *anyopaque) bool {
    return travel.can_go_forward();
}

/// Whether the file that the person sees is one of a story's.
fn is_in_story(_: *anyopaque) bool {
    const document = sdk.host().activeDoc() orelse return false;
    return language.serves(document.owner.documentPath(document));
}

/// In the menu of the text, for the word at the caret.
fn draw_menu(_: ?*anyopaque) anyerror!void {
    const host = sdk.host();
    if (player_commands.is_at_test(undefined)) {
        const command = player_commands.play_to_here_id;
        if (host.drawMenuItem("Play to Here", command)) try host.runCommand(command);
        return;
    }
    const rows = [_][2][]const u8{
        .{ "Find References", "kreate.references" },
        .{ "Rename…", "kreate.rename" },
        .{ "Play from Here", player_commands.play_here_id },
    };
    if (!is_in_story(undefined)) return;
    for (rows) |row| {
        const title, const command = row;
        const is_play = std.mem.eql(u8, command, player_commands.play_here_id);
        if (is_play and !player_commands.is_at_script(undefined)) continue;
        if (host.drawMenuItem(title, command)) try host.runCommand(command);
    }
}

/// How many errors a file has, at the end of its row in the file tree.
fn draw_mark(_: ?*anyopaque, path: []const u8, number: usize) void {
    const count = problems.failures_in(path);
    if (count == 0) return;
    dvui.label(@src(), "{d}", .{count}, .{
        .id_extra = number,
        .gravity_x = 1,
        .gravity_y = 0.5,
        .padding = .{ .x = 4, .w = 4 },
        .color_text = .{ .color = list_view.color_of(.failure) },
    });
}

/// At the top of each frame: what the service has found since the last one.
pub fn begin_frame(_: *anyopaque) void {
    // The tour starts the service for its lessons.
    tutorial.follow();
    if (!language.is_running()) return;
    problems.receive();
    outline.receive();
    references.receive();
    search.receive();
    changes.receive();
    own_snippets.receive();
    building.receive();
    player.receive();
    watched.follow();
    story_tests.receive();
    story_numbers.receive();
}

/// The settings were changed in fizzy's own pane or its file, which fizzy has read by now.
pub fn settings_changed(_: *anyopaque, _: []const u8) void {
    problems.show_again();
    watched.settings_changed();
}

/// Ctrl+. as in Inky, or Cmd+. on a Mac. fizzy's list of keys can't take a plugin's.
pub fn tick_keys(state: *anyopaque) anyerror!void {
    if (!language.is_running() or !settings.has_next_problem_key()) return;
    const is_mac = core.platform.isMacOS();
    const wanted: dvui.enums.Keybind = .{
        .key = .period,
        .control = !is_mac,
        .command = is_mac,
        .shift = false,
        .alt = false,
    };
    for (dvui.events()) |*event| {
        if (event.handled or event.evt != .key) continue;
        const key = &event.evt.key;
        if (key.action != .down or !key.matchKeyBind(wanted)) continue;
        if (!is_in_story(state)) return;
        event.handled = true;
        problems.go(.next);
    }
}
