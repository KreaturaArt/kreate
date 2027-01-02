//! A mod as one file (spec §10.2.8, §11.4.8, docs/bundle_format.md): a data pack
//! (data_pack.zig) for each language that the texts of its data files are translated to, and
//! nothing else. `kreate build --mod` writes it, and a host loads it beside the data files that
//! the mod brings. `load` trusts nothing, as mods come from anywhere.
//!
//! A deflated pack is unpacked into the memory of the load, which `memory_bytes` counts.

const std = @import("std");
const assert = std.debug.assert;
const bundle_deflate = @import("bundle_deflate.zig");
const bundle_table = @import("bundle_table.zig");
const bundle_write = @import("bundle_write.zig");
const data_pack = @import("data_pack.zig");
const memory_carver = @import("memory_carver.zig");

const Carver = memory_carver.Carver;
const DataPack = data_pack.DataPack;
const Entry = bundle_table.Entry;
const Table = bundle_table.Table;
const packs_max = bundle_table.packs_max;

pub const Diagnostic = bundle_table.Diagnostic;

/// `load`'s faults: the bundle's own, then those of a pack in it, which a diagnostic names.
pub const Fault = bundle_table.Fault || bundle_deflate.Fault || data_pack.Fault;

/// What a mod's bundle holds.
pub const Parts = struct {
    /// One for each language that has one, in the manifest's order.
    packs: []const data_pack.Parts,
    /// What `deflate` gave for the rest, or empty for a bundle whose every entry is stored.
    deflated: bundle_write.Deflated = &.{},

    fn contents(parts: *const Parts) bundle_write.Contents {
        assert(parts.packs.len > 0);
        assert(parts.packs.len <= packs_max);
        var result: bundle_write.Contents = .{ .kind = .mod, .deflated = parts.deflated };
        for (parts.packs) |*pack| result.add(.{ .data_pack = pack });
        return result;
    }
};

/// Whether `parts` keep to a bundle's limits (spec §13.1): only then are they written.
pub fn fits_limits(parts: *const Parts) bool {
    return bundle_write.fits_limits(&parts.contents());
}

/// The entries of `parts` deflated, in memory of `arena`: what `Parts.deflated` takes.
pub fn deflate(
    arena: std.mem.Allocator,
    parts: *const Parts,
) std.mem.Allocator.Error!bundle_write.Deflated {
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

/// How much memory each pack takes.
const Sizes = struct {
    packs: [packs_max]u64,
    count: u32,
    /// What the longest deflated pack unpacks into, one after the other.
    unpacked: u64,

    fn of_table(table: *const Table, diagnostic: *Diagnostic) Fault!Sizes {
        const entries = table.entries();
        var sizes: Sizes = .{ .packs = undefined, .count = table.count, .unpacked = 0 };
        for (entries, sizes.packs[0..entries.len], 0..) |*entry, *bytes, index| {
            diagnostic.entry = @intCast(index);
            bytes.* = try pack_needs(table, entry);
            if (!entry.is_deflated()) continue;
            sizes.unpacked = @max(sizes.unpacked, bundle_deflate.unpacked_bytes(entry.bytes));
        }
        diagnostic.entry = null;
        return sizes;
    }
};

/// What the load of the pack `entry` takes: of a deflated one, as much is unpacked as says it.
fn pack_needs(table: *const Table, entry: *const Entry) Fault!u64 {
    const stored = table.stored_of(entry);
    if (!entry.is_deflated()) return data_pack.load_memory_bytes(stored);
    var unpacking: bundle_deflate.Unpacking = undefined;
    const reader = unpacking.start(stored);
    return data_pack.load_needs(reader, entry.bytes) catch |fault| switch (fault) {
        error.ReadFailed, error.EndOfStream => error.InvalidDeflate,
        else => |other| other,
    };
}

/// What a load fills.
const Buffers = struct {
    packs: []DataPack,
    pointers: []*const DataPack,
    /// Each deflated pack is unpacked here, and its load copies it.
    unpacked: []u8,
    /// Each pack's memory is cut from here, in order.
    packs_memory: Carver,

    fn carve(carver: *Carver, sizes: *const Sizes) Buffers {
        assert(sizes.count > 0);
        var buffers: Buffers = undefined;
        buffers.packs = carver.take(DataPack, sizes.count);
        buffers.pointers = carver.take(*const DataPack, sizes.count);
        buffers.unpacked = carver.take(u8, sizes.unpacked);
        buffers.packs_memory = carver.*;
        for (sizes.packs[0..sizes.count]) |bytes| _ = carver.take_aligned_bytes(bytes);
        return buffers;
    }

    /// The bytes of the pack `entry`: of a deflated one, until the next is read.
    fn bytes_of(buffers: *const Buffers, table: *const Table, entry: *const Entry) ![]const u8 {
        const stored = table.stored_of(entry);
        if (!entry.is_deflated()) return stored;
        const room: usize = @intCast(bundle_deflate.unpacked_bytes(entry.bytes));
        return bundle_deflate.unpack(stored, buffers.unpacked[0..room], entry.bytes);
    }
};

fn memory_bytes_of(sizes: *const Sizes) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, sizes);
    assert(carver.used > 0);
    return carver.used;
}

/// A mod's bundle, loaded. It borrows the memory it was loaded into, and not its bytes.
pub const ModBundle = struct {
    /// What `Story.translate_data` takes, for each data file of the mod: one of each language
    /// that has one, in the manifest's order.
    packs: []const *const DataPack,

    /// The bytes of memory `load` needs for the bundle `bytes`, once its header, its table and
    /// each pack's counts are checked. A fault of an entry names it in `diagnostic`.
    pub fn memory_bytes(bytes: []const u8, diagnostic: ?*Diagnostic) Fault!u64 {
        var own: Diagnostic = .{};
        const told = diagnostic orelse &own;
        const table = try bundle_table.read(bytes, .mod, told);
        const sizes: Sizes = try .of_table(&table, told);
        return memory_bytes_of(&sizes);
    }

    /// Loads a mod's bundle read from anywhere into `memory`, `memory_bytes(bytes)` long. What
    /// isn't one is a named fault, and one of an entry names it in `diagnostic`. What a text
    /// is in its file is checked when the packs are given to the story.
    pub fn load(
        bytes: []const u8,
        memory: []align(memory_carver.alignment_max) u8,
        diagnostic: ?*Diagnostic,
    ) Fault!ModBundle {
        var own: Diagnostic = .{};
        const told = diagnostic orelse &own;
        const table = try bundle_table.read(bytes, .mod, told);
        const sizes: Sizes = try .of_table(&table, told);
        assert(memory.len >= memory_bytes_of(&sizes));
        var carver: Carver = .init(memory);
        var buffers: Buffers = .carve(&carver, &sizes);
        for (table.entries(), buffers.packs, 0..) |*entry, *pack, index| {
            told.entry = @intCast(index);
            const pack_memory = buffers.packs_memory.take_aligned_bytes(sizes.packs[index]);
            const pack_bytes = try buffers.bytes_of(&table, entry);
            pack.* = try load_pack(pack_bytes, pack_memory);
            if (!std.meta.eql(pack.parts.languages[0], entry.language)) return error.InvalidEntry;
            buffers.pointers[index] = pack;
        }
        told.entry = null;
        return .{ .packs = buffers.pointers };
    }
};

const load_pack = data_pack.load;
