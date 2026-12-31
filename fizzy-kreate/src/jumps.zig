//! Where the person was before each jump, as a browser keeps the pages: *Back* goes to the place
//! before, *Forward* to the one after, and a new jump forgets those after it.

const std = @import("std");
const assert = std.debug.assert;

const places_max = 64;
const path_bytes_max = 4096;

/// A byte column in a line, both from 0, as fizzy counts.
pub const Place = struct { path: []const u8, line: u32, column: u32 };

const Kept = struct {
    path_memory: [path_bytes_max]u8,
    path_len: u32,
    line: u32,
    column: u32,

    fn set(kept: *Kept, place: *const Place) void {
        @memcpy(kept.path_memory[0..place.path.len], place.path);
        kept.path_len = @intCast(place.path.len);
        kept.line = place.line;
        kept.column = place.column;
    }

    fn get(kept: *const Kept) Place {
        return .{
            .path = kept.path_memory[0..kept.path_len],
            .line = kept.line,
            .column = kept.column,
        };
    }
};

pub const Jumps = struct {
    places: [places_max]Kept,
    count: u32,
    /// The place the person is at, once there is one.
    position: u32,

    pub const empty: Jumps = .{ .places = undefined, .count = 0, .position = 0 };

    /// The person goes from `from` to `to`. Of a path that is too long nothing is kept.
    pub fn go(jumps: *Jumps, from: *const Place, to: *const Place) void {
        assert(jumps.count == 0 or jumps.position < jumps.count);
        if (@max(from.path.len, to.path.len) > path_bytes_max) return;
        if (jumps.position == places_max - 1) {
            @memmove(jumps.places[0 .. places_max - 1], jumps.places[1..]);
            jumps.position -= 1;
        }
        jumps.places[jumps.position].set(from);
        jumps.position += 1;
        jumps.places[jumps.position].set(to);
        jumps.count = jumps.position + 1;
    }

    pub fn has_back(jumps: *const Jumps) bool {
        return jumps.position > 0;
    }

    pub fn has_forward(jumps: *const Jumps) bool {
        return jumps.position + 1 < jumps.count;
    }

    /// The place before, for a person who is at `here`, where *Forward* leads again. It holds
    /// until the next call.
    pub fn back(jumps: *Jumps, here: ?*const Place) ?Place {
        if (!jumps.has_back()) return null;
        return jumps.move(here, jumps.position - 1);
    }

    pub fn forward(jumps: *Jumps, here: ?*const Place) ?Place {
        if (!jumps.has_forward()) return null;
        return jumps.move(here, jumps.position + 1);
    }

    fn move(jumps: *Jumps, here: ?*const Place, position: u32) Place {
        assert(position < jumps.count and jumps.position < jumps.count);
        if (here) |place| {
            if (place.path.len <= path_bytes_max) jumps.places[jumps.position].set(place);
        }
        jumps.position = position;
        return jumps.places[position].get();
    }
};

const testing = std.testing;

fn at(line: u32) Place {
    return .{ .path = "a.krt", .line = line, .column = 0 };
}

test "back and forward, from where the person went on to" {
    var jumps: Jumps = .empty;
    try testing.expectEqual(null, jumps.back(&at(0)));
    try testing.expectEqual(null, jumps.forward(null));
    jumps.go(&at(1), &at(10));
    // The person read on to line 12 before the next jump.
    jumps.go(&at(12), &at(20));
    try testing.expectEqual(12, jumps.back(&at(21)).?.line);
    try testing.expectEqual(1, jumps.back(&at(12)).?.line);
    try testing.expectEqual(null, jumps.back(&at(1)));
    try testing.expectEqual(12, jumps.forward(&at(2)).?.line);
    try testing.expectEqual(21, jumps.forward(null).?.line);
    try testing.expect(!jumps.has_forward());

    // A new jump forgets those after it.
    try testing.expectEqual(12, jumps.back(&at(21)).?.line);
    jumps.go(&at(13), &at(30));
    try testing.expect(!jumps.has_forward());
    try testing.expectEqual(13, jumps.back(&at(30)).?.line);
    try testing.expectEqual(2, jumps.back(&at(13)).?.line);
}

test "only the last jumps are kept" {
    var jumps: Jumps = .empty;
    for (0..3 * places_max) |line| jumps.go(&at(@intCast(line)), &at(@intCast(line + 1)));
    var count: u32 = 0;
    var last: u32 = 3 * places_max;
    while (jumps.back(null)) |place| : (count += 1) {
        try testing.expectEqual(last - 1, place.line);
        last = place.line;
    }
    try testing.expectEqual(places_max - 1, count);
}
