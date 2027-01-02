//! A story as one file (spec §11.4.8, docs/bundle_format.md): the linked story, its language
//! packs and the tool files that a host reads. The bundle is a container: each entry is an
//! image with a version and checks of its own, and bundle_table.zig has the header and the
//! table that hold them together.
//!
//! `load` trusts nothing, as the loads of the images don't. A stored tool file is read where
//! it stands, so the bundle's bytes stay as long as the story plays.

const std = @import("std");
const assert = std.debug.assert;
const builtin = @import("builtin");
const core = @import("core");
const kreate_data = @import("kreate_data");
const bundle_table = @import("bundle_table.zig");
const image_layout = @import("image_layout.zig");
const linked_image = @import("linked_image.zig");
const memory_carver = @import("memory_carver.zig");
const pack_image = @import("pack_image.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_templates = @import("story_templates.zig");
const story_tree = @import("story_tree.zig");
const unit_strings = @import("unit_strings.zig");

const limits = core.limits;
const Carver = memory_carver.Carver;
const Entry = bundle_table.Entry;
const File = story_files.Entry;
const Linked = story_linked.Linked;
const Pack = pack_image.Pack;
const Table = bundle_table.Table;
const Writer = std.Io.Writer;

pub const Diagnostic = bundle_table.Diagnostic;

/// `load`'s faults: the bundle's own, then those of the images in it. A diagnostic that names
/// an entry tells a fault of that entry from one of the bundle's.
pub const Fault = bundle_table.Fault || pack_image.Fault || error{
    /// A tool file that no host reads, a document without its schema or a schema without its
    /// document, or one that doesn't read as the link reads it.
    InvalidToolFile,
};

/// The tool files of a bundle, in its order: the cast's, both or none.
const tool_paths = [limits.bundle_tool_files_max][]const u8{
    story_templates.cast.path,
    story_templates.cast.path ++ "-schema",
};

/// What a story's bundle holds.
pub const Parts = struct {
    linked: *const Linked,
    /// One for each of the story's languages but the first, its source, in their order.
    packs: []const pack_image.Parts,
    /// The cast and its schema, if the story has one.
    files: []const File,

    fn entries_count(parts: *const Parts) u32 {
        const count: u32 = @intCast(1 + parts.packs.len + parts.files.len);
        assert(count <= bundle_table.entries_max);
        return count;
    }

    /// How long the entry at `index` is.
    fn entry_bytes(parts: *const Parts, index: u32) u64 {
        assert(index < parts.entries_count());
        if (index == 0) return linked_image.image_bytes(parts.linked);
        const pack = index - 1;
        if (pack < parts.packs.len) return pack_image.image_bytes(&parts.packs[pack]);
        return parts.files[pack - parts.packs.len].bytes.len;
    }

    fn kind_of(parts: *const Parts, index: u32) bundle_table.EntryKind {
        assert(index < parts.entries_count());
        if (index == 0) return .linked_story;
        return if (index <= parts.packs.len) .language_pack else .tool_file;
    }

    fn assert_whole(parts: *const Parts) void {
        const languages = parts.linked.languages;
        assert(parts.packs.len == languages.len -| 1);
        for (parts.packs, 1..) |*pack, place| {
            assert(std.meta.eql(pack.languages[0], languages[place]));
        }
        assert(parts.files.len == 0 or parts.files.len == tool_paths.len);
        for (parts.files, tool_paths[0..parts.files.len]) |*file, path| {
            assert(std.mem.eql(u8, file.path, path));
        }
    }
};

/// Whether `parts` keep to a bundle's limits (spec §13.1): only then are they written.
pub fn fits_limits(parts: *const Parts) bool {
    parts.assert_whole();
    for (0..parts.entries_count()) |index| {
        const place: u32 = @intCast(index);
        const bytes_max = bundle_table.bytes_max_of(parts.kind_of(place));
        if (parts.entry_bytes(place) > bytes_max) return false;
    }
    return image_bytes(parts) <= limits.bundle_bytes_max;
}

/// The bundle's size in bytes, as `write` writes it.
pub fn image_bytes(parts: *const Parts) u64 {
    var total = payload_start(parts);
    for (0..parts.entries_count()) |index| {
        total += aligned(parts.entry_bytes(@intCast(index)));
    }
    assert(total % image_layout.section_alignment == 0);
    return total;
}

fn aligned(length: u64) u64 {
    return length + image_layout.padding_of(length);
}

/// Where the first entry starts, after the names.
fn payload_start(parts: *const Parts) u64 {
    var names_bytes: u64 = 0;
    for (parts.files) |*file| names_bytes += file.path.len;
    return aligned(bundle_table.names_start(parts.entries_count()) + names_bytes);
}

/// Writes `parts`, which `fits_limits`, as a bundle. The same parts always give the same
/// bytes.
pub fn write(parts: *const Parts, writer: *Writer) Writer.Error!void {
    comptime assert(builtin.cpu.arch.endian() == .little);
    assert(fits_limits(parts));
    var buffer: [4096]u8 = undefined;
    var hashing: Writer.Hashing(std.hash.Wyhash) = .initHasher(.init(0), &buffer);
    // Hashing never fails.
    write_after_header(parts, &hashing.writer) catch unreachable;
    hashing.writer.flush() catch unreachable;
    const header: bundle_table.Header = .{
        .magic = bundle_table.magic.*,
        .format_version = bundle_table.format_version,
        .endianness = image_layout.endianness_word,
        .kind = @backingInt(bundle_table.Kind.story),
        .entries_count = parts.entries_count(),
        .bundle_bytes = image_bytes(parts),
        .hash = hashing.hasher.final(),
    };
    try writer.writeAll(std.mem.asBytes(&header));
    try write_after_header(parts, writer);
}

/// The table, the names and the entries: what the header's hash is of.
fn write_after_header(parts: *const Parts, writer: *Writer) Writer.Error!void {
    try write_table(parts, writer);
    var names_bytes: u64 = 0;
    for (parts.files) |*file| {
        try writer.writeAll(file.path);
        names_bytes += file.path.len;
    }
    try write_padding(names_bytes, writer);
    // An image ends with its own padding, so none follows it.
    try linked_image.write(parts.linked, writer);
    for (parts.packs) |*pack| try pack_image.write(pack, writer);
    for (parts.files) |*file| {
        try writer.writeAll(file.bytes);
        try write_padding(file.bytes.len, writer);
    }
}

fn write_padding(length: u64, writer: *Writer) Writer.Error!void {
    const zeros: [image_layout.section_alignment]u8 = @splat(0);
    try writer.writeAll(zeros[0..@intCast(image_layout.padding_of(length))]);
}

fn write_table(parts: *const Parts, writer: *Writer) Writer.Error!void {
    var offset = payload_start(parts);
    var names_bytes: u32 = 0;
    for (0..parts.entries_count()) |index| {
        const place: u32 = @intCast(index);
        const kind = parts.kind_of(place);
        const bytes: u32 = @intCast(parts.entry_bytes(place));
        var entry: Entry = .{
            .kind = @backingInt(kind),
            .coding = @backingInt(bundle_table.Coding.stored),
            .language = Entry.no_language,
            .name = .empty,
            .offset = @intCast(offset),
            .stored_bytes = bytes,
            .bytes = bytes,
        };
        switch (kind) {
            .linked_story => {},
            .language_pack => entry.language = parts.packs[place - 1].languages[0],
            .tool_file => {
                const path = parts.files[place - 1 - parts.packs.len].path;
                entry.name = .{ .start = names_bytes, .count = @intCast(path.len) };
                names_bytes += entry.name.count;
            },
            // A mod's.
            .data_pack => unreachable,
        }
        try writer.writeAll(std.mem.asBytes(&entry));
        offset += aligned(bytes);
    }
    assert(offset == image_bytes(parts));
}

/// How much memory each entry takes, by its place among its kind.
const Sizes = struct {
    linked: u64,
    packs: [bundle_table.packs_max]u64,
    packs_count: u32,
    files_count: u32,
    /// The longest tool file.
    file_bytes: u32,

    fn of_table(table: *const Table, diagnostic: *Diagnostic) Fault!Sizes {
        const entries = table.entries();
        var sizes: Sizes = .{
            .linked = 0,
            .packs = undefined,
            .packs_count = table.count_of(.language_pack),
            .files_count = table.count_of(.tool_file),
            .file_bytes = 0,
        };
        assert(1 + sizes.packs_count + sizes.files_count == entries.len);
        diagnostic.entry = 0;
        const story = table.stored_of(&entries[0]);
        sizes.linked = try linked_image.load_memory_bytes(story);
        const counts: linked_image.PackedCounts = try .of_image(story);
        for (entries[1..], 1..) |*entry, index| {
            diagnostic.entry = @intCast(index);
            const bytes = table.stored_of(entry);
            if (entry.kind_of() == .language_pack) {
                sizes.packs[index - 1] = try pack_image.load_memory_bytes_by(&counts, bytes);
            } else {
                sizes.file_bytes = @max(sizes.file_bytes, entry.bytes);
            }
        }
        diagnostic.entry = null;
        return sizes;
    }
};

/// What a load fills.
const Buffers = struct {
    linked: []Linked,
    packs: []Pack,
    files: []File,
    linked_memory: []align(memory_carver.alignment_max) u8,
    /// Reads the tool files again.
    file: story_data.Buffers,
    /// Each pack's memory is cut from here, in order.
    packs_memory: Carver,

    fn carve(carver: *Carver, sizes: *const Sizes) Buffers {
        assert(sizes.linked > 0);
        var buffers: Buffers = undefined;
        buffers.linked = carver.take(Linked, 1);
        buffers.packs = carver.take(Pack, sizes.packs_count);
        buffers.files = carver.take(File, sizes.files_count);
        buffers.linked_memory = carver.take_aligned_bytes(sizes.linked);
        if (sizes.files_count > 0) buffers.file = .carve(carver, sizes.file_bytes);
        buffers.packs_memory = carver.*;
        for (sizes.packs[0..sizes.packs_count]) |bytes| _ = carver.take_aligned_bytes(bytes);
        return buffers;
    }
};

fn memory_bytes_of(sizes: *const Sizes) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, sizes);
    assert(carver.used > sizes.linked);
    return carver.used;
}

