//! Writes a bundle (docs/bundle_format.md), a story's or a mod's: the header, the table, the
//! names and the entries, each as its own image has it or deflated. The same contents always
//! give the same bytes.

const std = @import("std");
const assert = std.debug.assert;
const builtin = @import("builtin");
const core = @import("core");
const bundle_deflate = @import("bundle_deflate.zig");
const bundle_table = @import("bundle_table.zig");
const data_pack = @import("data_pack.zig");
const image_layout = @import("image_layout.zig");
const linked_image = @import("linked_image.zig");
const pack_image = @import("pack_image.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");

const limits = core.limits;
const Allocator = std.mem.Allocator;
const Code = core.languages.Code;
const Entry = bundle_table.Entry;
const Writer = std.Io.Writer;

/// What one entry holds.
pub const Content = union(bundle_table.EntryKind) {
    linked_story: *const story_linked.Linked,
    language_pack: *const pack_image.Parts,
    tool_file: *const story_files.Entry,
    data_pack: *const data_pack.Parts,

    fn bytes_count(content: Content) u64 {
        return switch (content) {
            .linked_story => |linked| linked_image.image_bytes(linked),
            .language_pack => |parts| pack_image.image_bytes(parts),
            .tool_file => |file| file.bytes.len,
            .data_pack => |parts| data_pack.image_bytes(parts),
        };
    }

    fn write_bytes(content: Content, writer: *Writer) Writer.Error!void {
        switch (content) {
            .linked_story => |linked| try linked_image.write(linked, writer),
            .language_pack => |parts| try pack_image.write(parts, writer),
            .tool_file => |file| try writer.writeAll(file.bytes),
            .data_pack => |parts| try data_pack.write(parts, writer),
        }
    }

    fn language(content: Content) Code {
        return switch (content) {
            .linked_story, .tool_file => Entry.no_language,
            .language_pack => |parts| parts.languages[0],
            .data_pack => |parts| parts.languages[0],
        };
    }

    /// A tool file's path.
    fn name(content: Content) []const u8 {
        return if (content == .tool_file) content.tool_file.path else "";
    }
};

/// By entry, its deflated bytes, or null for one that is stored.
pub const Deflated = []const ?[]const u8;

/// A bundle's entries, in its order.
pub const Contents = struct {
    kind: bundle_table.Kind,
    buffer: [bundle_table.entries_max]Content = undefined,
    count: u32 = 0,
    /// Empty for a bundle whose every entry is stored.
    deflated: Deflated,

    pub fn add(contents: *Contents, content: Content) void {
        contents.buffer[contents.count] = content;
        contents.count += 1;
        assert(contents.deflated.len == 0 or contents.count <= contents.deflated.len);
    }

    fn list(contents: *const Contents) []const Content {
        assert(contents.count > 0);
        assert(contents.deflated.len == 0 or contents.deflated.len == contents.count);
        return contents.buffer[0..contents.count];
    }

    fn deflated_of(contents: *const Contents, index: usize) ?[]const u8 {
        assert(index < contents.count);
        return if (contents.deflated.len == 0) null else contents.deflated[index];
    }

    /// How long the entry at `index` is in the file, without its padding.
    fn stored_bytes(contents: *const Contents, index: usize) u64 {
        if (contents.deflated_of(index)) |bytes| return bytes.len;
        return contents.list()[index].bytes_count();
    }
};

/// Whether each entry of `contents`, unpacked, keeps to its limit (spec §13.1).
fn entries_fit(contents: *const Contents) bool {
    for (contents.list()) |content| {
        if (content.bytes_count() > bundle_table.bytes_max_of(content)) return false;
    }
    return true;
}

/// Whether `contents` keep to a bundle's limits (spec §13.1): only then are they written.
pub fn fits_limits(contents: *const Contents) bool {
    return entries_fit(contents) and image_bytes(contents) <= limits.bundle_bytes_max;
}

/// The bundle's size in bytes, as `write` writes it.
pub fn image_bytes(contents: *const Contents) u64 {
    var total = payload_start(contents);
    for (0..contents.count) |index| total += aligned(contents.stored_bytes(index));
    assert(total % image_layout.section_alignment == 0);
    return total;
}

