//! Typed buffers cut from one block of the caller's memory, so a caller makes one allocation
//! at startup and nothing else allocates. The same carving code, run on a `counting` carver,
//! says how many bytes the block needs: the length and the cuts never disagree.

const std = @import("std");
const assert = std.debug.assert;

/// The strictest alignment a buffer may ask for.
pub const alignment_max = 8;

pub const Carver = struct {
    /// Empty while counting.
    memory: []align(alignment_max) u8,
    used: u64 = 0,
    counting: bool,

    /// A carver that cuts nothing and counts the bytes `take` would need.
    pub const counting_only: Carver = .{ .memory = &.{}, .counting = true };

    pub fn init(memory: []align(alignment_max) u8) Carver {
        return .{ .memory = memory, .counting = false };
    }

    /// The next `count` elements of `T`: empty while counting. A count always takes its
    /// alignment's worst padding, so cutting fewer elements never needs more bytes than
    /// counting more did.
    pub fn take(carver: *Carver, comptime T: type, count: u64) []T {
        comptime assert(@alignOf(T) <= alignment_max);
        const bytes = count * @sizeOf(T);
        if (carver.counting) {
            carver.used += bytes + @alignOf(T) - 1;
            return &.{};
        }
        const start = std.mem.alignForward(u64, carver.used, @alignOf(T));
        assert(start + bytes <= carver.memory.len);
        carver.used = start + bytes;
        const block: []align(@alignOf(T)) u8 = @alignCast(
            carver.memory[@intCast(start)..][0..@intCast(bytes)],
        );
        const result = std.mem.bytesAsSlice(T, block);
        assert(result.len == count);
        return result;
    }

    /// As `take`, aligned to `alignment_max`, so the bytes can hold aligned records.
    pub fn take_aligned_bytes(carver: *Carver, count: u64) []align(alignment_max) u8 {
        if (carver.counting) {
            carver.used += count + alignment_max - 1;
            return &.{};
        }
        const start = std.mem.alignForward(u64, carver.used, alignment_max);
        assert(start + count <= carver.memory.len);
        carver.used = start + count;
        const result: []align(alignment_max) u8 = @alignCast(
            carver.memory[@intCast(start)..][0..@intCast(count)],
        );
        assert(result.len == count);
        return result;
    }

    /// The rest of the memory, as a carver of its own, so it can be cut again and again.
    pub fn rest(carver: *const Carver) Carver {
        assert(!carver.counting);
        const start = std.mem.alignForward(u64, carver.used, alignment_max);
        assert(start <= carver.memory.len);
        const memory: []align(alignment_max) u8 = @alignCast(carver.memory[@intCast(start)..]);
        return .init(memory);
    }
};

test "a counting carver counts at least what a cutting one cuts" {
    var counting: Carver = .counting_only;
    _ = counting.take(u8, 3);
    _ = counting.take(u64, 2);
    _ = counting.take(u32, 5);
    var memory: [64]u8 align(alignment_max) = undefined;
    var carver: Carver = .init(&memory);
    const bytes = carver.take(u8, 3);
    const words = carver.take(u64, 2);
    const halves = carver.take(u32, 5);
    try std.testing.expectEqual(3, bytes.len);
    try std.testing.expectEqual(2, words.len);
    try std.testing.expectEqual(5, halves.len);
    try std.testing.expect(std.mem.isAligned(@intFromPtr(words.ptr), 8));
    try std.testing.expect(carver.used <= counting.used);
    try std.testing.expect(counting.used <= memory.len);
}
