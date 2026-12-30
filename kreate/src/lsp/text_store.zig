//! Texts whose lengths change, in one fixed block of memory: the open files' as they are
//! edited. They stand one after the other without a gap, in no order that matters. Changing
//! one moves those after it, which costs a copy and never leaves the memory in pieces: as long
//! as the lengths' sum fits, every text fits.

const std = @import("std");
const assert = std.debug.assert;

const Text = struct { start: u32 = 0, len: u32 = 0 };

/// A store of at most `texts_max` texts, each named by its slot.
pub fn TextStore(comptime texts_max: u32) type {
    comptime assert(texts_max > 0);
    return struct {
        const Store = @This();

        memory: []u8,
        texts: [texts_max]Text = @splat(.{}),
        /// The texts' bytes: the first of `memory`.
        used: u32 = 0,

        pub fn init(memory: []u8) Store {
            assert(memory.len > 0);
            assert(memory.len <= std.math.maxInt(u32));
            return .{ .memory = memory };
        }

        /// The text of `slot`, empty before one was put there. It holds until the next `put`.
        pub fn get(store: *const Store, slot: u32) []const u8 {
            const text = store.texts[slot];
            assert(text.start + text.len <= store.used);
            return store.memory[text.start..][0..text.len];
        }

        /// Makes `bytes`, which aren't the store's own, the text of `slot`. Without the room
        /// for them the slot keeps the text it has.
        pub fn put(store: *Store, slot: u32, bytes: []const u8) error{StoreFull}!void {
            const old = store.texts[slot];
            const others = store.used - old.len;
            if (bytes.len > store.memory.len - others) return error.StoreFull;
            store.remove(slot);
            assert(store.used == others);
            const len: u32 = @intCast(bytes.len);
            @memcpy(store.memory[store.used..][0..len], bytes);
            store.texts[slot] = .{ .start = store.used, .len = len };
            store.used += len;
        }

        /// Empties `slot`, and closes the gap its text leaves.
        pub fn remove(store: *Store, slot: u32) void {
            const gone = store.texts[slot];
            const end = gone.start + gone.len;
            assert(end <= store.used);
            if (gone.len > 0) {
                const after = store.memory[end..store.used];
                @memmove(store.memory[gone.start..][0..after.len], after);
                for (&store.texts) |*text| {
                    if (text.start >= end) text.start -= gone.len;
                }
                store.used -= gone.len;
            }
            store.texts[slot] = .{};
        }
    };
}

test "texts change their lengths, and the others keep theirs" {
    var memory: [16]u8 = undefined;
    var store: TextStore(3) = .init(&memory);
    try std.testing.expectEqualStrings("", store.get(1));
    try store.put(0, "one");
    try store.put(1, "two");
    try store.put(2, "three");
    try store.put(1, "another");
    try std.testing.expectEqualStrings("one", store.get(0));
    try std.testing.expectEqualStrings("another", store.get(1));
    try std.testing.expectEqualStrings("three", store.get(2));
    // 15 of 16 bytes are used: a slot's own bytes count as free for its new text.
    try std.testing.expectError(error.StoreFull, store.put(0, "three+"));
    try std.testing.expectEqualStrings("one", store.get(0));
    try store.put(0, "four");
    store.remove(2);
    store.remove(2);
    try std.testing.expectEqual(11, store.used);
    try std.testing.expectEqualStrings("four", store.get(0));
    try std.testing.expectEqualStrings("another", store.get(1));
}

test "any order of changes keeps every text" {
    const texts_max = 5;
    var memory: [64]u8 = undefined;
    var store: TextStore(texts_max) = .init(&memory);
    var mirror: [texts_max][16]u8 = undefined;
    var lengths: [texts_max]u32 = @splat(0);
    var random: std.Random.DefaultPrng = .init(20261230);
    for (0..2000) |_| {
        const slot = random.random().uintLessThan(u32, texts_max);
        const len = random.random().uintLessThan(u32, 17);
        var bytes: [16]u8 = undefined;
        random.random().bytes(&bytes);
        if (store.put(slot, bytes[0..len])) {
            mirror[slot] = bytes;
            lengths[slot] = len;
        } else |failure| try std.testing.expectEqual(error.StoreFull, failure);
        var total: u32 = 0;
        for (0..texts_max) |index| {
            const text = store.get(@intCast(index));
            try std.testing.expectEqualSlices(u8, mirror[index][0..lengths[index]], text);
            total += lengths[index];
        }
        try std.testing.expectEqual(total, store.used);
    }
}
