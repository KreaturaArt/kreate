//! The snippets of the writer's own story (spec §3.7.5), from its `snippets.ziggy`: rows of the
//! menu *Kreate* (menu.zig), and a command that inserts one by its title. The service reads them
//! when they are asked for.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const core = @import("core");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const player_commands = @import("player_commands.zig");

const Allocator = std.mem.Allocator;
const Snippet = boundary.Snippet;
const calls = boundary.calls;
const widgets = core.widgets;

pub const insert_id = "kreate.insertSnippet";
pub const insert_title = "Insert One of the Story's Snippets…";

const Named = sdk.Command.Params(struct {
    name: sdk.Command.Arg([]const u8, .{
        .description = "The title of one that the story's snippets.ziggy lists.",
    }),
});

/// Those the service found last, and the hash of the path of the file that they were sent for.
var snippets: []const Snippet = &.{};
var found_for: u64 = 0;
var asked_for: u64 = 0;

/// The call that waits for them, the title it asks for, and who asked.
var ticket: ?u32 = null;
var title_memory: [256]u8 = undefined;
var title_len: u32 = 0;
var asker: ?sdk.Host.Acting = null;

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    try host.registerCommand(.{
        .id = insert_id,
        .title = insert_title,
        .icon = lucide.@"text-cursor-input",
        .owner = owner,
        .params = Named.params,
        .runWith = Named.bind(insert_named),
        .isEnabled = player_commands.is_at_script,
    });
}

/// Has the service read those of the open file's story, as they are right now.
pub fn fetch() void {
    const host = sdk.host();
    const document = host.activeDoc() orelse return;
    const path = document.owner.documentPath(document);
    const text = editor.text_of(path, host.arena()) orelse return;
    const place: boundary.Place = .{ .path = .of(path), .text = .of(text), .offset = 0 };
    calls.kreate_service_send(.snippets, &place, .empty);
    asked_for = boundary.hash_of(path);
}

pub fn receive() void {
    var found: boundary.Found = .empty;
    if (calls.kreate_service_receive(.snippets, &found) != .found) return;
    snippets = found.snippets.slice();
    found_for = asked_for;
    const waiting = ticket orelse return;
    ticket = null;
    const host = sdk.host();
    const outer = if (asker) |acting| host.actAgain(acting) else null;
    defer if (outer) |acting| host.endAct(acting);
    const title = title_memory[0..title_len];
    const failure = if (find(snippets, title)) |snippet|
        editor.insert_snippet(snippet.text.slice(), host.arena())
    else
        why_none(host.arena(), snippets, title);
    const reason = failure orelse return host.finishCall(waiting, .{ .ok = null });
    changes.tell(reason);
    host.finishCall(waiting, .{ .failed = reason });
}

fn insert_named(_: *anyopaque, args: Named.Args, call: *sdk.Command.Call) anyerror!void {
    const title = std.mem.trim(u8, args.name, " \t");
    if (title.len == 0) return call.fail("a snippet has a title", .{});
    if (title.len > title_memory.len) return call.fail("no snippet has that title", .{});
    const host = sdk.host();
    if (ticket) |before| host.finishCall(before, .{ .failed = "another one was asked for" });
    @memcpy(title_memory[0..title.len], title);
    title_len = @intCast(title.len);
    ticket = call.later();
    asker = host.acted();
    fetch();
}

/// The first one of this title, whether or not its letters are capitals.
fn find(all: []const Snippet, title: []const u8) ?*const Snippet {
    assert(title.len > 0);
    for (all) |*snippet| {
        if (std.ascii.eqlIgnoreCase(snippet.title.slice(), title)) return snippet;
    }
    return null;
}

/// Why there is none of this title, with those there are.
fn why_none(arena: Allocator, all: []const Snippet, title: []const u8) []const u8 {
    if (all.len == 0) {
        return "The story has no snippets: they stand in snippets.ziggy beside its first script.";
    }
    var said: std.Io.Writer.Allocating = .init(arena);
    write_none(&said.writer, all, title) catch return "The story has no such snippet.";
    return said.written();
}

fn write_none(out: *std.Io.Writer, all: []const Snippet, title: []const u8) !void {
    try out.print("The story has no snippet '{s}', but ", .{title});
    for (all, 0..) |*snippet, number| {
        if (number > 0) try out.writeAll(", ");
        try out.print("'{s}'", .{snippet.title.slice()});
    }
    try out.writeAll(".");
}

/// The rows of the menu, those of a group in a menu of its own. Draws nothing for a story
/// without any.
pub fn draw_rows(popup: *widgets.FloatingMenuWidget) void {
    const document = sdk.host().activeDoc() orelse return;
    const path = document.owner.documentPath(document);
    if (snippets.len == 0 or boundary.hash_of(path) != found_for) return;
    _ = dvui.separator(@src(), .{ .expand = .horizontal });
    for (snippets, 0..) |*snippet, number| {
        if (snippet.group.len == 0) {
            draw_row(popup, snippet, number);
        } else if (is_first_of_group(snippets, number)) draw_group(snippet.group.slice(), number);
    }
}

fn draw_group(group: []const u8, number: usize) void {
    const place = widgets.menuRow(@src(), group, .{
        .icon = lucide.folder,
        .submenu = true,
        .id_extra = number,
    }) orelse return;
    var popup = widgets.floatingMenu(
        @src(),
        .{ .from = place, .frost = widgets.menuFrost() },
        widgets.menuSurfaceOptions().override(.{ .id_extra = number }),
    );
    defer popup.deinit();
    for (snippets[number..], number..) |*snippet, own| {
        if (std.mem.eql(u8, snippet.group.slice(), group)) draw_row(popup, snippet, own);
    }
}

fn draw_row(popup: *widgets.FloatingMenuWidget, snippet: *const Snippet, number: usize) void {
    const picked = widgets.menuRow(@src(), snippet.title.slice(), .{
        .icon = lucide.@"text-cursor-input",
        .enabled = player_commands.is_at_script(undefined),
        .id_extra = number,
    });
    if (picked == null) return;
    popup.close();
    const failure = editor.insert_snippet(snippet.text.slice(), sdk.host().arena());
    if (failure) |reason| changes.tell(reason);
}

fn is_first_of_group(all: []const Snippet, number: usize) bool {
    const group = all[number].group.slice();
    assert(group.len > 0);
    for (all[0..number]) |*before| {
        if (std.mem.eql(u8, before.group.slice(), group)) return false;
    }
    return true;
}

test "one by its title, and each group once" {
    const all = [_]Snippet{
        .{ .title = .of("Greeting"), .group = .of("Talk"), .text = .of("| Hi.") },
        .{ .title = .of("Aside"), .text = .of("| Hm.") },
        .{ .title = .of("Farewell"), .group = .of("Talk"), .text = .of("| Bye.") },
    };
    try std.testing.expectEqual(&all[2], find(&all, "farewell").?);
    try std.testing.expectEqual(null, find(&all, "Fare"));
    try std.testing.expect(is_first_of_group(&all, 0));
    try std.testing.expect(!is_first_of_group(&all, 2));
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    try std.testing.expectEqualStrings(
        "The story has no snippet 'Fare', but 'Greeting', 'Aside', 'Farewell'.",
        why_none(memory.allocator(), &all, "Fare"),
    );
}
