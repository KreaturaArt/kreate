//! Puts macOS libraries for several processors into one, as Apple's `lipo -create` does, so that
//! the addon for every system can be made on any. Godot wants such a library for macOS.
//!
//!     universal OUT LIBRARY LIBRARY

const std = @import("std");
const assert = std.debug.assert;

const library_bytes_max = 256 * 1024 * 1024;
/// A page of an Apple processor is 16 KiB, as a power of two.
const alignment_log2 = 14;
const slices_max = 2;
const header_bytes = 8;
const entry_bytes = 20;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 2 + slices_max) return error.SayOutAndTwoLibraries;
    var libraries: [slices_max][]const u8 = undefined;
    const folder = std.Io.Dir.cwd();
    for (&libraries, arguments[2..]) |*library, path| {
        library.* = try folder.readFileAlloc(init.io, path, arena, .limited(library_bytes_max));
    }
    const bytes = try universal_of(arena, &libraries);
    try folder.writeFile(init.io, .{ .sub_path = arguments[1], .data = bytes });
}

/// A header that names each library by its processor, and the libraries as they are: each keeps
/// the signature that it was linked with.
fn universal_of(arena: std.mem.Allocator, libraries: []const []const u8) ![]const u8 {
    assert(libraries.len == slices_max);
    var bytes: std.ArrayList(u8) = .empty;
    try append(arena, &bytes, 0xcafe_babe);
    try append(arena, &bytes, slices_max);
    var offset: u32 = header_bytes + slices_max * entry_bytes;
    for (libraries) |library| {
        if (library.len < 12 or !std.mem.startsWith(u8, library, "\xcf\xfa\xed\xfe")) {
            return error.NotALibraryOfMacos;
        }
        offset = std.mem.alignForward(u32, offset, 1 << alignment_log2);
        // The processor and its kind, as the library has them.
        try append(arena, &bytes, std.mem.readInt(u32, library[4..8], .little));
        try append(arena, &bytes, std.mem.readInt(u32, library[8..12], .little));
        try append(arena, &bytes, offset);
        try append(arena, &bytes, @intCast(library.len));
        try append(arena, &bytes, alignment_log2);
        offset += @intCast(library.len);
    }
    assert(bytes.items.len == header_bytes + slices_max * entry_bytes);
    for (libraries) |library| {
        const start = std.mem.alignForward(u64, bytes.items.len, 1 << alignment_log2);
        try bytes.appendNTimes(arena, 0, start - bytes.items.len);
        try bytes.appendSlice(arena, library);
    }
    assert(bytes.items.len == offset);
    return bytes.items;
}

/// The header is big-endian, whatever the libraries are.
fn append(arena: std.mem.Allocator, bytes: *std.ArrayList(u8), value: u32) !void {
    try bytes.appendSlice(arena, &std.mem.toBytes(std.mem.nativeToBig(u32, value)));
}

test "each library stands where the header says, by its processor" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const arm = "\xcf\xfa\xed\xfe\x0c\x00\x00\x01\x00\x00\x00\x00 for arm";
    const intel = "\xcf\xfa\xed\xfe\x07\x00\x00\x01\x03\x00\x00\x00 for intel";
    const bytes = try universal_of(arena.allocator(), &.{ arm, intel });
    try std.testing.expectEqualStrings("\xca\xfe\xba\xbe\x00\x00\x00\x02", bytes[0..8]);
    for ([_][]const u8{ arm, intel }, [_]u32{ 0x0100_000c, 0x0100_0007 }, 0..) |library, kind, at| {
        const entry = bytes[header_bytes + at * entry_bytes ..][0..entry_bytes];
        try std.testing.expectEqual(kind, std.mem.readInt(u32, entry[0..4], .big));
        const offset = std.mem.readInt(u32, entry[8..12], .big);
        const size = std.mem.readInt(u32, entry[12..16], .big);
        try std.testing.expectEqual(0, offset % (1 << alignment_log2));
        try std.testing.expectEqualStrings(library, bytes[offset..][0..size]);
    }
    try std.testing.expectError(
        error.NotALibraryOfMacos,
        universal_of(arena.allocator(), &.{ arm, "\x7fELF and the rest" }),
    );
}
