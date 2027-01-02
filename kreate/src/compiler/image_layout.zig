//! How an image is laid out (docs/linked_format.md): what the linked story's
//! (linked_image.zig) and a language pack's (pack_image.zig) have in common. All of it is
//! little-endian:
//! - the header: the format's magic and version, an endianness word and the sections' count;
//! - the section table: for each section, its element size in bytes and its element count;
//! - the sections, in table order, each padded with zeros to a multiple of 8 bytes.
//!
//! A reader takes only its own version and its own element sizes, and trusts nothing: the
//! sections it finds are inside the bytes, and the bytes hold nothing else.

const std = @import("std");
const assert = std.debug.assert;
const builtin = @import("builtin");

pub const endianness_word: u32 = 0x0102_0304;
pub const section_alignment = 8;

pub const Fault = error{
    /// Too short for a header, or another magic.
    WrongMagic,
    UnsupportedFormatVersion,
    UnsupportedEndianness,
    /// A section count or element size differs from this build's.
    SectionLayoutMismatch,
    /// The image is shorter than its sections say, or longer.
    ImageTruncated,
    /// Padding isn't zero: an image has one form only.
    InvalidPadding,
};

const Header = extern struct {
    magic: [8]u8,
    format_version: u32,
    endianness: u32,
    sections_count: u32,
    /// Zero.
    reserved: u32,
};

const SectionEntry = extern struct { element_bytes: u32, count: u32 };

comptime {
    assert(@sizeOf(Header) == 24);
    assert(@sizeOf(SectionEntry) == 8);
}

pub const Format = struct {
    magic: *const [8]u8,
    version: u32,
    /// Each section's, in image order.
    element_sizes: []const u32,
};

pub fn padding_of(length: u64) u64 {
    return std.mem.alignForward(u64, length, section_alignment) - length;
}

