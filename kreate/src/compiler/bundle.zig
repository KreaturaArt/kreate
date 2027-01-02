//! A story as one file (spec §11.4.8, docs/bundle_format.md): the linked story, its language
//! packs and the tool files that a host reads. The bundle is a container: each entry is an
//! image with a version and checks of its own, and bundle_table.zig has the header and the
//! table that hold them together.
//!
//! `load` trusts nothing, as the loads of the images don't. A stored tool file is read where
//! it stands, so the bundle's bytes stay as long as the story plays. A deflated entry is
//! unpacked into the memory of the load, which `memory_bytes` counts.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const bundle_deflate = @import("bundle_deflate.zig");
const bundle_table = @import("bundle_table.zig");
const bundle_write = @import("bundle_write.zig");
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

pub const Diagnostic = bundle_table.Diagnostic;

/// `load`'s faults: the bundle's own, then those of the images in it. A diagnostic that names
/// an entry tells a fault of that entry from one of the bundle's.
pub const Fault = bundle_table.Fault || bundle_deflate.Fault || pack_image.Fault || error{
    /// A tool file that no host reads, a document without its schema or a schema without its
    /// document, or one that doesn't read as the link reads it.
    InvalidToolFile,
};

/// The tool files of a bundle, in its order: the cast's, both or none.
const tool_paths = [limits.bundle_tool_files_max][]const u8{
    story_templates.cast.path,
    story_templates.cast.path ++ "-schema",
};

/// Those of `files`, a story's, that go into its bundle, in memory of `arena`.
pub fn tool_files(
    arena: std.mem.Allocator,
    files: []const story_files.File,
) std.mem.Allocator.Error![]const File {
    var found: std.ArrayList(File) = .empty;
    for (tool_paths) |path| {
        for (files) |*file| {
            if (!std.mem.eql(u8, file.path, path)) continue;
            try found.append(arena, .{ .path = file.path, .bytes = file.bytes });
        }
    }
    assert(found.items.len <= tool_paths.len);
    // A story may have the schema without a document yet, and then it has no cast.
    return if (found.items.len == tool_paths.len) found.items else &.{};
}

