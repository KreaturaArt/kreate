//! Writes the story's bundle for a game to load, as `kreate build` does (spec §11.6.9). The
//! service builds it (service/builder.zig) while fizzy goes on.

const std = @import("std");
const assert = std.debug.assert;
const lucide = @import("icons").tvg.lucide;
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const changes = @import("changes.zig");
const editor = @import("editor.zig");
const language = @import("language.zig");

const calls = boundary.calls;

pub const build_id = "kreate.buildStory";
pub const strict_id = "kreate.buildStoryStrictly";

/// The call that waits for the story.
var ticket: ?u32 = null;

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    try host.registerCommand(.{
        .id = build_id,
        .title = "Build Story",
        .icon = lucide.package,
        .owner = owner,
        .runWith = build_loosely,
        .isEnabled = has_story,
    });
    try host.registerCommand(.{
        .id = strict_id,
        .title = "Build Story for a Release",
        .icon = lucide.@"package-check",
        .owner = owner,
        .runWith = build_strictly,
        .isEnabled = has_story,
    });
}

/// Whether the file that the person sees is one of a story's.
fn has_story(_: *anyopaque) bool {
    const document = sdk.host().activeDoc() orelse return false;
    return language.is_running() and language.serves(document.owner.documentPath(document));
}

fn build_loosely(_: *anyopaque, call: *sdk.Command.Call) anyerror!void {
    try build(call, "");
}

fn build_strictly(_: *anyopaque, call: *sdk.Command.Call) anyerror!void {
    try build(call, "strict");
}

fn build(call: *sdk.Command.Call, words: []const u8) !void {
    const host = sdk.host();
    const document = host.activeDoc() orelse return call.fail("no file is open", .{});
    const path = document.owner.documentPath(document);
    const text = editor.text_of(path, call.arena) orelse
        return call.fail("the file isn't open", .{});
    if (ticket) |before| host.finishCall(before, .{ .failed = "another build was asked for" });
    ticket = call.later();
    const place: boundary.Place = .{ .path = .of(path), .text = .of(text), .offset = 0 };
    calls.kreate_service_send(.build, &place, .of(words));
}

pub fn receive() void {
    var found: boundary.Found = .empty;
    if (calls.kreate_service_receive(.build, &found) != .found) return;
    const host = sdk.host();
    const message = std.mem.trimEnd(u8, found.message.slice(), "\n");
    assert(message.len > 0);
    var lines = std.mem.splitScalar(u8, message, '\n');
    const first = lines.first();
    const more_count = std.mem.countScalar(u8, message, '\n');
    const said = if (more_count == 0) first else std.fmt.allocPrint(
        host.arena(),
        "{s} ({d} more in Output)",
        .{ first, more_count },
    ) catch first;
    changes.tell(said);
    while (lines.next()) |line| host.logLine(.info, "kreate", line);
    const waiting = ticket orelse return;
    ticket = null;
    host.finishCall(waiting, if (found.rows.len > 0)
        .{ .ok = null }
    else
        .{ .failed = message });
}
