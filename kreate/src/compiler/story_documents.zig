//! Every data file's schema and document, read once more after the tree, each into buffers of
//! its own, and kept for the rest of the link (M3.1.6): the paths into it, its paths for the
//! host, and later its values. Each enum a keyed map declares finds its map, and each of its
//! items the entry it keys (spec §3.6.2, §3.6.5).

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_data = @import("story_data.zig");
const story_files = @import("story_files.zig");
const story_tags = @import("story_tags.zig");

const schema_module = kreate_data.schema;
const Carver = memory_carver.Carver;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Read = story_data.Read;
const none = story_tree.none;

/// A map marked `kreate: enum NAME`, which declares the enum `NAME`.
pub const KeyedMap = extern struct {
    /// The enum, in the tree.
    enum_declaration: u32,
    data_file: u32,
    /// The schema type of its entries.
    entry_type: u32,
};

pub const Documents = struct {
    /// Each data file's, in the tree's order, or null for one that didn't read.
    reads: []const ?Read,
    keyed_maps: []const KeyedMap,
    /// The bytes of the data files' schemas and documents, then the tag schema's, copied:
    /// what the reads point into.
    bytes: []const u8,
    /// The tag schema (spec §3.7.3), which checks a tag with inline logic when it is
    /// delivered (§9.4.5), if the story has one.
    tag_schema: ?schema_module.Schema = null,

    /// The keyed map that declares the enum `enum_declaration`, if one does.
    pub fn keyed_map(documents: *const Documents, enum_declaration: u32) ?KeyedMap {
        assert(documents.keyed_maps.len <= limits.enums_max);
        for (documents.keyed_maps) |map| {
            if (map.enum_declaration == enum_declaration) return map;
        }
        return null;
    }

    /// The keyed map that declares the enum named `enum_name`, if one does.
    pub fn map_named(
        documents: *const Documents,
        tree: *const Tree,
        enum_name: []const u8,
    ) ?KeyedMap {
        for (documents.keyed_maps) |map| {
            const found = tree.strings.get(tree.declarations[map.enum_declaration].name);
            if (std.mem.eql(u8, found, enum_name)) return map;
        }
        return null;
    }

    /// The value of the entry `map` keys with `name`, if it has one.
    pub fn entry(
        documents: *const Documents,
        tree: *const Tree,
        map: KeyedMap,
        name: []const u8,
    ) ?u32 {
        return entry_in(&documents.reads[map.data_file].?, tree, map, name);
    }

    /// The same in `map_read`, the map's file as it is or as another document has it.
    pub fn entry_in(
        map_read: *const Read,
        tree: *const Tree,
        map: KeyedMap,
        name: []const u8,
    ) ?u32 {
        assert(map.enum_declaration < tree.declarations.len);
        const enum_name = tree.strings.get(tree.declarations[map.enum_declaration].name);
        for (map_read.found.list()) |found| {
            if (found.kind != .declared) continue;
            if (!std.mem.eql(u8, found.enum_name, enum_name)) continue;
            if (!std.mem.eql(u8, found.spelled(&map_read.document), name)) continue;
            return map_read.document.value(found.node);
        }
        return null;
    }
};

const Buffers = struct {
    reads: []?Read,
    keyed_maps: []KeyedMap,
    /// Each data file's own, as long as its longer file.
    files: []story_data.Buffers,
    bytes: []u8,
    /// The tag schema's, if the story has one.
    tag_schema: ?schema_module.Buffers,

    fn carve(carver: *Carver, imported: *const Imported, tree: *const Tree) Buffers {
        const count: u32 = @intCast(tree.data_files.len);
        const files = imported.listing.files;
        const tags = story_data.find_file(files, story_tags.path);
        const buffers: Buffers = .{
            .reads = carver.take(?Read, count),
            .keyed_maps = carver.take(KeyedMap, limits.enums_max),
            .files = carver.take(story_data.Buffers, count),
            .bytes = carver.take(u8, data_bytes_of(imported, tree)),
            .tag_schema = if (tags) |index|
                story_data.carve_schema(carver, @intCast(files[index].bytes.len))
            else
                null,
        };
        for (tree.data_files, 0..) |data_file, index| {
            const schema_bytes = files[data_file.schema].bytes.len;
            const bytes = @max(schema_bytes, files[data_file.document].bytes.len);
            const file_buffers: story_data.Buffers = .carve(carver, @intCast(bytes));
            if (!carver.counting) buffers.files[index] = file_buffers;
        }
        assert(carver.counting or buffers.reads.len == count);
        return buffers;
    }
};

/// The bytes of the schemas and documents of `tree`'s data files that read, and of the tag
/// schema.
fn data_bytes_of(imported: *const Imported, tree: *const Tree) u32 {
    const files = imported.listing.files;
    var bytes: u32 = 0;
    for (tree.data_files) |data_file| {
        if (!data_file.read) continue;
        bytes += @intCast(files[data_file.schema].bytes.len + files[data_file.document].bytes.len);
    }
    if (story_data.find_file(files, story_tags.path)) |index| {
        bytes += @intCast(files[index].bytes.len);
    }
    assert(bytes <= limits.file_bytes_max * (2 * tree.data_files.len + 1));
    return bytes;
}

/// The bytes of memory `read` needs.
pub fn memory_bytes(imported: *const Imported, tree: *const Tree) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, imported, tree);
    assert(carver.used > 0);
    return carver.used;
}

