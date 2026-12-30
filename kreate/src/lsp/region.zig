//! An allocator over one fixed block of memory, for what comes and goes with a story: its
//! files, as a `kreate.Watcher` keeps them, and the images of its units. A piece goes where
//! it first fits, and pieces given back that lie side by side become one again. When nothing
//! fits, the allocation fails: it never asks for more.
//!
//! nightwatch runs a thread that allocates, so a lock guards the pieces.

const std = @import("std");
const assert = std.debug.assert;

const Alignment = std.mem.Alignment;
const Allocator = std.mem.Allocator;

/// What every piece starts at, the strictest an allocation may ask for.
const alignment_max = 16;

/// Before each piece, whether it is given out or free.
const Header = extern struct {
    /// The piece's length with its header, a multiple of `alignment_max`.
    bytes: u64,
    is_free: u64,
};

comptime {
    assert(@sizeOf(Header) == alignment_max);
}

/// Pieces fill `memory` without a gap, so each one's header says where the next is.
pub const Region = struct {
    memory: []align(alignment_max) u8,
    mutex: std.atomic.Mutex = .unlocked,

    pub fn init(memory: []u8) Region {
        const start = std.mem.alignForward(usize, @intFromPtr(memory.ptr), alignment_max) -
            @intFromPtr(memory.ptr);
        assert(memory.len >= start + 2 * alignment_max);
        const bytes = std.mem.alignBackward(usize, memory.len - start, alignment_max);
        const region: Region = .{ .memory = @alignCast(memory[start..][0..bytes]) };
        region.header(0).* = .{ .bytes = bytes, .is_free = 1 };
        return region;
    }

    /// The region must stay where it is as long as the allocator is used.
    pub fn allocator(region: *Region) Allocator {
        return .{ .ptr = region, .vtable = &.{
            .alloc = allocate,
            .resize = resize,
            .remap = remap,
            .free = free,
        } };
    }

    /// How many bytes the pieces given out take, with their headers.
    pub fn used_bytes(region: *Region) u64 {
        region.lock();
        defer region.mutex.unlock();
        var used: u64 = 0;
        var offset: u64 = 0;
        while (offset < region.memory.len) {
            const piece = region.header(offset);
            if (piece.is_free == 0) used += piece.bytes;
            offset += piece.bytes;
        }
        assert(offset == region.memory.len);
        return used;
    }

    fn lock(region: *Region) void {
        // Whoever has it only looks through the pieces, so it is free again at once.
        while (!region.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    fn header(region: *const Region, offset: u64) *Header {
        assert(offset % alignment_max == 0);
        assert(offset < region.memory.len);
        return @ptrCast(@alignCast(&region.memory[@intCast(offset)]));
    }

    fn offset_of(region: *const Region, piece: []u8) u64 {
        const offset = @intFromPtr(piece.ptr) - @intFromPtr(region.memory.ptr);
        assert(offset >= @sizeOf(Header) and offset <= region.memory.len);
        return offset - @sizeOf(Header);
    }

    fn piece_bytes(len: usize) u64 {
        return std.mem.alignForward(u64, len, alignment_max) + @sizeOf(Header);
    }

    /// Makes a free piece and the free ones right after it one.
    fn join(region: *Region, offset: u64) void {
        const piece = region.header(offset);
        assert(piece.is_free == 1);
        while (offset + piece.bytes < region.memory.len) {
            const next = region.header(offset + piece.bytes);
            if (next.is_free == 0) break;
            piece.bytes += next.bytes;
        }
        assert(offset + piece.bytes <= region.memory.len);
    }

    /// Makes the piece `bytes` long, and what is left over a free piece.
    fn cut(region: *Region, offset: u64, bytes: u64) void {
        const piece = region.header(offset);
        assert(bytes >= @sizeOf(Header) and bytes <= piece.bytes);
        const left = piece.bytes - bytes;
        if (left == 0) return;
        piece.bytes = bytes;
        region.header(offset + bytes).* = .{ .bytes = left, .is_free = 1 };
        region.join(offset + bytes);
    }

    fn allocate(context: *anyopaque, len: usize, alignment: Alignment, _: usize) ?[*]u8 {
        const region: *Region = @ptrCast(@alignCast(context));
        if (alignment.toByteUnits() > alignment_max) return null;
        if (len > region.memory.len) return null;
        const bytes = piece_bytes(len);
        region.lock();
        defer region.mutex.unlock();
        var offset: u64 = 0;
        while (offset < region.memory.len) {
            const piece = region.header(offset);
            if (piece.is_free == 1) {
                region.join(offset);
                if (piece.bytes >= bytes) {
                    region.cut(offset, bytes);
                    piece.is_free = 0;
                    return region.memory[@intCast(offset + @sizeOf(Header))..].ptr;
                }
            }
            offset += piece.bytes;
        }
        return null;
    }

    fn resize(context: *anyopaque, memory: []u8, _: Alignment, len: usize, _: usize) bool {
        const region: *Region = @ptrCast(@alignCast(context));
        if (len > region.memory.len) return false;
        const bytes = piece_bytes(len);
        region.lock();
        defer region.mutex.unlock();
        const offset = region.offset_of(memory);
        const piece = region.header(offset);
        assert(piece.is_free == 0);
        const next_offset = offset + piece.bytes;
        if (bytes > piece.bytes) {
            if (next_offset == region.memory.len) return false;
            const next = region.header(next_offset);
            if (next.is_free == 0) return false;
            region.join(next_offset);
            if (piece.bytes + next.bytes < bytes) return false;
            piece.bytes += next.bytes;
        }
        region.cut(offset, bytes);
        return true;
    }

    fn remap(
        context: *anyopaque,
        memory: []u8,
        alignment: Alignment,
        len: usize,
        return_address: usize,
    ) ?[*]u8 {
        return if (resize(context, memory, alignment, len, return_address)) memory.ptr else null;
    }

    fn free(context: *anyopaque, memory: []u8, _: Alignment, _: usize) void {
        const region: *Region = @ptrCast(@alignCast(context));
        region.lock();
        defer region.mutex.unlock();
        const piece = region.header(region.offset_of(memory));
        assert(piece.is_free == 0);
        piece.is_free = 1;
    }
};

test "pieces are given back and used again" {
    const testing = std.testing;
    var memory: [1024]u8 = undefined;
    var region: Region = .init(&memory);
    const allocator = region.allocator();
    const all = region.memory.len - @sizeOf(Header);
    const first = try allocator.alloc(u8, 100);
    const second = try allocator.alloc(u64, 10);
    const third = try allocator.alloc(u8, 1);
    try testing.expectEqual(3 * @sizeOf(Header) + 112 + 80 + 16, region.used_bytes());
    try testing.expectError(error.OutOfMemory, allocator.alloc(u8, all));
    allocator.free(first);
    allocator.free(second);
    // Where both were, as one piece.
    const joined = try allocator.alloc(u8, 200);
    try testing.expectEqual(first.ptr, joined.ptr);
    allocator.free(third);
    allocator.free(joined);
    const whole = try allocator.alloc(u8, all);
    allocator.free(whole);
    try testing.expectEqual(0, region.used_bytes());
    try testing.expectError(error.OutOfMemory, allocator.alignedAlloc(u8, .@"32", 1));
}

test "a piece grows where the next is free, and shrinks" {
    const testing = std.testing;
    var memory: [1024]u8 = undefined;
    var region: Region = .init(&memory);
    const allocator = region.allocator();
    var first = try allocator.alloc(u8, 16);
    const second = try allocator.alloc(u8, 16);
    try testing.expect(!allocator.resize(first, 17));
    allocator.free(second);
    try testing.expect(allocator.resize(first, 500));
    first.len = 500;
    @memset(first, 1);
    try testing.expect(!allocator.resize(first, 5000));
    try testing.expect(allocator.resize(first, 8));
    first.len = 8;
    try testing.expectEqual(2 * @sizeOf(Header), region.used_bytes());
    allocator.free(first);
}

test "whatever comes and goes, no piece overlaps another" {
    const testing = std.testing;
    var memory: [16 * 1024]u8 = undefined;
    var region: Region = .init(&memory);
    const allocator = region.allocator();
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    var pieces: [32][]u8 = @splat(&.{});
    for (0..10_000) |_| {
        const index = random.uintLessThan(u8, pieces.len);
        for (pieces[index]) |byte| try testing.expectEqual(index, byte);
        allocator.free(pieces[index]);
        pieces[index] = &.{};
        const len = random.uintAtMost(u32, 1000);
        pieces[index] = allocator.alloc(u8, len) catch continue;
        @memset(pieces[index], index);
    }
    for (pieces) |piece| allocator.free(piece);
    try testing.expectEqual(0, region.used_bytes());
}