/// A story's bundle, loaded. It borrows the memory it was loaded into, and the bundle's bytes.
pub const Bundle = struct {
    linked: *const Linked,
    /// One for each of the story's languages but the first, its source, in their order.
    packs: []const Pack,
    /// The tool files, by path: the cast's document and its schema, or none.
    files: []const File,

    /// The bytes of memory `load` and `load_trusted` need for the bundle `bytes`, once its
    /// header, its table and each image's counts are checked. A fault of an entry names it in
    /// `diagnostic`.
    pub fn memory_bytes(bytes: []const u8, diagnostic: ?*Diagnostic) Fault!u64 {
        var own: Diagnostic = .{};
        const told = diagnostic orelse &own;
        const table = try bundle_table.read(bytes, .story, told);
        const sizes: Sizes = try .of_table(&table, told);
        return memory_bytes_of(&sizes);
    }

    /// Loads a story's bundle read from anywhere into `memory`, `memory_bytes(bytes)` long.
    /// Everything is checked: bytes that aren't a bundle are a named fault, and one of an
    /// entry names it in `diagnostic`.
    pub fn load(
        bytes: []const u8,
        memory: []align(memory_carver.alignment_max) u8,
        diagnostic: ?*Diagnostic,
    ) Fault!Bundle {
        var own: Diagnostic = .{};
        return load_as(bytes, memory, .checked, diagnostic orelse &own);
    }

    /// Loads a bundle that this build wrote, as `load` does: the header, the table and each
    /// image's layout are checked, the rest is trusted. Safe builds check it as `load` does.
    pub fn load_trusted(
        bytes: []const u8,
        memory: []align(memory_carver.alignment_max) u8,
    ) Fault!Bundle {
        var diagnostic: Diagnostic = .{};
        return load_as(bytes, memory, .trusted, &diagnostic);
    }

    /// The pack of the language `code`, or null for the source's and for one that the story
    /// isn't translated to: `linked.languages` has those it is.
    pub fn pack(bundle: *const Bundle, code: []const u8) ?*const Pack {
        for (bundle.packs) |*own| {
            assert(own.parts.languages.len > 0);
            if (std.mem.eql(u8, own.parts.languages[0].text(), code)) return own;
        }
        return null;
    }
};

