//! watcher_events.zig for a system that nightwatch doesn't know, such as WASI: there are no
//! file events, so the watcher looks by time, and when it is told to (`Watcher.notice`).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

pub const Events = struct {
    /// As for a folder that the system can't watch.
    pub fn create(
        _: Allocator,
        _: std.Io,
        _: std.Io.Dir,
        path: []const u8,
        _: @import("watcher.zig").Extras,
    ) Allocator.Error!?*Events {
        assert(path.len > 0);
        return null;
    }

    pub fn destroy(_: *Events) void {
        unreachable;
    }

    pub fn take(_: *Events) bool {
        unreachable;
    }
};

test "there are none" {
    const none = try Events.create(std.testing.allocator, std.testing.io, .cwd(), ".", .{});
    try std.testing.expectEqual(null, none);
}
