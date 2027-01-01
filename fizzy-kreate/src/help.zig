//! Opens kreate's pages in the writer's browser: the spec at what stands at the caret
//! (help_topics.zig), its writer's guide, and how a game talks to a story.

const std = @import("std");
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const sdk = @import("fizzy_sdk");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const help_topics = @import("help_topics.zig");
const language = @import("language.zig");
const player_view = @import("player_view.zig");

const pages = "https://github.com/KreaturaArt/kreate/blob/main/";
const spec = pages ++ "design/spec.md";
const concepts = pages ++ "docs/concepts.md";

pub const here_id = "kreate.help";
pub const guide_id = "kreate.showGuide";
pub const concepts_id = "kreate.showConcepts";

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    const commands = [_]sdk.Command{
        .{
            .id = here_id,
            .title = "Help for What Stands Here",
            .icon = lucide.@"circle-help",
            .run = show_here,
            .isEnabled = is_in_story,
        },
        .{
            .id = guide_id,
            .title = "Help: the Writer's Guide",
            .icon = lucide.@"book-open",
            .run = show_guide,
        },
        .{
            .id = concepts_id,
            .title = "Help: How a Game Talks to a Story",
            .icon = lucide.@"book-open-text",
            .run = show_concepts,
        },
    };
    for (commands) |command| {
        var registered = command;
        registered.owner = owner;
        try host.registerCommand(registered);
    }
}

fn is_in_story(_: *anyopaque) bool {
    return topic() != null;
}

/// The heading for the caret's place in the file that the person sees, if that is a story's.
fn topic() ?[]const u8 {
    const host = sdk.host();
    const document = host.activeDoc() orelse return null;
    const path = document.owner.documentPath(document);
    const extension = std.fs.path.extension(path);
    if (language.is_story_test(extension)) return help_topics.story_tests;
    if (!language.serves(path)) return null;
    if (!player_view.is_script(extension)) return topic_of_data(path);
    const here = editor.caret(host.arena()) orelse return help_topics.guide;
    const text = editor.text_of(here.path, host.arena()) orelse return help_topics.guide;
    const offset = editor.offset_of(text, here.line, here.column);
    return help_topics.topic_in_script(text, offset);
}

fn topic_of_data(path: []const u8) []const u8 {
    const stem = std.fs.path.stem(path);
    for ([_][]const u8{ "story", "cast", "tags", "lines" }) |tool| {
        if (std.mem.eql(u8, stem, tool)) return help_topics.tool_files;
    }
    return help_topics.data_files;
}

fn show_here(_: *anyopaque) anyerror!void {
    show(spec, topic() orelse return);
}

fn show_guide(_: *anyopaque) anyerror!void {
    show(spec, help_topics.guide);
}

fn show_concepts(_: *anyopaque) anyerror!void {
    show(concepts, "");
}

fn show(page: []const u8, anchor: []const u8) void {
    const mark = if (anchor.len > 0) "#" else "";
    const url = std.fmt.allocPrint(sdk.host().arena(), "{s}{s}{s}", .{ page, mark, anchor }) catch
        return changes.tell("There is no memory for it.");
    if (!dvui.openURL(.{ .url = url })) changes.tell("The browser can't be opened.");
}