const Trust = enum { checked, trusted };

fn load_as(
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
    comptime trust: Trust,
    diagnostic: *Diagnostic,
) Fault!Bundle {
    const table = try bundle_table.read(bytes, .story, diagnostic);
    const sizes: Sizes = try .of_table(&table, diagnostic);
    assert(memory.len >= memory_bytes_of(&sizes));
    var carver: Carver = .init(memory);
    var buffers: Buffers = .carve(&carver, &sizes);
    const entries = table.entries();
    diagnostic.entry = 0;
    const story = table.stored_of(&entries[0]);
    const linked = &buffers.linked[0];
    linked.* = switch (trust) {
        .checked => try linked_image.load(story, buffers.linked_memory),
        .trusted => try linked_image.load_trusted(story, buffers.linked_memory),
    };
    try check_languages(&table, linked, diagnostic);
    for (buffers.packs, entries[1..][0..buffers.packs.len], 0..) |*pack, *entry, index| {
        diagnostic.entry = @intCast(1 + index);
        const pack_memory = buffers.packs_memory.take_aligned_bytes(sizes.packs[index]);
        const pack_bytes = table.stored_of(entry);
        pack.* = switch (trust) {
            .checked => try pack_image.load(linked, pack_bytes, pack_memory),
            .trusted => try pack_image.load_trusted(linked, pack_bytes, pack_memory),
        };
        if (!std.meta.eql(pack.parts.languages[0], entry.language)) return error.InvalidEntry;
    }
    const first_file = 1 + buffers.packs.len;
    for (buffers.files, entries[first_file..]) |*file, *entry| {
        file.* = .{ .path = table.name_of(entry), .bytes = table.stored_of(entry) };
    }
    const checks = trust == .checked or std.debug.runtime_safety;
    if (checks) try check_files(&buffers, @intCast(first_file), diagnostic);
    diagnostic.entry = null;
    return .{ .linked = linked, .packs = buffers.packs, .files = buffers.files };
}