/// At least `memory_bytes` for any tree of `imported`: a data file for each document, each
/// as long as the document or the longest schema, before the tree pairs them.
pub fn memory_bytes_max(imported: *const Imported) u64 {
    const files = imported.listing.files;
    var documents: u32 = 0;
    var schema_bytes_max: u32 = 0;
    for (files) |file| {
        documents += @intFromBool(file.kind == .document);
        if (file.kind != .schema) continue;
        schema_bytes_max = @max(schema_bytes_max, @as(u32, @intCast(file.bytes.len)));
    }
    var data_bytes: u64 = 0;
    for (files) |file| {
        if (file.kind != .script) data_bytes += file.bytes.len;
    }
    var carver: Carver = .counting_only;
    _ = carver.take(?Read, documents);
    _ = carver.take(KeyedMap, limits.enums_max);
    _ = carver.take(story_data.Buffers, documents);
    _ = carver.take(u8, data_bytes);
    if (story_data.find_file(files, story_tags.path)) |index| {
        _ = story_data.carve_schema(&carver, @intCast(files[index].bytes.len));
    }
    for (files) |file| {
        if (file.kind != .document) continue;
        const bytes = @max(schema_bytes_max, @as(u32, @intCast(file.bytes.len)));
        _ = story_data.Buffers.carve(&carver, bytes);
    }
    assert(carver.used >= memory_bytes_empty());
    return carver.used;
}

fn memory_bytes_empty() u64 {
    var carver: Carver = .counting_only;
    _ = carver.take(KeyedMap, limits.enums_max);
    return carver.used;
}

/// Reads each data file of `tree` that read before, in `memory`, `memory_bytes` long.
pub fn read(
    imported: *const Imported,
    tree: *const Tree,
    memory: []align(memory_carver.alignment_max) u8,
) Documents {
    assert(memory.len >= memory_bytes(imported, tree));
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, imported, tree);
    const files = imported.listing.files;
    var bytes: u32 = 0;
    for (tree.data_files, buffers.reads, buffers.files) |data_file, *slot, file_buffers| {
        slot.* = null;
        if (!data_file.read) continue;
        // The story keeps its own copy of the data (spec §11.3.4), which the read points into.
        var copied: [2]story_files.File = .{ files[data_file.schema], files[data_file.document] };
        for (&copied) |*file| {
            const copy = buffers.bytes[bytes..][0..file.bytes.len];
            @memcpy(copy, file.bytes);
            file.bytes = copy;
            bytes += @intCast(copy.len);
        }
        var local = data_file;
        local.schema = 0;
        local.document = 1;
        var diagnostic: kreate_data.Diagnostic = .{};
        var failed: u32 = none;
        // The same bytes read before, so they read again.
        slot.* = story_data.read_file(&copied, local, file_buffers, &diagnostic, &failed) catch
            unreachable;
    }
    const tag_schema = read_tag_schema(files, buffers, bytes);
    var keyed_maps: u32 = 0;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum" or declaration.origin != .data_map) continue;
        assert(keyed_maps < buffers.keyed_maps.len);
        buffers.keyed_maps[keyed_maps] = keyed_map_of(tree, buffers.reads, @intCast(index));
        keyed_maps += 1;
    }
    return .{
        .reads = buffers.reads,
        .keyed_maps = buffers.keyed_maps[0..keyed_maps],
        .bytes = buffers.bytes,
        .tag_schema = tag_schema,
    };
}

/// The tag schema, copied to the end of `buffers.bytes`, from `start` on. One that doesn't
/// read or isn't a tag schema is null: story_tools.zig reports it, and the story doesn't link.
fn read_tag_schema(
    files: []const story_files.File,
    buffers: Buffers,
    start: u32,
) ?schema_module.Schema {
    const schema_buffers = buffers.tag_schema orelse {
        assert(start == buffers.bytes.len);
        return null;
    };
    const file = files[story_data.find_file(files, story_tags.path).?];
    const copy = buffers.bytes[start..];
    @memcpy(copy, file.bytes);
    return parse_tag_schema(copy, schema_buffers) catch null;
}

/// The tag schema in `bytes`, a linked story's own copy: any other bytes are refused.
pub fn parse_tag_schema(
    bytes: []const u8,
    buffers: schema_module.Buffers,
) error{TagSchemaInvalid}!schema_module.Schema {
    var diagnostic: kreate_data.Diagnostic = .{};
    const parsed = schema_module.parse(bytes, buffers, story_tags.path, false, &diagnostic);
    const schema = parsed catch return error.TagSchemaInvalid;
    if (!story_tags.is_tag_schema(&schema)) return error.TagSchemaInvalid;
    return schema;
}

/// The map that declares the enum at `enum_declaration`: the root, or a field so marked.
fn keyed_map_of(tree: *const Tree, reads: []const ?Read, enum_declaration: u32) KeyedMap {
    const declaration = tree.declarations[enum_declaration];
    const name = tree.strings.get(declaration.name);
    for (tree.data_files, reads, 0..) |data_file, maybe_read, index| {
        if (data_file.document != declaration.file) continue;
        // A keyed map's enum comes from a document that read.
        const schema = &maybe_read.?.schema;
        const map_type = if (is_enum_marker(schema.root_marker, name))
            schema.root_type
        else for (schema.members) |member| {
            if (is_enum_marker(member.marker, name)) break member.type;
        } else unreachable;
        assert(schema.types[map_type].tag == .map);
        return .{
            .enum_declaration = enum_declaration,
            .data_file = @intCast(index),
            .entry_type = schema.types[map_type].child,
        };
    }
    unreachable;
}

fn is_enum_marker(marker: kreate_data.schema.Marker, name: []const u8) bool {
    return marker.kind == .@"enum" and std.mem.eql(u8, marker.name, name);
}
