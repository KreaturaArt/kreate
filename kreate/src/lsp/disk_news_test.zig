//! Which files the editor's news of the disk has looked at (disk_news.zig).

const std = @import("std");
const testing = std.testing;
const limits = @import("limits.zig");
const Session = @import("test_session.zig").Session;

/// Sends that the files `uris` changed.
fn tell(session: *Session, arena: std.mem.Allocator, uris: []const []const u8) !void {
    const Change = struct { uri: []const u8, type: u32 = 2 };
    const changes = try arena.alloc(Change, uris.len);
    for (changes, uris) |*change, uri| change.* = .{ .uri = uri };
    try session.receive(try std.json.Stringify.valueAlloc(arena, .{
        .jsonrpc = "2.0",
        .method = "workspace/didChangeWatchedFiles",
        .params = .{ .changes = changes },
    }, .{}));
}

test "news of a story's file has the story looked at, and so has more than can be told" {
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    const uri = try session.open_sample(arena, "stair");
    const watcher = &session.server.stories.stories[0].watcher.?;
    try testing.expect(!watcher.is_noticed);

    const elsewhere: []const u8 = "file:///nowhere/story.krt";
    const letters: [limits.uri_bytes_max]u8 = @splat('a');
    const long = "file:///" ++ letters;
    try tell(&session, arena, &.{ elsewhere, long, "untitled:1" });
    try testing.expect(!watcher.is_noticed);
    try tell(&session, arena, &.{ elsewhere, uri });
    try testing.expect(watcher.is_noticed);
    try session.wait(200);
    try testing.expect(!watcher.is_noticed);

    const many = try arena.alloc([]const u8, limits.watched_files_max + 1);
    @memset(many, elsewhere);
    try tell(&session, arena, many[1..]);
    try testing.expect(!watcher.is_noticed);
    try tell(&session, arena, many);
    try testing.expect(watcher.is_noticed);
}