/// A pack for each of the story's languages but its source, in their order.
fn check_languages(table: *const Table, linked: *const Linked, diagnostic: *Diagnostic) Fault!void {
    const packs = table.entries()[1..][0..table.count_of(.language_pack)];
    const languages = linked.languages[@min(1, linked.languages.len)..];
    assert(languages.len <= bundle_table.packs_max);
    for (packs, 0..) |*entry, index| {
        diagnostic.entry = @intCast(1 + index);
        if (index >= languages.len) return error.InvalidEntry;
        if (!std.meta.eql(entry.language, languages[index])) return error.InvalidEntry;
    }
    diagnostic.entry = null;
    if (packs.len != languages.len) return error.InvalidEntry;
}

/// The tool files are the cast's two or none, and read as the link reads them.
fn check_files(buffers: *const Buffers, first_file: u32, diagnostic: *Diagnostic) Fault!void {
    const files = buffers.files;
    if (files.len == 0) return;
    for (files, 0..) |*file, index| {
        diagnostic.entry = first_file + @as(u32, @intCast(index));
        if (index >= tool_paths.len) return error.InvalidToolFile;
        if (!std.mem.eql(u8, file.path, tool_paths[index])) return error.InvalidToolFile;
    }
    if (files.len != tool_paths.len) return error.InvalidToolFile;
    const copied: [tool_paths.len]story_files.File = .{
        .{ .path = files[0].path, .kind = .document, .bytes = files[0].bytes },
        .{ .path = files[1].path, .kind = .schema, .bytes = files[1].bytes },
    };
    const tool_file: story_tree.DataFile = .{
        .name = unit_strings.empty,
        .folder = 0,
        .document = 0,
        .schema = 1,
    };
    var found: kreate_data.Diagnostic = .{};
    var failed: u32 = 0;
    _ = story_data.read_file(&copied, tool_file, buffers.file, &found, &failed) catch {
        diagnostic.entry = first_file + failed;
        return error.InvalidToolFile;
    };
}