/// Deflates each entry, in memory of `arena`: what `Contents.deflated` takes. An entry that
/// deflate makes no smaller stays null, and every entry of contents past a limit, which are
/// never written.
pub fn deflate(arena: Allocator, contents: *const Contents) Allocator.Error!Deflated {
    const list = contents.list();
    const deflated = try arena.alloc(?[]const u8, list.len);
    @memset(deflated, null);
    if (!entries_fit(contents)) return deflated;
    const deflating = try arena.create(bundle_deflate.Deflating);
    for (list, deflated) |content, *slot| {
        const bytes: u32 = @intCast(content.bytes_count());
        const buffer = try arena.alloc(u8, bundle_deflate.Deflating.buffer_bytes(bytes));
        deflating.start(buffer, bytes);
        const writer = &deflating.compress.writer;
        const failed = if (content.write_bytes(writer)) |_| false else |_| true;
        slot.* = deflating.finish(bytes, failed);
    }
    return deflated;
}

fn aligned(length: u64) u64 {
    return length + image_layout.padding_of(length);
}

/// Where the first entry starts, after the names.
fn payload_start(contents: *const Contents) u64 {
    var names_bytes: u64 = 0;
    for (contents.list()) |content| names_bytes += content.name().len;
    return aligned(bundle_table.names_start(contents.count) + names_bytes);
}

/// Writes `contents`, which `fits_limits`.
pub fn write(contents: *const Contents, writer: *Writer) Writer.Error!void {
    comptime assert(builtin.cpu.arch.endian() == .little);
    assert(fits_limits(contents));
    var buffer: [4096]u8 = undefined;
    var hashing: Writer.Hashing(std.hash.Wyhash) = .initHasher(.init(0), &buffer);
    // Hashing never fails.
    write_after_header(contents, &hashing.writer) catch unreachable;
    hashing.writer.flush() catch unreachable;
    const header: bundle_table.Header = .{
        .magic = bundle_table.magic.*,
        .format_version = bundle_table.format_version,
        .endianness = image_layout.endianness_word,
        .kind = @backingInt(contents.kind),
        .entries_count = contents.count,
        .bundle_bytes = image_bytes(contents),
        .hash = hashing.hasher.final(),
    };
    try writer.writeAll(std.mem.asBytes(&header));
    try write_after_header(contents, writer);
}

/// The table, the names and the entries: what the header's hash is of.
fn write_after_header(contents: *const Contents, writer: *Writer) Writer.Error!void {
    try write_table(contents, writer);
    var names_bytes: u64 = 0;
    for (contents.list()) |content| {
        try writer.writeAll(content.name());
        names_bytes += content.name().len;
    }
    try write_padding(names_bytes, writer);
    for (contents.list(), 0..) |content, index| {
        if (contents.deflated_of(index)) |bytes| {
            try writer.writeAll(bytes);
        } else {
            try content.write_bytes(writer);
        }
        try write_padding(contents.stored_bytes(index), writer);
    }
}

fn write_padding(length: u64, writer: *Writer) Writer.Error!void {
    const zeros: [image_layout.section_alignment]u8 = @splat(0);
    try writer.writeAll(zeros[0..@intCast(image_layout.padding_of(length))]);
}

fn write_table(contents: *const Contents, writer: *Writer) Writer.Error!void {
    var offset = payload_start(contents);
    var names_bytes: u32 = 0;
    for (contents.list(), 0..) |content, index| {
        const coding: bundle_table.Coding =
            if (contents.deflated_of(index) == null) .stored else .deflate;
        const name_bytes: u32 = @intCast(content.name().len);
        const entry: Entry = .{
            .kind = @backingInt(std.meta.activeTag(content)),
            .coding = @backingInt(coding),
            .language = content.language(),
            .name = if (name_bytes == 0)
                .empty
            else
                .{ .start = names_bytes, .count = name_bytes },
            .offset = @intCast(offset),
            .stored_bytes = @intCast(contents.stored_bytes(index)),
            .bytes = @intCast(content.bytes_count()),
        };
        try writer.writeAll(std.mem.asBytes(&entry));
        names_bytes += name_bytes;
        offset += aligned(entry.stored_bytes);
    }
    assert(offset == image_bytes(contents));
}
