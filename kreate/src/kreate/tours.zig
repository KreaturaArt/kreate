//! Every way to put a line together (spec §10.6): a tour decides each choice of the line where
//! it comes to it, and the next one decides otherwise, the last choice first, until each was
//! made every way. A choice that another one leaves out is never come to.

const std = @import("std");
const assert = std.debug.assert;

/// A line's decisions, at most: one that needs more has too many takes by far.
pub const decisions_max = 64;

const Decision = struct { chosen: u32, outcomes: u32 };

pub const Tour = struct {
    decisions: [decisions_max]Decision = undefined,
    count: u32 = 0,
    /// The decisions that this round came to.
    place: u32 = 0,

    /// Which of `outcomes` this round takes here.
    pub fn decide(tour: *Tour, outcomes: u32) error{TooManyTakes}!u32 {
        assert(outcomes > 0);
        assert(tour.place <= tour.count);
        if (tour.place == tour.count) {
            if (tour.count == decisions_max) return error.TooManyTakes;
            tour.decisions[tour.count] = .{ .chosen = 0, .outcomes = outcomes };
            tour.count += 1;
        }
        const decision = tour.decisions[tour.place];
        // The rounds are the same up to here.
        assert(decision.outcomes == outcomes and decision.chosen < outcomes);
        tour.place += 1;
        return decision.chosen;
    }

    /// Ready for the next round, or false after the last.
    pub fn advance(tour: *Tour) bool {
        assert(tour.place <= tour.count);
        // A round that broke off came to no decision after those.
        tour.count = tour.place;
        tour.place = 0;
        for (0..decisions_max) |_| {
            if (tour.count == 0) return false;
            const last = &tour.decisions[tour.count - 1];
            last.chosen += 1;
            if (last.chosen < last.outcomes) return true;
            tour.count -= 1;
        }
        return tour.count > 0;
    }
};

test "a tour makes each choice every way, and those that depend on it" {
    var tour: Tour = .{};
    var buffer: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    for (0..16) |_| {
        const first = try tour.decide(2);
        try writer.print("{d}", .{first});
        if (first == 1) try writer.print("{d}", .{try tour.decide(3)});
        try writer.print("{d} ", .{try tour.decide(2)});
        if (!tour.advance()) break;
    }
    try std.testing.expectEqualStrings("00 01 100 101 110 111 120 121 ", writer.buffered());
}

test "a line without a choice has one round" {
    var tour: Tour = .{};
    try std.testing.expect(!tour.advance());
    var many: Tour = .{};
    for (0..decisions_max) |_| _ = try many.decide(1);
    try std.testing.expectError(error.TooManyTakes, many.decide(1));
    try std.testing.expect(!many.advance());
}