/// Where each section's bytes are in an image of `format`, once its header and table were
/// checked.
pub fn LayoutOf(comptime format: Format) type {
    comptime assert(format.element_sizes.len > 0);
    return struct {
        const Layout = @This();
        pub const sections_count = format.element_sizes.len;

        /// A section that an outline doesn't keep is empty here.
        sections: [sections_count][]const u8,
        counts: [sections_count]u32,

        /// A section that an outline reads, by its place, and where to: one that is longer
        /// than that isn't kept.
        pub const Kept = struct { position: u32, buffer: []u8 };

        pub fn read(bytes: []const u8) Fault!Layout {
            if (bytes.len < @sizeOf(Header)) return error.WrongMagic;
            var header: Header = undefined;
            @memcpy(std.mem.asBytes(&header), bytes[0..@sizeOf(Header)]);
            try check_header(&header);
            var layout: Layout = .{ .sections = undefined, .counts = undefined };
            const table_end = @sizeOf(Header) + sections_count * @sizeOf(SectionEntry);
            if (bytes.len < table_end) return error.ImageTruncated;
            var at: u64 = table_end;
            for (format.element_sizes, 0..) |element_bytes, position| {
                var entry: SectionEntry = undefined;
                const entry_at = @sizeOf(Header) + position * @sizeOf(SectionEntry);
                @memcpy(std.mem.asBytes(&entry), bytes[entry_at..][0..@sizeOf(SectionEntry)]);
                if (entry.element_bytes != element_bytes) return error.SectionLayoutMismatch;
                const length = @as(u64, entry.count) * entry.element_bytes;
                if (at + length > bytes.len) return error.ImageTruncated;
                layout.sections[position] = bytes[@intCast(at)..][0..@intCast(length)];
                layout.counts[position] = entry.count;
                at += length;
                const padding = padding_of(length);
                if (at + padding > bytes.len) return error.ImageTruncated;
                for (bytes[@intCast(at)..][0..@intCast(padding)]) |byte| {
                    if (byte != 0) return error.InvalidPadding;
                }
                at += padding;
            }
            if (at != bytes.len) return error.ImageTruncated;
            return layout;
        }

        /// The layout of an image of `bytes` bytes that `reader` gives from its first on, as
        /// far as the last section of `kept`, in order: enough to size a load's memory
        /// before the image is unpacked. What `read` finds wrong past that stays for it.
        pub fn outline(
            reader: *std.Io.Reader,
            bytes: u64,
            kept: []const Kept,
        ) (Fault || std.Io.Reader.Error)!Layout {
            var header: Header = undefined;
            try reader.readSliceAll(std.mem.asBytes(&header));
            try check_header(&header);
            var layout: Layout = .{ .sections = @splat(""), .counts = undefined };
            for (format.element_sizes, &layout.counts) |element_bytes, *count| {
                var entry: SectionEntry = undefined;
                try reader.readSliceAll(std.mem.asBytes(&entry));
                if (entry.element_bytes != element_bytes) return error.SectionLayoutMismatch;
                count.* = entry.count;
            }
            if (bytes_of(&layout.counts) != bytes) return error.ImageTruncated;
            var next: u32 = 0;
            for (kept) |section| {
                assert(section.position >= next and section.position < sections_count);
                while (next < section.position) : (next += 1) {
                    const length = layout.length_at(next);
                    try reader.discardAll64(length + padding_of(length));
                }
                const length = layout.length_at(next);
                if (length > section.buffer.len) return layout;
                const buffer = section.buffer[0..@intCast(length)];
                try reader.readSliceAll(buffer);
                try reader.discardAll64(padding_of(length));
                layout.sections[next] = buffer;
                next += 1;
            }
            return layout;
        }

        fn check_header(header: *const Header) Fault!void {
            if (!std.mem.eql(u8, &header.magic, format.magic)) return error.WrongMagic;
            if (header.endianness != endianness_word) return error.UnsupportedEndianness;
            if (header.format_version != format.version) return error.UnsupportedFormatVersion;
            if (header.sections_count != sections_count) return error.SectionLayoutMismatch;
            if (header.reserved != 0) return error.SectionLayoutMismatch;
        }

        pub fn count_at(layout: *const Layout, position: usize) u32 {
            return layout.counts[position];
        }

        /// The section's length in bytes, without its padding.
        pub fn length_at(layout: *const Layout, position: usize) u64 {
            return @as(u64, layout.counts[position]) * format.element_sizes[position];
        }

        /// Copies a section into `items`: sections may sit at any alignment in the caller's
        /// bytes, so they are copied as bytes.
        pub fn copy_at(
            layout: *const Layout,
            position: usize,
            comptime Element: type,
            items: []Element,
        ) void {
            assert(@sizeOf(Element) == format.element_sizes[position]);
            assert(items.len == layout.count_at(position));
            @memcpy(std.mem.sliceAsBytes(items), layout.sections[position]);
        }

        /// The size in bytes of an image whose sections have `counts` elements.
        pub fn bytes_of(counts: *const [sections_count]u32) u64 {
            var total: u64 = @sizeOf(Header) + sections_count * @sizeOf(SectionEntry);
            for (counts, format.element_sizes) |count, element_bytes| {
                const length = @as(u64, count) * element_bytes;
                total += length + padding_of(length);
            }
            assert(total % section_alignment == 0);
            return total;
        }

        /// Writes the header and the section table of an image whose sections have `counts`
        /// elements. Each section follows, with `write_padding` after it.
        pub fn write_head(
            counts: *const [sections_count]u32,
            writer: *std.Io.Writer,
        ) std.Io.Writer.Error!void {
            comptime assert(builtin.cpu.arch.endian() == .little);
            const header: Header = .{
                .magic = format.magic.*,
                .format_version = format.version,
                .endianness = endianness_word,
                .sections_count = sections_count,
                .reserved = 0,
            };
            try writer.writeAll(std.mem.asBytes(&header));
            for (counts, format.element_sizes) |count, element_bytes| {
                const entry: SectionEntry = .{ .element_bytes = element_bytes, .count = count };
                try writer.writeAll(std.mem.asBytes(&entry));
            }
        }

        pub fn write_padding(
            counts: *const [sections_count]u32,
            position: usize,
            writer: *std.Io.Writer,
        ) std.Io.Writer.Error!void {
            const zeros: [section_alignment]u8 = @splat(0);
            const length = @as(u64, counts[position]) * format.element_sizes[position];
            try writer.writeAll(zeros[0..@intCast(padding_of(length))]);
        }
    };
}
