//! The places of a story enum's items (spec §3.6.5, §11.3.4.2): a core that holds an item as
//! its place, a number, needs the enum's items in their order. A map's are its keys as
//! written, a marked union's its cases.

const std = @import("std");
const assert = std.debug.assert;
const document_module = @import("document.zig");
const Document = document_module.Document;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const type_table = @import("type_table.zig");

const none = schema_module.none;
const no_node = document_module.none;

/// A story enum's items in their order, for a decode whose own document and schema don't
/// hold them: `cards.ziggy`'s keys, for the cards `outcomes.ziggy` names.
pub const Items = struct { enum_name: []const u8, names: []const []const u8 };

/// The keys of a decoded map's `entries` in `buffer`, as long at least: an `Items`' names.
pub fn keys_of(entries: anytype, buffer: [][]const u8) []const []const u8 {
    comptime assert(type_table.kind_of(@TypeOf(entries)) == .entries);
    assert(entries.len <= buffer.len);
    for (entries, buffer[0..entries.len]) |entry, *key| key.* = entry.key;
    return buffer[0..entries.len];
}

/// Where a decode finds an enum's items.
const Source = union(enum) {
    /// The document's root is the enum's map.
    root,
    /// The root struct's field that is, a member of the schema.
    field: u32,
    /// The enum is a union of the schema, a declaration.
    cases: u32,
    given: []const []const u8,
};

/// shortcut: a keyed map deeper in the document than a field of its root struct isn't found,
/// and its items are given; search the whole schema if a story ever nests one.
fn source_of(schema: *const Schema, given: []const Items, enum_name: []const u8) ?Source {
    assert(enum_name.len > 0);
    if (names_map(schema.root_marker, enum_name)) return .root;
    const root = schema.types[schema.root_type];
    if (root.tag == .named and schema.declarations[root.child].kind == .@"struct") {
        const first = schema.declarations[root.child].first_member;
        for (schema.members_of(root.child), first..) |member, index| {
            if (names_map(member.marker, enum_name)) return .{ .field = @intCast(index) };
        }
    }
    for (schema.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"union" or declaration.marker.kind != .@"enum") continue;
        const name = schema.declaration_name(@intCast(index));
        if (std.mem.eql(u8, name, enum_name)) return .{ .cases = @intCast(index) };
    }
    for (given) |items| {
        if (std.mem.eql(u8, items.enum_name, enum_name)) return .{ .given = items.names };
    }
    return null;
}

fn names_map(marker: schema_module.Marker, enum_name: []const u8) bool {
    return marker.kind == .@"enum" and std.mem.eql(u8, marker.name, enum_name);
}

/// Whether a decode can tell the places of `enum_name`'s items.
pub fn are_known(schema: *const Schema, given: []const Items, enum_name: []const u8) bool {
    return source_of(schema, given, enum_name) != null;
}

/// The place of the item `name` among those of `enum_name`, whose items are known, or null.
pub fn place_of(
    document: *const Document,
    schema: *const Schema,
    given: []const Items,
    enum_name: []const u8,
    name: []const u8,
) ?u32 {
    switch (source_of(schema, given, enum_name).?) {
        .root => return key_place(document, Document.root, name),
        .field => |member| {
            const map = document.find_field(Document.root, schema.member_name(member));
            return if (map == no_node) null else key_place(document, map, name);
        },
        .cases => |declaration| {
            const member = schema.find_member(declaration, name) orelse return null;
            return member - schema.declarations[declaration].first_member;
        },
        .given => |names| {
            for (names, 0..) |other, place| {
                if (std.mem.eql(u8, other, name)) return @intCast(place);
            }
            return null;
        },
    }
}

/// The place of the key `name` in the map of node `map`; a `null` one has none.
fn key_place(document: *const Document, map: u32, name: []const u8) ?u32 {
    var child = document.node(map).first_child;
    var place: u32 = 0;
    while (child != no_node) : (child = document.node(child).next_sibling) {
        if (std.mem.eql(u8, document.entry_key(child), name)) return place;
        place += 1;
    }
    assert(place == document.node(map).child_count);
    return null;
}
