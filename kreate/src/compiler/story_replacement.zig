//! A document in the place of a data file's own while the story plays (spec §3.6.9): read
//! into memory of its own and checked against the file's schema and against the linked story,
//! which it can't change. Its items and paths for the host must be the story's; a map marked
//! `kreate: enum NAME` keeps its keys, in any order; and a map whose shipped keys are every
//! item of an enum still has them all, as the link counted on them (§3.6.2). It keeps every
//! text template as shipped (§3.6.11).

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const memory_carver = @import("memory_carver.zig");
const story_tree = @import("story_tree.zig");
const text_template = @import("text_template.zig");
const story_linked = @import("story_linked.zig");
const story_data = @import("story_data.zig");
const story_node_paths = @import("story_node_paths.zig");
const story_paths = @import("story_paths.zig");
const story_resolve = @import("story_resolve.zig");

const Carver = memory_carver.Carver;
const Linked = story_linked.Linked;
const Tree = story_tree.Tree;
const Read = story_data.Read;
const Document = kreate_data.document.Document;
const StoryName = kreate_data.StoryName;
const DeclarationKind = @import("unit.zig").DeclarationKind;
const no_node = kreate_data.document.none;

pub const Error = error{
    /// The document breaks its schema or the story: the diagnostic says where and why.
    DataInvalid,
};

const Buffers = struct {
    bytes: []u8,
    nodes: []kreate_data.document.Node,
    names: []StoryName,

    /// A node for each byte, and a few more: the densest document needs one for each two.
    fn carve(carver: *Carver, bytes: u32) Buffers {
        assert(bytes <= limits.data_file_bytes_max);
        const base = 16;
        const buffers: Buffers = .{
            .bytes = carver.take(u8, bytes),
            .nodes = carver.take(kreate_data.document.Node, bytes + base),
            .names = carver.take(StoryName, bytes + base),
        };
        assert(carver.counting or buffers.names.len == buffers.nodes.len);
        return buffers;
    }
};

/// The bytes of memory `read` needs for a document of `bytes` bytes. One over the limit of
/// §13.1 is refused before it is read.
pub fn memory_bytes(bytes: u64) u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, @intCast(@min(bytes, limits.data_file_bytes_max)));
    assert(carver.used > 0);
    return carver.used;
}

/// Reads `bytes` as the document of `linked`'s data file `data_file`, copied into `memory`,
/// `memory_bytes(bytes.len)` long, which what it gives points into, and into the schema.
pub fn read(
    linked: *const Linked,
    data_file: u32,
    bytes: []const u8,
    memory: []align(memory_carver.alignment_max) u8,
    diagnostic: *kreate_data.Diagnostic,
) Error!Read {
    assert(memory.len >= memory_bytes(bytes.len));
    const path = linked.files[linked.tree.data_files[data_file].document].path;
    if (bytes.len > limits.data_file_bytes_max) {
        diagnostic.set(path, "", 0, "larger than {d} bytes", .{limits.data_file_bytes_max});
        return error.DataInvalid;
    }
    var carver: Carver = .init(memory);
    const buffers: Buffers = .carve(&carver, @intCast(bytes.len));
    @memcpy(buffers.bytes, bytes);
    const document = kreate_data.document.parse(
        buffers.bytes,
        buffers.nodes,
        path,
        diagnostic,
    ) catch |failure| switch (failure) {
        error.DocumentInvalid => return error.DataInvalid,
        // Each node takes a byte at least.
        error.NodeBufferFull => unreachable,
    };
    return check_document(linked, data_file, &document, buffers.names, diagnostic);
}

/// `document`, read before, checked as the one of `linked`'s data file `data_file`, with its
/// names in `names`, as long as its nodes: a new linked story's, when it is reloaded.
pub fn check_document(
    linked: *const Linked,
    data_file: u32,
    document: *const Document,
    names: []StoryName,
    diagnostic: *kreate_data.Diagnostic,
) Error!Read {
    assert(names.len >= document.nodes.len);
    // A linked story's data files all read.
    const shipped = &linked.documents.reads[data_file].?;
    const path = linked.files[linked.tree.data_files[data_file].document].path;
    var result: Read = .{
        .schema = shipped.schema,
        .document = document.*,
        .found = .{ .items = names },
    };
    kreate_data.check_finding(document, &result.schema, path, diagnostic, &result.found) catch
        return error.DataInvalid;
    const check: Check = .{
        .linked = linked,
        .path = path,
        .shipped = shipped,
        .read = &result,
        .diagnostic = diagnostic,
    };
    for (result.found.list()) |name| try check.check_name(name);
    for (linked.documents.keyed_maps) |map| {
        if (map.data_file == data_file) try check.check_keys(map.enum_declaration);
    }
    try check.check_coverage();
    try check.check_templates();
    return result;
}

