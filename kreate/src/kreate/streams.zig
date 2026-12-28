//! Random streams (spec §8.13): one per area, a 64-bit state each. Seeding sets every stream
//! from the seed and its area's path, so one area's rolls never depend on another's, and
//! adding, removing or renaming an area changes no other area's rolls.
//!
//! The generator is SplitMix64, written out here rather than taken from `std.Random`, and
//! its seeding is `std.hash.Wyhash` of the area's path with the seed as Wyhash's seed. Rolls
//! end up in saves and test transcripts, so the tests pin known outputs: a change to either
//! fails kreate's build instead of every recorded run.

const std = @import("std");
const assert = std.debug.assert;

/// A stream's state, seeded from `seed` and its area's path.
pub fn seeded(seed: i32, path: []const u8) u64 {
    assert(path.len > 0);
    const seed_word: u64 = @as(u32, @bitCast(seed));
    return std.hash.Wyhash.hash(seed_word, path);
}

/// The stream's next 64 bits.
pub fn next(stream: *u64) u64 {
    stream.* +%= 0x9E37_79B9_7F4A_7C15;
    var mixed = stream.*;
    mixed = (mixed ^ (mixed >> 30)) *% 0xBF58_476D_1CE4_E5B9;
    mixed = (mixed ^ (mixed >> 27)) *% 0x94D0_49BB_1331_11EB;
    return mixed ^ (mixed >> 31);
}

/// A whole number in `low..high`, both included: the next 64 bits scaled to the range,
/// which is at most 2^32 wide, so no number is more than 2^-32 likelier than another.
pub fn roll(stream: *u64, low: i32, high: i32) i32 {
    assert(low <= high);
    const width: u64 = @intCast(@as(i64, high) - low + 1);
    assert(width >= 1 and width <= 1 << 32);
    const scaled: u64 = @intCast((@as(u128, next(stream)) * width) >> 64);
    assert(scaled < width);
    return @intCast(@as(i64, low) + @as(i64, @intCast(scaled)));
}

test "the generator is SplitMix64" {
    // SplitMix64's first outputs from state 0, as its reference implementation gives them.
    var stream: u64 = 0;
    try std.testing.expectEqual(0xE220_A839_7B1D_CDAF, next(&stream));
    try std.testing.expectEqual(0x6E78_9E6A_A1B9_65F4, next(&stream));
    try std.testing.expectEqual(0x06C4_5D18_8009_454F, next(&stream));
}

test "a stream's seeding and rolls are pinned" {
    var stream = seeded(7, "market.square");
    try std.testing.expectEqual(0xE3DF_0E74_C151_D96C, stream);
    try std.testing.expect(seeded(8, "market.square") != stream);
    try std.testing.expect(seeded(7, "market.stall") != stream);
    var rolls: [8]i32 = undefined;
    for (&rolls) |*value| value.* = roll(&stream, 1, 6);
    try std.testing.expectEqualSlices(i32, &.{ 1, 6, 5, 4, 3, 3, 4, 4 }, &rolls);
}

test "a roll stays in its range, both ends included" {
    var stream = seeded(0, "a");
    var seen_low = false;
    var seen_high = false;
    for (0..1000) |_| {
        const value = roll(&stream, -2, 2);
        try std.testing.expect(value >= -2 and value <= 2);
        seen_low = seen_low or value == -2;
        seen_high = seen_high or value == 2;
    }
    try std.testing.expect(seen_low and seen_high);
    try std.testing.expectEqual(5, roll(&stream, 5, 5));
    // The widest range rolls without overflow.
    _ = roll(&stream, std.math.minInt(i32), std.math.maxInt(i32));
}
