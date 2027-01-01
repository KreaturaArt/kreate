//! What goes from the clerk to fizzy's thread and is too long to be copied under a lock: a tray
//! has the bytes twice, so that the clerk fills one half while fizzy looks at the other. Rows and
//! files point into the half they are in, which stays as it is until fizzy takes a newer one.

const std = @import("std");
const assert = std.debug.assert;
const boundary = @import("../boundary.zig");

const Bytes = boundary.Bytes;
const Row = boundary.Row;

/// A tray of `Found`, whose records are in a half with their bytes. It must stay where it is. Its
/// owner's lock is held for `take`, `start` and `finish`.
pub fn Tray(comptime Found: type, comptime half_bytes: u32) type {
    return struct {
        const Self = @This();

        halves: [2][half_bytes]u8 align(@alignOf(Row)),
        /// The half that fizzy looks at.
        shown: u1,
        /// The other one has something newer.
        is_ready: bool,
        found: Found,

        /// The memory isn't filled.
        pub fn init(tray: *Self) void {
            tray.shown = 0;
            tray.is_ready = false;
            tray.found = .empty;
        }

        /// What was put there since the last time, or null.
        pub fn take(tray: *Self) ?Found {
            if (!tray.is_ready) return null;
            tray.is_ready = false;
            tray.shown ^= 1;
            return tray.found;
        }

        /// Nobody wants what was put there. What fizzy looks at stays.
        pub fn forget(tray: *Self) void {
            tray.is_ready = false;
        }

        /// The half to fill, whose contents fizzy doesn't get any more.
        pub fn start(tray: *Self) []align(@alignOf(Row)) u8 {
            tray.is_ready = false;
            return &tray.halves[tray.shown ^ 1];
        }

        pub fn finish(tray: *Self, found: Found) void {
            assert(!tray.is_ready);
            tray.found = found;
            tray.is_ready = true;
        }
    };
}

/// Puts records of one kind at the start of a memory, and the bytes they point to at its end.
pub fn Sheet(comptime Record: type) type {
    return struct {
        const Self = @This();

        memory: []align(@alignOf(Record)) u8,
        count: u32,
        /// Where the bytes start.
        bytes_start: u32,
        /// The last path, as many rows are of one file.
        last_path: Bytes,

        pub fn init(memory: []align(@alignOf(Record)) u8) Self {
            return .{
                .memory = memory,
                .count = 0,
                .bytes_start = @intCast(memory.len),
                .last_path = .empty,
            };
        }

        pub fn list(sheet: *const Self) []Record {
            const first: [*]Record = @ptrCast(sheet.memory.ptr);
            return first[0..sheet.count];
        }

        /// Room for records of another kind that stay.
        pub fn reserve_list(
            sheet: *Self,
            comptime Other: type,
            count: u32,
        ) error{NoRoom}![]Other {
            comptime assert(@alignOf(Other) <= @alignOf(Record));
            // The start of the memory is aligned.
            const padding = sheet.bytes_start % @alignOf(Other);
            _ = try sheet.reserve(padding);
            const room = try sheet.reserve(@as(usize, count) * @sizeOf(Other));
            const first: [*]Other = @ptrCast(@alignCast(room.ptr));
            return first[0..count];
        }

        /// Room for `len` bytes that stay.
        pub fn reserve(sheet: *Self, len: usize) error{NoRoom}![]u8 {
            const records_end = @as(usize, sheet.count) * @sizeOf(Record);
            assert(records_end <= sheet.bytes_start);
            if (len > sheet.bytes_start - records_end) return error.NoRoom;
            sheet.bytes_start -= @intCast(len);
            return sheet.memory[sheet.bytes_start..][0..len];
        }

        pub fn copy(sheet: *Self, bytes: []const u8) error{NoRoom}!Bytes {
            const room = try sheet.reserve(bytes.len);
            @memcpy(room, bytes);
            return .of(room);
        }

        pub fn copy_path(sheet: *Self, path: []const u8) error{NoRoom}!Bytes {
            if (!std.mem.eql(u8, sheet.last_path.slice(), path)) {
                sheet.last_path = try sheet.copy(path);
            }
            return sheet.last_path;
        }

        pub fn add(sheet: *Self, record: Record) error{NoRoom}!void {
            const end = (@as(usize, sheet.count) + 1) * @sizeOf(Record);
            if (end > sheet.bytes_start) return error.NoRoom;
            sheet.count += 1;
            sheet.list()[sheet.count - 1] = record;
        }
    };
}

const testing = std.testing;

test "one half is looked at while the other is filled" {
    var tray: Tray(boundary.Found, 1024) = undefined;
    tray.init();
    try testing.expectEqual(null, tray.take());
    for (1..4) |number| {
        var sheet: Sheet(Row) = .init(tray.start());
        for (0..number) |_| {
            try sheet.add(.{ .path = try sheet.copy_path("a.krt"), .line = @intCast(number) });
        }
        tray.finish(.{ .rows = .{ .first = sheet.list().ptr, .len = sheet.count } });
        const found = tray.take().?;
        try testing.expectEqual(null, tray.take());
        // The next one leaves it alone, whether it is wanted or not, and so does the one after.
        for (0..2) |_| {
            var other: Sheet(Row) = .init(tray.start());
            _ = try other.reserve(1000);
            tray.finish(.empty);
            tray.forget();
            try testing.expectEqual(null, tray.take());
        }
        try testing.expectEqual(number, found.rows.slice().len);
        for (found.rows.slice()) |*row| {
            try testing.expectEqual(number, row.line);
            try testing.expectEqualStrings("a.krt", row.path.slice());
        }
    }
}

test "a sheet that is full takes no more, and keeps what it has" {
    var memory: [3 * @sizeOf(Row)]u8 align(@alignOf(Row)) = undefined;
    var sheet: Sheet(Row) = .init(&memory);
    try sheet.add(.{ .path = try sheet.copy_path("a") });
    try sheet.add(.{ .path = try sheet.copy_path("a") });
    try testing.expectError(error.NoRoom, sheet.add(.{ .path = .empty }));
    try testing.expectEqual(2, sheet.count);
    _ = try sheet.reserve(@sizeOf(Row) - 1);
    try testing.expectError(error.NoRoom, sheet.copy("b"));
    try testing.expectEqualStrings("a", sheet.list()[1].path.slice());
}