/// A replacement checked against the story.
const Check = struct {
    linked: *const Linked,
    path: []const u8,
    shipped: *const Read,
    read: *const Read,
    diagnostic: *kreate_data.Diagnostic,

    fn fail(
        check: *const Check,
        node: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{DataInvalid} {
        const document = &check.read.document;
        const start = document.node(node).start;
        check.diagnostic.set(check.path, document.source, start, format, arguments);
        return error.DataInvalid;
    }

    /// An item is one of its enum, and a path for the host names what its marker says.
    fn check_name(check: *const Check, name: StoryName) Error!void {
        const tree = &check.linked.tree;
        const document = &check.read.document;
        switch (name.kind) {
            // The link's rule: at run, the last form stands for one that is missing (§3.6.7).
            .plural, .template => {},
            .declared, .used => {
                const spelled = name.spelled(document);
                // The link found the enum the marker names.
                const enum_declaration = find_enum(tree, name.enum_name).?;
                if (is_item(tree, enum_declaration, spelled)) return;
                if (name.kind == .used) {
                    return check.fail(name.node, "'.{s}' is no item of '{s}'", .{
                        spelled,
                        name.enum_name,
                    });
                }
                return check.fail(
                    name.node,
                    "'{s}' is a new item of '{s}': a replacement keeps the shipped keys",
                    .{ spelled, name.enum_name },
                );
            },
            .area, .character => {
                var buffer: [limits.text_value_bytes_max]u8 = undefined;
                const text = name.path_text(document, &buffer);
                if (story_resolve.find_path(tree, text)) |target| {
                    const wanted: DeclarationKind = if (name.kind == .area) .area else .character;
                    if (target.kind == .declaration and
                        tree.declarations[target.index].kind == wanted) return;
                }
                return check.fail(name.node, "'{s}' names no {t}", .{ text, name.kind });
            },
        }
    }

    /// The keyed map of the enum has a key for each of its items, once. Each key is an item.
    fn check_keys(check: *const Check, enum_declaration: u32) Error!void {
        const tree = &check.linked.tree;
        const enum_name = tree.strings.get(tree.declarations[enum_declaration].name);
        if (check.missing_key(enum_declaration, enum_name)) |missing| {
            return check.fail(Document.root, "the map of '{s}' lacks its item '{s}'", .{
                enum_name,
                missing,
            });
        }
        var keys: u32 = 0;
        for (check.read.found.list()) |name| {
            if (name.kind != .declared) continue;
            keys += @intFromBool(std.mem.eql(u8, name.enum_name, enum_name));
        }
        const items = count_items(tree, enum_declaration);
        assert(keys >= items);
        // A second map with the same marker: an array may repeat what declares the enum.
        if (keys > items) {
            return check.fail(Document.root, "the items of '{s}' stand twice", .{enum_name});
        }
    }

    /// The first item of the enum that no key of its map spells.
    fn missing_key(check: *const Check, enum_declaration: u32, enum_name: []const u8) ?[]const u8 {
        const tree = &check.linked.tree;
        for (tree.declarations) |declaration| {
            if (declaration.kind != .item or declaration.scope != enum_declaration) continue;
            const item = tree.strings.get(declaration.name);
            const found = for (check.read.found.list()) |name| {
                if (name.kind != .declared) continue;
                if (!std.mem.eql(u8, name.enum_name, enum_name)) continue;
                if (std.mem.eql(u8, name.spelled(&check.read.document), item)) break true;
            } else false;
            if (!found) return item;
        }
        return null;
    }

    /// Each map that has an entry for every item of an enum as shipped still does, where the
    /// replacement has the map: `@field` with such an item as its key was proven to find one.
    fn check_coverage(check: *const Check) Error!void {
        const tree = &check.linked.tree;
        const shipped = &check.shipped.document;
        const document = &check.read.document;
        for (tree.declarations, 0..) |declaration, index| {
            if (declaration.kind != .@"enum") continue;
            const enum_declaration: u32 = @intCast(index);
            const items = count_items(tree, enum_declaration);
            if (items == 0) continue;
            for (shipped.nodes, 0..) |node, at| {
                if (node.tag != .map or node.child_count < items) continue;
                const map: u32 = @intCast(at);
                if (missing_item(tree, enum_declaration, shipped, map) != null) continue;
                const same = story_node_paths.find_place(shipped, map, check.read) orelse continue;
                if (document.node(same).tag != .map) continue;
                const item = missing_item(tree, enum_declaration, document, same) orelse continue;
                return check.fail(same, "this map lacks an entry '{s}': it has one for each " ++
                    "item of '{s}' as shipped", .{ item, tree.strings.get(declaration.name) });
            }
        }
    }

    /// Every text template is the shipped one, in the entries that hold one (§3.6.11): its
    /// translations hang on its text.
    fn check_templates(check: *const Check) Error!void {
        const rule = "a replacement keeps every text template as shipped";
        const document = &check.read.document;
        const shipped = &check.shipped.document;
        for (check.read.found.list()) |name| {
            if (name.kind != .template or !has_place(check.read, name.node)) continue;
            const field = check.read.schema.member_name(name.member);
            const same = story_node_paths.find_place(document, name.node, check.shipped);
            var buffers: [2][limits.text_value_bytes_max]u8 = undefined;
            const before = if (same) |node|
                text_template.text_at(shipped, node, &buffers[0])
            else
                null;
            if (before == null) {
                return check.fail(name.node, "'{s}' has none as shipped: " ++ rule, .{field});
            }
            const after = text_template.text_at(document, name.node, &buffers[1]).?;
            if (std.mem.eql(u8, before.?, after)) continue;
            return check.fail(name.node, "'{s}' differs: " ++ rule, .{field});
        }
        for (check.shipped.found.list()) |name| {
            if (name.kind != .template or !has_place(check.shipped, name.node)) continue;
            const same = story_node_paths.find_place(shipped, name.node, check.read);
            if (same != null and document.node(same.?).tag != .null) continue;
            var buffer: [limits.text_value_bytes_max]u8 = undefined;
            const text = text_template.text_at(shipped, name.node, &buffer).?;
            const message = "the text template \"{s}\" is gone: " ++ rule;
            return check.fail(Document.root, message, .{text});
        }
    }
};

/// Whether a path leads to `node`: none leads into a union's payload, so no host renders a
/// text template there.
fn has_place(place: *const Read, node: u32) bool {
    return story_node_paths.find_place(&place.document, node, place) != null;
}

/// The first item of the enum that is no key of `document`'s map at `map`, or null.
fn missing_item(
    tree: *const Tree,
    enum_declaration: u32,
    document: *const Document,
    map: u32,
) ?[]const u8 {
    assert(document.node(map).tag == .map);
    for (tree.declarations) |declaration| {
        if (declaration.kind != .item or declaration.scope != enum_declaration) continue;
        const item = tree.strings.get(declaration.name);
        if (story_paths.entry_value(document, map, item) == no_node) return item;
    }
    return null;
}

fn count_items(tree: *const Tree, enum_declaration: u32) u32 {
    var items: u32 = 0;
    for (tree.declarations) |declaration| {
        items += @intFromBool(declaration.kind == .item and
            declaration.scope == enum_declaration);
    }
    assert(items <= limits.items_per_enum_max);
    return items;
}

fn find_enum(tree: *const Tree, name: []const u8) ?u32 {
    const target = tree.find(.items, tree.find_string(name) orelse return null) orelse return null;
    if (target.kind != .declaration) return null;
    return if (tree.declarations[target.index].kind == .@"enum") target.index else null;
}

fn is_item(tree: *const Tree, enum_declaration: u32, name: []const u8) bool {
    const target = tree.find(.items, tree.find_string(name) orelse return false) orelse
        return false;
    if (target.kind != .declaration) return false;
    const declaration = tree.declarations[target.index];
    return declaration.kind == .item and declaration.scope == enum_declaration;
}
