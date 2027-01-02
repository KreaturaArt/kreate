//! The menu *Kreate* beside fizzy's own (spec §11.6.9): what a writer begins with, pieces of
//! script for one who doesn't know the words yet, and help. Each row is a command, which a
//! person's own keys and a script can call too. macOS draws its menus itself, from the same rows.

const std = @import("std");
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const core = @import("core");
const sdk = @import("fizzy_sdk");
const building = @import("building.zig");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const help = @import("help.zig");
const language = @import("language.zig");
const new_files = @import("new_files.zig");
const own_snippets = @import("own_snippets.zig");
const player_commands = @import("player_commands.zig");
const snippets = @import("snippets.zig");
const tutorial = @import("tutorial.zig");

const Snippet = snippets.Snippet;
const widgets = core.widgets;

const id = "kreate.menu";
const title = "Kreate";

/// A row of the menu, or a line between two groups where it has no command.
const Row = struct {
    title: []const u8 = "",
    command: [:0]const u8 = "",
};

/// The rows above the story's own snippets, which only the open file's story says.
const first_rows = rows: {
    var inserting: [snippets.all.len]Row = undefined;
    for (&inserting, snippets.all) |*row, snippet| {
        row.* = .{ .title = "Insert " ++ snippet.title, .command = command_of(snippet) };
    }
    const making = [_]Row{
        .{ .title = "New Story…", .command = new_files.story_id },
        .{ .title = "New Script…", .command = new_files.script_id },
        .{ .title = "Add the Tool Files' Schemas", .command = new_files.schemas_id },
        .{},
        .{ .title = "Build Story", .command = building.build_id },
        .{ .title = "Build Story for a Release", .command = building.strict_id },
        .{},
    };
    break :rows making ++ inserting;
};

const last_rows = [_]Row{
    .{},
    .{ .title = "Tutorial", .command = tutorial.show_id },
    .{ .title = "Help for What Stands Here", .command = help.here_id },
    .{ .title = "The Writer's Guide", .command = help.guide_id },
    .{ .title = "How a Game Talks to a Story", .command = help.concepts_id },
};

/// macOS asks for them once, so the story's own snippets are a row that asks which.
const native_rows = first_rows ++ [_]Row{
    .{ .title = own_snippets.insert_title, .command = own_snippets.insert_id },
} ++ last_rows;

/// Whether the menu was open in the last frame.
var was_open = false;

fn command_of(comptime snippet: Snippet) [:0]const u8 {
    return "kreate.insert." ++ snippet.name;
}

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    inline for (snippets.all) |snippet| {
        const Inserting = struct {
            fn run(_: *anyopaque) anyerror!void {
                insert(&snippet);
            }

            fn is_enabled(_: *anyopaque) bool {
                return can_insert(snippet.home);
            }
        };
        try host.registerCommand(.{
            .id = command_of(snippet),
            .title = "Insert: " ++ snippet.title,
            .icon = lucide.@"text-cursor-input",
            .owner = owner,
            .run = Inserting.run,
            .isEnabled = Inserting.is_enabled,
        });
    }
    try host.registerMenu(.{ .id = id, .owner = owner, .title = title, .draw = draw });
    for (&native_rows) |*row| {
        if (row.command.len == 0) continue;
        try host.registerNativeMenuItem(.{
            .id = row.command,
            .owner = owner,
            .parent_menu_id = id,
            .title = row.title,
            .command = row.command,
            .ctx = @constCast(row),
            .run = run_native,
        });
    }
}

fn run_native(context: ?*anyopaque) anyerror!void {
    const row: *const Row = @ptrCast(@alignCast(context.?));
    const host = sdk.host();
    if (host.commandEnabled(row.command)) try host.runCommand(row.command);
}

/// The title in fizzy's bar, and the rows once it is open. fizzy's library and the plugin's each
/// know only the menus of their own, so the plugin has one around its title, and draws its rows
/// itself, as `Host.drawMenuItem` would.
fn draw(_: ?*anyopaque) anyerror!void {
    var bar = widgets.menu(@src(), .horizontal, .{});
    defer bar.deinit();
    const place = draw_title() orelse {
        was_open = false;
        return;
    };
    if (!was_open) own_snippets.fetch();
    was_open = true;
    var popup = widgets.floatingMenu(
        @src(),
        .{ .from = place, .frost = widgets.menuFrost() },
        widgets.menuSurfaceOptions(),
    );
    defer popup.deinit();
    try draw_rows(popup, &first_rows, 0);
    own_snippets.draw_rows(popup);
    try draw_rows(popup, &last_rows, first_rows.len);
}

/// Each row has a number of its own, from `first_number` on.
fn draw_rows(
    popup: *widgets.FloatingMenuWidget,
    rows: []const Row,
    first_number: usize,
) !void {
    const host = sdk.host();
    for (rows, first_number..) |*row, number| {
        if (row.command.len == 0) {
            _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = number });
            continue;
        }
        const command = host.command(row.command);
        const picked = widgets.menuRow(@src(), row.title, .{
            .icon = if (command) |known| known.icon else null,
            .enabled = host.commandEnabled(row.command),
            .id_extra = number,
            .command = row.command,
        });
        if (picked == null) continue;
        popup.close();
        try host.runCommand(row.command);
    }
}

/// Where the rows are to be, if they are to be seen.
fn draw_title() ?dvui.Rect.Natural {
    const options: dvui.Options = .{
        .expand = .horizontal,
        .color_text = .{ .color = dvui.themeGet().color(.control, .text) },
    };
    var item = widgets.menuItem(@src(), .{ .submenu = true }, widgets.menuRowOptions(options));
    defer item.deinit();
    const bare: dvui.Options = .{ .margin = .all(0), .padding = .all(0) };
    dvui.labelNoFmt(@src(), title, .{}, options.override(bare));
    return item.activeRect();
}

/// Whether the file that the person sees is one where a snippet of that home belongs.
fn can_insert(home: snippets.Home) bool {
    if (home != .schema) return player_commands.is_at_script(undefined);
    const document = sdk.host().activeDoc() orelse return false;
    const path = document.owner.documentPath(document);
    return language.serves(path) and std.mem.endsWith(u8, path, ".ziggy-schema");
}

fn insert(snippet: *const Snippet) void {
    const failure = editor.insert_snippet(snippet.text, sdk.host().arena());
    if (failure) |reason| changes.tell(reason);
}
