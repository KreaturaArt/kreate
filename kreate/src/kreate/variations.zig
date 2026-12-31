//! Variations (spec §5.7, §6.2): which choice of a site prints each time it is reached. A
//! site keeps a counter for the whole story, and `@shuffle` its round's order (§8.1.6).
//!
//! `@stopping` shows the choices in turn, then the last one forever; `@cycle` round and
//! round; `@once` in turn, then nothing; `@shuffle` every choice once a round, in a new
//! order each round from the playing area's stream (§8.13.1), never one twice in a row.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const compiler = @import("compiler");
const streams = @import("streams.zig");

const VariationSite = compiler.unit.unit_tables.VariationSite;

/// A site's state: how often it was reached, and a shuffle's round, a choice per 4 bits.
pub const Site = struct {
    count: u32 = 0,
    order: u64 = 0,
};

comptime {
    // A shuffle's order holds every choice in 4 bits.
    assert(limits.choices_per_site_max <= 16);
}

const Kind = enum { @"@stopping", @"@cycle", @"@shuffle", @"@once" };

/// Whether a choice of `record` is drawn from a stream, not told by its count.
pub fn draws(record: VariationSite) bool {
    const name = core.builtins.builtins[record.builtin].name;
    return std.meta.stringToEnum(Kind, name).? == .@"@shuffle";
}

/// The choice of `record` that prints this time, `record.choices` for none, from `site`'s
/// state, which counts it; a shuffle draws from `stream`.
pub fn choose(record: VariationSite, site: *Site, stream: *u64) u32 {
    const choices = record.choices;
    assert(choices >= 1 and choices <= limits.choices_per_site_max);
    const name = core.builtins.builtins[record.builtin].name;
    const kind = std.meta.stringToEnum(Kind, name).?;
    const count = site.count;
    site.count +|= 1;
    const chosen = switch (kind) {
        .@"@stopping" => @min(count, choices - 1),
        .@"@cycle" => count % choices,
        .@"@once" => @min(count, choices),
        .@"@shuffle" => shuffled: {
            const turn = count % choices;
            if (turn == 0) site.order = new_round(site.order, choices, count > 0, stream);
            break :shuffled choice_at(site.order, turn);
        },
    };
    assert(chosen <= choices);
    return chosen;
}

fn choice_at(order: u64, turn: u32) u32 {
    assert(turn < 16);
    return @intCast((order >> @intCast(4 * turn)) & 0xF);
}

/// A new round's order of `choices`, Fisher–Yates from `stream`, which never starts with the
/// last round's last choice, when there was a round and there is another choice.
fn new_round(order: u64, choices: u32, after_round: bool, stream: *u64) u64 {
    var places: [limits.choices_per_site_max]u32 = undefined;
    for (places[0..choices], 0..) |*place, index| place.* = @intCast(index);
    var index = choices;
    while (index > 1) {
        index -= 1;
        const other: u32 = @intCast(streams.roll(stream, 0, @intCast(index)));
        std.mem.swap(u32, &places[index], &places[other]);
    }
    if (after_round and choices > 1 and places[0] == choice_at(order, choices - 1)) {
        const other: u32 = @intCast(streams.roll(stream, 1, @intCast(choices - 1)));
        std.mem.swap(u32, &places[0], &places[other]);
    }
    var result: u64 = 0;
    var seen: u32 = 0;
    for (places[0..choices], 0..) |place, turn| {
        result |= @as(u64, place) << @intCast(4 * turn);
        seen |= @as(u32, 1) << @intCast(place);
    }
    // Every choice once.
    assert(seen == (@as(u32, 1) << @intCast(choices)) - 1);
    return result;
}
