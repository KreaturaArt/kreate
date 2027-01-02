//! The deflate of a bundle's entries (docs/bundle_format.md): raw, at level 6, each entry by
//! itself. An entry unpacks right into its place, which is its own window, so a load needs no
//! memory for it but the entry's.

const std = @import("std");
const assert = std.debug.assert;
const bundle_table = @import("bundle_table.zig");

const flate = std.compress.flate;

pub const Fault = error{
    /// A deflated entry that isn't raw deflate, or that unpacks to fewer bytes than its entry
    /// says, or to more, or that ends before its stored bytes do.
    InvalidDeflate,
};

/// Takes what an entry's writer writes, and keeps it deflated. It is large: the builder's, on
/// a heap.
pub const Deflating = struct {
    compress: flate.Compress,
    output: std.Io.Writer,
    window: [flate.max_window_len]u8,

    /// The compressor may use this many bytes past the ones it writes.
    const room_past_end = 16;

    /// Ready to deflate an entry of `bytes` bytes into `buffer`, `buffer_bytes` long. It stays
    /// where it is.
    pub fn start(deflating: *Deflating, buffer: []u8, bytes: u32) void {
        assert(buffer.len == buffer_bytes(bytes));
        deflating.output = .fixed(buffer);
        // A raw stream has no header to write.
        deflating.compress =
            flate.Compress.init(&deflating.output, &deflating.window, .raw, .level_6) catch
                unreachable;
    }

    pub fn buffer_bytes(bytes: u32) usize {
        return @as(usize, bytes) + room_past_end;
    }

    /// The deflated bytes, or null where `write_failed`, or they are no fewer than the
    /// entry's `bytes`: such an entry is stored.
    pub fn finish(deflating: *Deflating, bytes: u32, write_failed: bool) ?[]const u8 {
        if (write_failed) return null;
        deflating.compress.finish() catch return null;
        const deflated = deflating.output.buffered();
        assert(deflated.len > 0);
        if (deflated.len >= bytes) return null;
        // As the table's check has it.
        assert(bytes <= @as(u64, deflated.len) * bundle_table.deflate_ratio_max);
        return deflated;
    }
};

/// How many bytes `unpack` takes for an entry of `bytes` bytes: one more, which tells a stream
/// that is too long from one that isn't.
pub fn unpacked_bytes(bytes: u32) u64 {
    return @as(u64, bytes) + 1;
}

/// Unpacks `deflated` into `buffer`, `unpacked_bytes(bytes)` long, and gives its `bytes` bytes.
pub fn unpack(deflated: []const u8, buffer: []u8, bytes: u32) Fault![]const u8 {
    assert(buffer.len == unpacked_bytes(bytes));
    var input: std.Io.Reader = .fixed(deflated);
    var decompress: flate.Decompress = .init(&input, .raw, &.{});
    var output: std.Io.Writer = .fixed(buffer);
    // The output is the window: it is never rebased, and a match reads what is before it.
    _ = decompress.reader.streamRemaining(&output) catch return error.InvalidDeflate;
    if (output.end != bytes) return error.InvalidDeflate;
    if (input.bufferedLen() > 0) return error.InvalidDeflate;
    return buffer[0..bytes];
}

/// An entry as it unpacks, from its first byte on, for what needs only a part of it.
pub const Unpacking = struct {
    input: std.Io.Reader,
    decompress: flate.Decompress,
    window: [flate.max_window_len]u8,

    /// It stays where it is.
    pub fn start(unpacking: *Unpacking, deflated: []const u8) *std.Io.Reader {
        unpacking.input = .fixed(deflated);
        unpacking.decompress = .init(&unpacking.input, .raw, &unpacking.window);
        assert(unpacking.decompress.reader.buffer.len == flate.max_window_len);
        return &unpacking.decompress.reader;
    }
};

test "an entry unpacks to what it was deflated from, and to nothing else" {
    const testing = std.testing;
    const text = "The gull cries, and the gull laughs, and the gull cries again. ";
    const deflating = try testing.allocator.create(Deflating);
    defer testing.allocator.destroy(deflating);
    var source: [64 * text.len]u8 = undefined;
    for (0..64) |index| @memcpy(source[index * text.len ..][0..text.len], text);
    var buffer: [Deflating.buffer_bytes(source.len)]u8 = undefined;
    deflating.start(&buffer, source.len);
    try deflating.compress.writer.writeAll(&source);
    const deflated = deflating.finish(source.len, false).?;
    try testing.expect(deflated.len * 8 < source.len);

    var unpacked: [source.len + 2]u8 = undefined;
    const exact = unpacked[0 .. source.len + 1];
    try testing.expectEqualStrings(&source, try unpack(deflated, exact, source.len));
    const shorter = unpacked[0..source.len];
    try testing.expectError(error.InvalidDeflate, unpack(deflated, shorter, source.len - 1));
    try testing.expectError(error.InvalidDeflate, unpack(deflated, &unpacked, source.len + 1));
    for (0..deflated.len) |length| {
        const cut = deflated[0..length];
        try testing.expectError(error.InvalidDeflate, unpack(cut, exact, source.len));
    }
    // A byte after the stream's end.
    const longer = buffer[0 .. deflated.len + 1];
    longer[deflated.len] = 0;
    try testing.expectError(error.InvalidDeflate, unpack(longer, exact, source.len));
}

test "an entry that deflate makes no smaller has no deflated bytes" {
    const testing = std.testing;
    const deflating = try testing.allocator.create(Deflating);
    defer testing.allocator.destroy(deflating);
    var random: std.Random.DefaultPrng = .init(7);
    var source: [1000]u8 = undefined;
    random.random().bytes(&source);
    for ([_]u32{ 0, 1, 9, source.len }) |length| {
        var buffer: [Deflating.buffer_bytes(source.len)]u8 = undefined;
        const own = buffer[0..Deflating.buffer_bytes(length)];
        deflating.start(own, length);
        const failed = if (deflating.compress.writer.writeAll(source[0..length])) |_|
            false
        else |_|
            true;
        try testing.expectEqual(null, deflating.finish(length, failed));
    }
}