/// What a story's bundle holds.
pub const Parts = struct {
    linked: *const Linked,
    /// One for each of the story's languages but the first, its source, in their order.
    packs: []const pack_image.Parts,
    /// The cast and its schema, if the story has one.
    files: []const File,
    /// What `deflate` gave for the rest, or empty for a bundle whose every entry is stored.
    deflated: Deflated = &.{},

    fn contents(parts: *const Parts) bundle_write.Contents {
        parts.assert_whole();
        var result: bundle_write.Contents = .{ .kind = .story, .deflated = parts.deflated };
        result.add(.{ .linked_story = parts.linked });
        for (parts.packs) |*pack| result.add(.{ .language_pack = pack });
        for (parts.files) |*file| result.add(.{ .tool_file = file });
        return result;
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

pub const Deflated = bundle_write.Deflated;

/// Whether `parts` keep to a bundle's limits (spec §13.1): only then are they written.
pub fn fits_limits(parts: *const Parts) bool {
    return bundle_write.fits_limits(&parts.contents());
}

/// The entries of `parts` deflated, in memory of `arena`: what `Parts.deflated` takes. An
/// entry that deflate makes no smaller is stored.
pub fn deflate(arena: std.mem.Allocator, parts: *const Parts) std.mem.Allocator.Error!Deflated {
    assert(parts.deflated.len == 0);
    return bundle_write.deflate(arena, &parts.contents());
}

/// The bundle's size in bytes, as `write` writes it.
pub fn image_bytes(parts: *const Parts) u64 {
    return bundle_write.image_bytes(&parts.contents());
}

/// Writes `parts`, which `fits_limits`, as a bundle. The same parts always give the same
/// bytes.
pub fn write(parts: *const Parts, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    return bundle_write.write(&parts.contents(), writer);
}

/// How much memory each entry takes, by its place among its kind.
const Sizes = struct {
    linked: u64,
    packs: [bundle_table.packs_max]u64,
    packs_count: u32,
    files_count: u32,
    /// The longest tool file.
    file_bytes: u32,
    /// What the longest deflated image unpacks into, one after the other.
    image_bytes: u64,
    /// What the deflated tool files unpack into: they stay.
    files_bytes: u64,

    fn of_table(table: *const Table, diagnostic: *Diagnostic) Fault!Sizes {
        const entries = table.entries();
        var sizes: Sizes = .{
            .linked = 0,
            .packs = undefined,
            .packs_count = table.count_of(.language_pack),
            .files_count = table.count_of(.tool_file),
            .file_bytes = 0,
            .image_bytes = 0,
            .files_bytes = 0,
        };
        assert(1 + sizes.packs_count + sizes.files_count == entries.len);
        diagnostic.entry = 0;
        const needs = try linked_needs(table, &entries[0]);
        sizes.linked = needs.memory_bytes;
        for (entries, 0..) |*entry, index| {
            diagnostic.entry = @intCast(index);
            const unpacked = if (entry.is_deflated())
                bundle_deflate.unpacked_bytes(entry.bytes)
            else
                0;
            if (entry.kind_of() == .tool_file) {
                sizes.file_bytes = @max(sizes.file_bytes, entry.bytes);
                sizes.files_bytes += unpacked;
                continue;
            }
            sizes.image_bytes = @max(sizes.image_bytes, unpacked);
            if (index == 0) continue;
            sizes.packs[index - 1] = try pack_needs(table, entry, &needs.packed_counts);
        }
        diagnostic.entry = null;
        return sizes;
    }
};

/// What the load of the linked story `entry` takes: of a deflated one, as much is unpacked as
/// says it.
fn linked_needs(table: *const Table, entry: *const Entry) Fault!linked_image.Needs {
    const stored = table.stored_of(entry);
    if (!entry.is_deflated()) return .{
        .memory_bytes = try linked_image.load_memory_bytes(stored),
        .packed_counts = try .of_image(stored),
    };
    var unpacking: bundle_deflate.Unpacking = undefined;
    const reader = unpacking.start(stored);
    return linked_image.load_needs(reader, entry.bytes) catch |fault| switch (fault) {
        error.ReadFailed, error.EndOfStream => error.InvalidDeflate,
        else => |other| other,
    };
}

fn pack_needs(
    table: *const Table,
    entry: *const Entry,
    story: *const linked_image.PackedCounts,
) Fault!u64 {
    const stored = table.stored_of(entry);
    if (!entry.is_deflated()) return pack_image.load_memory_bytes_by(story, stored);
    var unpacking: bundle_deflate.Unpacking = undefined;
    const reader = unpacking.start(stored);
    return pack_image.load_needs(story, reader, entry.bytes) catch |fault| switch (fault) {
        error.ReadFailed, error.EndOfStream => error.InvalidDeflate,
        else => |other| other,
    };
}

/// What a load fills.
const Buffers = struct {
    linked: []Linked,
    packs: []Pack,
    files: []File,
    linked_memory: []align(memory_carver.alignment_max) u8,
    /// Reads the tool files again.
    file: story_data.Buffers,
    /// Each deflated image is unpacked here, and its load copies it.
    image: []u8,
    /// Each deflated tool file is unpacked into the next of these.
    files_memory: []u8,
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
        buffers.image = carver.take(u8, sizes.image_bytes);
        buffers.files_memory = carver.take(u8, sizes.files_bytes);
        buffers.packs_memory = carver.*;
        for (sizes.packs[0..sizes.packs_count]) |bytes| _ = carver.take_aligned_bytes(bytes);
        return buffers;
    }

    /// The bytes of the image `entry`: of a deflated one, until the next is read.
    fn image_of(buffers: *const Buffers, table: *const Table, entry: *const Entry) ![]const u8 {
        assert(entry.kind_of() != .tool_file);
        const stored = table.stored_of(entry);
        if (!entry.is_deflated()) return stored;
        const room: usize = @intCast(bundle_deflate.unpacked_bytes(entry.bytes));
        return bundle_deflate.unpack(stored, buffers.image[0..room], entry.bytes);
    }

    /// The bytes of the tool file `entry`.
    fn file_of(buffers: *Buffers, table: *const Table, entry: *const Entry) ![]const u8 {
        assert(entry.kind_of() == .tool_file);
        const stored = table.stored_of(entry);
        if (!entry.is_deflated()) return stored;
        const room: usize = @intCast(bundle_deflate.unpacked_bytes(entry.bytes));
        const own = buffers.files_memory[0..room];
        buffers.files_memory = buffers.files_memory[room..];
        return bundle_deflate.unpack(stored, own, entry.bytes);
    }
};

fn memory_bytes_of(sizes: *const Sizes) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, sizes);
    assert(carver.used > sizes.linked);
    return carver.used;
}

/// A story's bundle, loaded. It borrows the memory it was loaded into, and the bundle's bytes.
/// A dev build makes one of the story it linked itself: `kreate.Packs.bundle`.
pub const Bundle = struct {
    linked: *const Linked,
    /// One for each of the story's languages but the first, its source, in their order.
    packs: []const Pack = &.{},
    /// The tool files, by path: the cast's document and its schema, or none.
    files: []const File = &.{},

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
    const story = try buffers.image_of(&table, &entries[0]);
    const linked = &buffers.linked[0];
    linked.* = switch (trust) {
        .checked => try linked_image.load(story, buffers.linked_memory),
        .trusted => try linked_image.load_trusted(story, buffers.linked_memory),
    };
    try check_languages(&table, linked, diagnostic);
    for (buffers.packs, entries[1..][0..buffers.packs.len], 0..) |*pack, *entry, index| {
        diagnostic.entry = @intCast(1 + index);
        const pack_memory = buffers.packs_memory.take_aligned_bytes(sizes.packs[index]);
        const pack_bytes = try buffers.image_of(&table, entry);
        pack.* = switch (trust) {
            .checked => try pack_image.load(linked, pack_bytes, pack_memory),
            .trusted => try pack_image.load_trusted(linked, pack_bytes, pack_memory),
        };
        if (!std.meta.eql(pack.parts.languages[0], entry.language)) return error.InvalidEntry;
    }
    const first_file = 1 + buffers.packs.len;
    for (buffers.files, entries[first_file..], first_file..) |*file, *entry, index| {
        diagnostic.entry = @intCast(index);
        file.* = .{ .path = table.name_of(entry), .bytes = try buffers.file_of(&table, entry) };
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
