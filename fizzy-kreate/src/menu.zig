//! The menu *Kreate* beside fizzy's own (spec §11.6.9): what a writer begins with, pieces of
//! script for one who doesn't know the words yet, and help. Each row is a command, which a
//! person's own keys and a script can call too. macOS draws its menus itself, from the same rows.

const std = @import("std");
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const core = @import("core");
const sdk = @import("fizzy_sdk");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const help = @import("help.zig");
const language = @import("language.zig");
const new_files = @import("new_files.zig");
const player_commands = @import("player_commands.zig");
const snippets = @import("snippets.zig");

const Snippet = snippets.Snippet;
const widgets = core.widgets;

const id = "kreate.menu";
const title = "Kreate";

/// A row of the menu, or a line between two groups where it has no command.
const Row = struct {
    title: []const u8 = "",
    command: [:0]const u8 = "",
};

const rows = rows: {
    var inserting: [snippets.all.len]Row = undefined;
    for (&inserting, snippets.all) |*row, snippet| {
        row.* = .{ .title = "Insert " ++ snippet.title, .command = command_of(snippet) };
    }
    const making = [_]Row{
        .{ .title = "New Story…", .command = new_files.story_id },
        .{ .title = "New Script…", .command = new_files.script_id },
        .{ .title = "Add the Tool Files' Schemas", .command = new_files.schemas_id },
        .{},
    };
    const helping = [_]Row{
        .{},
        .{ .title = "Help for What Stands Here", .command = help.here_id },
        .{ .title = "The Writer's Guide", .command = help.guide_id },
        .{ .title = "How a Game Talks to a Story", .command = help.concepts_id },
    };
    break :rows making ++ inserting ++ helping;
};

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
    for (&rows) |*row| {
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
    const place = draw_title() orelse return;
    var popup = widgets.floatingMenu(
        @src(),
        .{ .from = place, .frost = widgets.menuFrost() },
        widgets.menuSurfaceOptions(),
    );
    defer popup.deinit();
    const host = sdk.host();
    for (&rows, 0..) |*row, number| {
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
    const arena = sdk.host().arena();
    const here = editor.caret(arena) orelse return;
    const text = editor.text_of(here.path, arena) orelse return;
    const offset = editor.offset_of(text, here.line, here.column);
    const found = snippets.insertion(arena, text, offset, snippet.text) catch
        return changes.tell("There is no memory for it.");
    const place = editor.place_of(here.path, text, found.offset);
    if (!editor.insert(&place, found.text, arena)) changes.tell("The text can't be changed.");
}
