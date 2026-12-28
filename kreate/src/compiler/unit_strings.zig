//! A unit's string table, after inkz `src/core/string_pool.zig`, in the caller's buffers: all
//! bytes in one array, `ends[i]` one past string `i`'s last byte (it starts at `ends[i - 1]`,
//! or 0). Ids are dense, so other sections index by them, and id 0 is the empty string.
//!
//! Interning finds a string through an open-addressing table of slots, each 0 (free) or a
//! string id plus 1, hashed by the string's bytes: each string is hashed once per `intern`.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

pub const StringId = core.Index("string");
pub const empty: StringId = @fromBackingInt(0);

/// The table, read only: what a unit holds and an image stores.
pub const Strings = struct {
    bytes: []const u8,
    ends: []const u32,

    pub fn count(strings: Strings) u32 {
        assert(strings.ends.len >= 1 and strings.ends[0] == 0);
        return @intCast(strings.ends.len);
    }

    pub fn get(strings: Strings, id: StringId) []const u8 {
        const index = id.to_int();
        assert(index < strings.ends.len);
        const start = if (index == 0) 0 else strings.ends[index - 1];
        const end = strings.ends[index];
        assert(start <= end and end <= strings.bytes.len);
        return strings.bytes[start..end];
    }
};

/// The buffers of a table of at most `ends.len` strings and `bytes.len` bytes. `slots` is a
/// power of two at least twice `ends.len` (`slots_for`), so a probe always finds a free slot.
pub const Buffers = struct {
    bytes: []u8,
    ends: []u32,
    slots: []u32,
};

/// The slot count for at most `strings_max` strings: a load of at most a half.
pub fn slots_for(strings_max: u32) u32 {
    assert(strings_max >= 1 and strings_max <= std.math.maxInt(u32) / 4);
    const slots = std.math.ceilPowerOfTwoAssert(u32, 2 * strings_max);
    assert(slots >= 2 * strings_max);
    return slots;
}

pub const Builder = struct {
    buffers: Buffers,
    bytes_count: u32 = 0,
    strings_count: u32 = 0,

    pub const Error = error{StringTableFull};

    /// An empty table: only the empty string, id 0.
    pub fn init(buffers: Buffers) Builder {
        check_buffers(buffers);
        @memset(buffers.slots, 0);
        var builder: Builder = .{ .buffers = buffers };
        builder.buffers.ends[0] = 0;
        builder.strings_count = 1;
        builder.buffers.slots[builder.slot_of("")] = 1;
        assert(builder.find("") == empty);
        return builder;
    }

    /// A table over strings already in `buffers` (a loaded image), indexed again. Two equal
    /// strings make no table: an image never holds them.
    pub fn init_loaded(
        buffers: Buffers,
        strings_count: u32,
    ) error{DuplicateString}!Builder {
        check_buffers(buffers);
        assert(strings_count >= 1 and strings_count <= buffers.ends.len);
        assert(buffers.ends[0] == 0);
        @memset(buffers.slots, 0);
        var builder: Builder = .{
            .buffers = buffers,
            .bytes_count = buffers.ends[strings_count - 1],
            .strings_count = strings_count,
        };
        for (0..strings_count) |index| {
            const text = builder.strings().get(@fromBackingInt(@intCast(index)));
            const slot = builder.slot_of(text);
            if (builder.buffers.slots[slot] != 0) return error.DuplicateString;
            builder.buffers.slots[slot] = @intCast(index + 1);
        }
        assert(builder.find("") == empty);
        return builder;
    }

    pub fn strings(builder: *const Builder) Strings {
        assert(builder.strings_count >= 1);
        assert(builder.bytes_count <= builder.buffers.bytes.len);
        return .{
            .bytes = builder.buffers.bytes[0..builder.bytes_count],
            .ends = builder.buffers.ends[0..builder.strings_count],
        };
    }

    /// The id of `text`, added if it is new.
    pub fn intern(builder: *Builder, text: []const u8) Error!StringId {
        const slot = builder.slot_of(text);
        if (builder.buffers.slots[slot] != 0) {
            return @fromBackingInt(builder.buffers.slots[slot] - 1);
        }
        const bytes_free = builder.buffers.bytes.len - builder.bytes_count;
        if (builder.strings_count == builder.buffers.ends.len) return error.StringTableFull;
        if (text.len > bytes_free) return error.StringTableFull;
        const id = builder.strings_count;
        @memcpy(builder.buffers.bytes[builder.bytes_count..][0..text.len], text);
        builder.bytes_count += @intCast(text.len);
        builder.buffers.ends[id] = builder.bytes_count;
        builder.strings_count += 1;
        builder.buffers.slots[slot] = id + 1;
        assert(std.mem.eql(u8, builder.strings().get(@fromBackingInt(id)), text));
        return @fromBackingInt(id);
    }

    /// The id of `text`, if the table holds it.
    pub fn find(builder: *const Builder, text: []const u8) ?StringId {
        return find_in(builder.strings(), builder.buffers.slots, text);
    }

    fn slot_of(builder: *const Builder, text: []const u8) u32 {
        return slot_in(builder.strings(), builder.buffers.slots, text);
    }
};

