//! The name that a misspelled one was meant to be (spec §13.2): of the names that could stand
//! there, the closest, if it is close enough and no other is as close.

const std = @import("std");
const assert = std.debug.assert;

/// A longer word is close to none.
pub const word_bytes_max = 64;
/// How many letters a name may differ in: one that is added, left out or another, or two that
/// changed places. In a short word one is much already.
const distance_max = 2;
const short_bytes_max = 4;
/// What isn't close, however far it is.
const far = distance_max + 1;

/// Looks for the name that `word` was meant to be among those it is offered.
pub const Nearest = struct {
    word: []const u8,
    name: []const u8 = "",
    distance: u32 = far,
    is_tied: bool = false,

    pub fn init(word: []const u8) Nearest {
        return .{ .word = word };
    }

    pub fn offer(nearest: *Nearest, name: []const u8) void {
        assert(nearest.distance <= far);
        // The word itself names something that doesn't fit; the same name may be offered twice.
        if (std.mem.eql(u8, name, nearest.word) or std.mem.eql(u8, name, nearest.name)) return;
        const distance = distance_of(nearest.word, name);
        if (distance == far or distance > nearest.distance) return;
        nearest.is_tied = distance == nearest.distance;
        nearest.name = name;
        nearest.distance = distance;
    }

    /// The closest name offered, unless there are two.
    pub fn found(nearest: *const Nearest) ?[]const u8 {
        if (nearest.distance == far or nearest.is_tied) return null;
        assert(nearest.name.len > 0);
        return nearest.name;
    }
};

/// How many letters `name` differs from `word` in, whatever their case, or `far` for more than
/// a word of its length may have wrong.
fn distance_of(word: []const u8, name: []const u8) u32 {
    if (word.len == 0 or name.len == 0) return far;
    if (word.len > word_bytes_max or name.len > word_bytes_max) return far;
    const is_short = @min(word.len, name.len) <= short_bytes_max;
    const allowed: u32 = if (is_short) 1 else distance_max;
    if (@max(word.len, name.len) - @min(word.len, name.len) > allowed) return far;
    const distance = letters_between(word, name);
    return if (distance <= allowed) distance else far;
}

/// The Damerau-Levenshtein distance, where no letter is changed twice (optimal string
/// alignment), by the last three rows of its table.
pub fn letters_between(a: []const u8, b: []const u8) u32 {
    assert(a.len <= word_bytes_max and b.len <= word_bytes_max);
    const Row = [word_bytes_max + 1]u32;
    var rows: [3]Row = undefined;
    for (0..b.len + 1) |column| rows[0][column] = @intCast(column);
    for (a, 1..) |letter, line| {
        const row = &rows[line % 3];
        const above = &rows[(line - 1) % 3];
        row[0] = @intCast(line);
        for (b, 1..) |other, column| {
            const is_same = same(letter, other);
            var least = above[column - 1] + @intFromBool(!is_same);
            least = @min(least, @min(above[column], row[column - 1]) + 1);
            const is_swapped = line > 1 and column > 1 and
                same(letter, b[column - 2]) and same(a[line - 2], other);
            if (is_swapped) least = @min(least, rows[(line - 2) % 3][column - 2] + 1);
            row[column] = least;
        }
    }
    const distance = rows[a.len % 3][b.len];
    assert(distance <= @max(a.len, b.len));
    return distance;
}

fn same(a: u8, b: u8) bool {
    return std.ascii.toLower(a) == std.ascii.toLower(b);
}

test "the closest name is found, if it is alone" {
    const cases = [_]struct { []const u8, []const []const u8, ?[]const u8 }{
        .{ "stal", &.{ "road", "stall", "harbour" }, "stall" },
        .{ "cions", &.{ "coin", "coins" }, "coins" },
        .{ "Moth", &.{"moth"}, "moth" },
        .{ "stal", &.{ "stall", "stale" }, null },
        .{ "stal", &.{ "stall", "stall" }, "stall" },
        .{ "harbor", &.{ "harbours", "harbour" }, "harbour" },
        // Two letters of a short name, or three of a longer one, are too many.
        .{ "ab", &.{ "cd", "b", "abcd" }, "b" },
        .{ "gate", &.{"rats"}, null },
        .{ "lantern", &.{"lamtren"}, "lamtren" },
        .{ "lantern", &.{"lamp_tern"}, null },
        .{ "", &.{"a"}, null },
        .{ "fair", &.{ "", "fair" }, null },
    };
    for (cases) |case| {
        const word, const offered, const expected = case;
        var nearest: Nearest = .init(word);
        for (offered) |name| nearest.offer(name);
        if (expected) |name| {
            try std.testing.expectEqualStrings(name, nearest.found() orelse "nothing");
        } else {
            try std.testing.expectEqual(null, nearest.found());
        }
    }
}

test "fuzz: a distance is one, of any two words" {
    try std.testing.fuzz({}, check_distance, .{});
}

fn check_distance(_: void, smith: *std.testing.Smith) !void {
    var buffers: [2][word_bytes_max]u8 = undefined;
    const a = buffers[0][0..smith.slice(&buffers[0])];
    const b = buffers[1][0..smith.slice(&buffers[1])];
    const distance = letters_between(a, b);
    try std.testing.expectEqual(distance, letters_between(b, a));
    try std.testing.expectEqual(0, letters_between(a, a));
    try std.testing.expectEqual(distance == 0, std.ascii.eqlIgnoreCase(a, b));
    try std.testing.expect(distance >= @max(a.len, b.len) - @min(a.len, b.len));
    if (a.len == 0) return;
    // A letter more or less changes it by one at most.
    const shorter = letters_between(a[1..], b);
    try std.testing.expect(@max(shorter, distance) - @min(shorter, distance) <= 1);
}
