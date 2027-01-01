//! The player's commands, for fizzy's list of them, a person's own keys, and a script.

const std = @import("std");
const lucide = @import("icons").tvg.lucide;
const sdk = @import("fizzy_sdk");
const editor = @import("editor.zig");
const language = @import("language.zig");
const player = @import("player.zig");
const player_view = @import("player_view.zig");

const Pick = sdk.Command.Params(struct {
    number: sdk.Command.Arg(u32, .{
        .description = "The number of the option in the menu that waits, from 1.",
    }),
});

const Line = sdk.Command.Params(struct {
    line: sdk.Command.Arg([]const u8, .{
        .description = "A command of `kreate play`, such as: send talk(harbour.mara), " ++
            "start PATH, set PATH = VALUE, seed N, resume.",
    }),
});

pub const play_here_id = "kreate.playHere";

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    const commands = [_]sdk.Command{
        .{
            .id = "kreate.playFromStart",
            .title = "Play from the Start",
            .icon = lucide.@"rotate-ccw",
            .run = restart,
        },
        .{
            .id = play_here_id,
            .title = "Play from Here",
            .icon = lucide.play,
            .run = play_here,
            .isEnabled = is_at_script,
        },
        .{
            .id = "kreate.playBack",
            .title = "Play: Back One Turn",
            .icon = lucide.@"undo-2",
            .run = go_back,
            .isEnabled = can_go_back,
        },
        .{
            .id = "kreate.playPick",
            .title = "Play: Pick an Option…",
            .icon = lucide.@"list-ordered",
            .params = Pick.params,
            .runWith = Pick.bind(pick),
        },
        .{
            .id = "kreate.playCommand",
            .title = "Play: Do a Command…",
            .icon = lucide.terminal,
            .params = Line.params,
            .runWith = Line.bind(type_line),
        },
        .{
            .id = "kreate.playCopy",
            .title = "Play: Copy the Text",
            .icon = lucide.copy,
            .run = copy_text,
        },
    };
    for (commands) |command| {
        var registered = command;
        registered.owner = owner;
        registered.isEnabled = command.isEnabled orelse has_story;
        try host.registerCommand(registered);
    }
}

/// Whether the file that the person sees is a script.
pub fn is_at_script(_: *anyopaque) bool {
    const document = sdk.host().activeDoc() orelse return false;
    const path = document.owner.documentPath(document);
    return language.is_running() and language.serves(path) and
        player_view.is_script(std.fs.path.extension(path));
}

/// Plays what the caret is in: an area, or an answer line's event.
fn play_here(_: *anyopaque) anyerror!void {
    const here = editor.caret(sdk.host().arena()) orelse return;
    player.begin_at(here.path, here.line);
}

fn has_story(_: *anyopaque) bool {
    return player.has_story();
}

fn can_go_back(_: *anyopaque) bool {
    return player.can_go_back();
}

fn restart(_: *anyopaque) anyerror!void {
    player.restart();
}

fn go_back(_: *anyopaque) anyerror!void {
    player.go_back();
}

fn copy_text(_: *anyopaque) anyerror!void {
    player.copy_text();
}

fn pick(_: *anyopaque, args: Pick.Args, call: *sdk.Command.Call) anyerror!void {
    if (!player.pick(args.number)) return call.fail("no option has that number", .{});
}

fn type_line(_: *anyopaque, args: Line.Args, call: *sdk.Command.Call) anyerror!void {
    const line = std.mem.trim(u8, args.line, " \t");
    if (std.mem.indexOfScalar(u8, line, '\n') != null) return call.fail("one line at a time", .{});
    player.type_line(line);
}
