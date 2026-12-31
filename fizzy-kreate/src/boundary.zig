//! What the plugin and its service hand each other. The service is compiled by itself, with
//! every check on (build.zig), so only C's calls and layouts go between the two. The plugin
//! calls the service on fizzy's own thread, one call at a time.

const std = @import("std");
const assert = std.debug.assert;

pub const Bytes = extern struct {
    first: [*]const u8,
    len: u64,

    pub const empty: Bytes = .of("");

    pub fn of(bytes: []const u8) Bytes {
        return .{ .first = bytes.ptr, .len = bytes.len };
    }

    pub fn slice(bytes: Bytes) []const u8 {
        return bytes.first[0..@intCast(bytes.len)];
    }
};

/// What the service calls in the plugin. Each may come from a thread of the service's.
pub const Host = extern struct {
    /// Has fizzy draw a frame, in which it asks again.
    wake: *const fn () callconv(.c) void,
    /// Takes a line for fizzy's log.
    log: *const fn (line: Bytes) callconv(.c) void,
    /// Ends fizzy, with its own report of the crash.
    panic: *const fn (message: Bytes, address: u64) callconv(.c) noreturn,
};

/// A place in an open file, whose text is `text` right now.
pub const Place = extern struct {
    path: Bytes,
    text: Bytes,
    offset: u64,
};

pub const State = enum(u8) {
    /// Not known yet: `Host.wake` is called once it is.
    pending,
    /// There is nothing to say.
    nothing,
    found,
};

/// Where a definition is: its byte column in its line, both from 0.
pub const Location = extern struct {
    path: Bytes = .empty,
    line: u32 = 0,
    column: u32 = 0,
};

/// What a completion inserts, by which fizzy chooses its icon.
pub const ItemKind = enum(u8) { function, variable, field, type, folder, keyword, value, other };

/// One thing that may stand at a place, instead of the text's bytes from `start` to `end`.
pub const Item = extern struct {
    label: Bytes,
    detail: Bytes,
    /// What it means, in Markdown.
    documentation: Bytes,
    start: u32,
    end: u32,
    kind: ItemKind,
};

pub const Items = extern struct {
    first: [*]const Item,
    len: u64,

    pub const empty: Items = .{ .first = &.{}, .len = 0 };

    pub fn slice(items: Items) []const Item {
        return items.first[0..@intCast(items.len)];
    }
};

/// More than anyone scrolls through; what is typed next finds the others.
pub const items_max: u32 = 64;

/// The service's functions, as its root has them. What they give holds until the next call.
pub const calls = struct {
    /// Before any other. False without the memory for it.
    pub extern fn kreate_service_start(host: *const Host) callconv(.c) bool;
    /// Waits until the service's thread did what it is at.
    pub extern fn kreate_service_stop() callconv(.c) void;
    /// Says what the text of a file is that is open or was changed.
    pub extern fn kreate_service_put(path: Bytes, text: Bytes) callconv(.c) void;
    pub extern fn kreate_service_close(path: Bytes) callconv(.c) void;
    /// Says that something changed on the disk at `path`.
    pub extern fn kreate_service_news(path: Bytes) callconv(.c) void;
    /// Says that anything may have changed on the disk.
    pub extern fn kreate_service_news_everywhere() callconv(.c) void;
    /// Gives back what the open stories take, as their folder was closed.
    pub extern fn kreate_service_leave() callconv(.c) void;
    pub extern fn kreate_service_hover(place: *const Place, text: *Bytes) callconv(.c) State;
    pub extern fn kreate_service_complete(place: *const Place, items: *Items) callconv(.c) State;
    /// Waits for the answer, for a moment.
    pub extern fn kreate_service_define(
        place: *const Place,
        location: *Location,
    ) callconv(.c) State;
    /// The text of `place` laid out. Waits for it, for a moment.
    pub extern fn kreate_service_format(place: *const Place, text: *Bytes) callconv(.c) State;
};

comptime {
    // Both sides have it from this file, but each with a compiler run of its own.
    assert(@sizeOf(Bytes) == 16);
    assert(@sizeOf(Place) == 40);
    assert(@sizeOf(Location) == 24);
    assert(@sizeOf(Item) == 64);
}
