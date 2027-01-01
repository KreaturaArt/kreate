//! What a writer begins with (spec §11.6.9): a new story, a script of one that is open, and the
//! schemas of its tool files. The service writes them (service/maker.zig), and what it wrote is
//! opened.

const std = @import("std");
const lucide = @import("icons").tvg.lucide;
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const changes = @import("changes.zig");
const language = @import("language.zig");
const travel = @import("travel.zig");

const Bytes = boundary.Bytes;
const calls = boundary.calls;

pub const story_id = "kreate.newStory";
pub const script_id = "kreate.newScript";
pub const schemas_id = "kreate.addSchemas";

const Story = sdk.Command.Params(struct {
    name: sdk.Command.Arg([]const u8, .{
        .description = "The name of the story's folder. It is made in the open folder, or in " ++
            "one that you choose.",
    }),
});

const Script = sdk.Command.Params(struct {
    name: sdk.Command.Arg([]const u8, .{
        .description = "The name of the script and of its first area, such as pier. It may " ++
            "begin with folders of the story: harbour/pier.",
    }),
});

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    try host.registerCommand(.{
        .id = story_id,
        .title = "New Story…",
        .icon = lucide.@"book-plus",
        .owner = owner,
        .params = Story.params,
        .runWith = Story.bind(make_story),
    });
    try host.registerCommand(.{
        .id = script_id,
        .title = "New Script…",
        .icon = lucide.@"file-plus",
        .owner = owner,
        .params = Script.params,
        .runWith = Script.bind(make_script),
        .isEnabled = has_place,
    });
    try host.registerCommand(.{
        .id = schemas_id,
        .title = "Add the Tool Files' Schemas",
        .icon = lucide.@"file-cog",
        .owner = owner,
        .run = add_schemas,
        .isEnabled = has_place,
    });
    // In the File menu and on the home page too.
    try host.registerOpenAction(.{
        .id = story_id,
        .owner = owner,
        .title = "New kreate Story…",
        .command = story_id,
    });
}

/// The name of the story that waits for the writer to choose its folder.
var chosen_name: [256]u8 = undefined;
var chosen_name_len: u32 = 0;

fn make_story(_: *anyopaque, args: Story.Args, call: *sdk.Command.Call) anyerror!void {
    const name = std.mem.trim(u8, args.name, " \t");
    const host = sdk.host();
    if (host.folder()) |folder| {
        var said: Bytes = .empty;
        if (!make(.story, folder, name, &said)) return call.fail("{s}", .{said.slice()});
        return;
    }
    if (name.len == 0 or name.len > chosen_name.len) return call.fail("a story has a name", .{});
    @memcpy(chosen_name[0..name.len], name);
    chosen_name_len = @intCast(name.len);
    host.showOpenFolderDialog(make_story_in, null);
}

/// The writer chose the folder for the new story, which fizzy then opens.
fn make_story_in(paths: ?[][:0]const u8) void {
    const chosen = paths orelse return;
    if (chosen.len == 0) return;
    const host = sdk.host();
    var said: Bytes = .empty;
    const name = chosen_name[0..chosen_name_len];
    if (!calls.kreate_service_make(.story, .of(chosen[0]), .of(name), &said)) {
        return changes.tell(said.slice());
    }
    const folder = std.fs.path.dirname(said.slice()).?;
    // fizzy says itself why it can't.
    host.setProjectFolder(folder) catch return;
    open(said.slice());
}

fn make_script(_: *anyopaque, args: Script.Args, call: *sdk.Command.Call) anyerror!void {
    const near = place() orelse return call.fail("no story is open", .{});
    const name = std.mem.trim(u8, args.name, " \t");
    var said: Bytes = .empty;
    if (!make(.script, near, name, &said)) return call.fail("{s}", .{said.slice()});
}

fn make(making: boundary.Making, near: []const u8, name: []const u8, said: *Bytes) bool {
    if (!calls.kreate_service_make(making, .of(near), .of(name), said)) return false;
    open(said.slice());
    return true;
}

fn open(path: []const u8) void {
    calls.kreate_service_news(.of(path));
    // The list of jumps keeps a path for longer than the service does.
    travel.go_to(&.{ .path = path, .line = 0, .column = 0 });
}

fn add_schemas(_: *anyopaque) anyerror!void {
    const near = place() orelse return;
    var said: Bytes = .empty;
    _ = calls.kreate_service_make(.schemas, .of(near), .empty, &said);
    changes.tell(said.slice());
}

/// The file that the person sees, if it is a story's, or else the open folder.
fn place() ?[]const u8 {
    const host = sdk.host();
    if (host.activeDoc()) |document| {
        const path = document.owner.documentPath(document);
        if (language.serves(path) or language.can_play(path)) return path;
    }
    return host.folder();
}

fn has_place(_: *anyopaque) bool {
    return place() != null;
}