/// The id of `text` in `strings`, if they hold it, through the `slots` that indexed them.
pub fn find_in(strings: Strings, slots: []const u32, text: []const u8) ?StringId {
    const entry = slots[slot_in(strings, slots, text)];
    if (entry == 0) return null;
    assert(entry <= strings.count());
    return @fromBackingInt(entry - 1);
}

/// The slot that holds `text`, or the free slot where it would go.
fn slot_in(strings: Strings, slots: []const u32, text: []const u8) u32 {
    assert(std.math.isPowerOfTwo(slots.len));
    const mask: u32 = @intCast(slots.len - 1);
    var slot: u32 = @truncate(std.hash.Wyhash.hash(0, text));
    var probes: u32 = 0;
    while (probes < slots.len) : (probes += 1) {
        slot &= mask;
        const entry = slots[slot];
        if (entry == 0) return slot;
        const candidate = strings.get(@fromBackingInt(entry - 1));
        if (std.mem.eql(u8, candidate, text)) return slot;
        slot += 1;
    }
    // At most half the slots are taken (`slots_for`), so a free one is always found.
    unreachable;
}

fn check_buffers(buffers: Buffers) void {
    assert(buffers.ends.len >= 1);
    assert(std.math.isPowerOfTwo(buffers.slots.len));
    assert(buffers.slots.len >= 2 * buffers.ends.len);
}

const testing = std.testing;

var test_bytes: [64]u8 = undefined;
var test_ends: [8]u32 = undefined;
var test_slots: [16]u32 = undefined;

fn test_buffers() Buffers {
    return .{ .bytes = &test_bytes, .ends = &test_ends, .slots = &test_slots };
}

test "interning gives one id per text, the empty text 0" {
    var builder: Builder = .init(test_buffers());
    const moth = try builder.intern("moth");
    const hare = try builder.intern("hare");
    try testing.expectEqual(moth, try builder.intern("moth"));
    try testing.expect(moth != hare);
    try testing.expectEqual(empty, try builder.intern(""));
    try testing.expectEqualStrings("hare", builder.strings().get(hare));
    try testing.expectEqual(@as(?StringId, null), builder.find("owl"));
    try testing.expectEqual(@as(u32, 3), builder.strings().count());
}

test "a full table is an error, and a known text still interns" {
    var builder: Builder = .init(test_buffers());
    for (1..8) |count| {
        var name: [1]u8 = .{@intCast('a' + count)};
        _ = try builder.intern(&name);
    }
    try testing.expectError(error.StringTableFull, builder.intern("new"));
    try testing.expectEqual(@as(StringId, @fromBackingInt(1)), try builder.intern("b"));

    var small_bytes: [3]u8 = undefined;
    var bytes_builder: Builder = .init(.{
        .bytes = &small_bytes,
        .ends = &test_ends,
        .slots = &test_slots,
    });
    try testing.expectError(error.StringTableFull, bytes_builder.intern("four"));
}

test "a loaded table is indexed again, and a duplicate is refused" {
    var builder: Builder = .init(test_buffers());
    const moth = try builder.intern("moth");
    _ = try builder.intern("hare");
    const count = builder.strings().count();
    var loaded = try Builder.init_loaded(test_buffers(), count);
    try testing.expectEqual(moth, loaded.find("moth").?);
    try testing.expectEqual(moth, try loaded.intern("moth"));

    // "moth" twice: ends 0, 4, 8 over "mothmoth".
    @memcpy(test_bytes[0..8], "mothmoth");
    test_ends[0] = 0;
    test_ends[1] = 4;
    test_ends[2] = 8;
    try testing.expectError(error.DuplicateString, Builder.init_loaded(test_buffers(), 3));
}

test "slots_for leaves half the slots free" {
    try testing.expectEqual(@as(u32, 2), slots_for(1));
    try testing.expectEqual(@as(u32, 8), slots_for(3));
    try testing.expectEqual(@as(u32, 16), slots_for(8));
}
