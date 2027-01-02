//! The cast (spec §3.7.2, §12.2.5): how each character looks and sounds, and what a game adds to
//! its entry. The story never reads it, so it isn't in the linked story: the plugin reads the file.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const Document = kreate_data.document.Document;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Variant = godot.builtin.Variant;
const none = kreate_data.document.none;

const cast_path = "cast.ziggy";
/// The lists and structs in an entry, at most: one that a game adds has a few.
const containers_max = 256;
/// The bytes of a text in it, at most: a longer one reads as null.
const text_bytes_max = 4 * 1024;

pub const Cast = struct {
    document: ?Document = null,

    /// The cast among the story's `files`, which the link or the bundle's load
    /// has checked, or none.
    pub fn of(arena: Allocator, files: []const kreate.File) Allocator.Error!Cast {
        const file = for (files) |file| {
            if (std.mem.eql(u8, file.path, cast_path)) break file;
        } else return .{};
        // Each node takes a byte of the source.
        const nodes = try arena.alloc(kreate_data.document.Node, file.bytes.len + 1);
        var diagnostic: kreate_data.Diagnostic = .{};
        const parsed = kreate_data.document.parse(file.bytes, nodes, file.path, &diagnostic);
        return .{ .document = parsed catch unreachable };
    }

    /// The node of the entry of the character at the path `name`, or `none`.
    fn entry_of(cast: *const Cast, name: []const u8) u32 {
        const document = &(cast.document orelse return none);
        const root = document.node(Document.root);
        if (root.tag != .map) return none;
        var at = root.first_child;
        for (0..root.child_count) |_| {
            if (std.mem.eql(u8, document.entry_key(at), name)) return document.value(at);
            at = document.node(at).next_sibling;
        }
        return none;
    }
};

/// The entry of the character at the path `character` in the cast: `portrait`, `color`, `voice`,
/// `tones` and whatever fields the game's own schema adds. Empty for one without an entry.
pub fn get_cast(director: *KreateDirector, character: String) Dictionary {
    if (director.story_to_read("get_cast") == null) return .init();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(character, &buffer) orelse "";
    const cast = &director.playing.?.cast;
    const entry = cast.entry_of(name);
    if (entry == none) return .init();
    const document = &cast.document.?;
    if (document.node(entry).tag != .@"struct") return .init();
    return struct_of(document, entry);
}

/// A list or a struct that is still to be filled. Godot shares both, so it is in its place
/// already.
const Container = struct { node: u32, value: union(enum) { list: Array, fields: Dictionary } };

fn struct_of(document: *const Document, node: u32) Dictionary {
    var containers: [containers_max]Container = undefined;
    containers[0] = .{ .node = node, .value = .{ .fields = .init() } };
    var count: u32 = 1;
    for (0..containers_max) |index| {
        if (index == count) break;
        const container = &containers[index];
        const found = document.node(container.node);
        var child = found.first_child;
        for (0..found.child_count) |_| {
            fill(document, container, child, &containers, &count);
            child = document.node(child).next_sibling;
        }
        assert(child == none);
    }
    for (containers[1..count]) |*container| switch (container.value) {
        .list => |*list| list.deinit(),
        .fields => |*fields| fields.deinit(),
    };
    return containers[0].value.fields;
}

/// Puts the child `child` of `container` into it, and a list or struct on the list of those to
/// fill.
fn fill(
    document: *const Document,
    container: *Container,
    child: u32,
    containers: *[containers_max]Container,
    count: *u32,
) void {
    const held = switch (document.node(child).tag) {
        .field, .entry => document.value(child),
        else => child,
    };
    const tag = document.node(held).tag;
    const value: Variant = if (tag.is_container() and count.* < containers_max) nested: {
        containers[count.*] = .{ .node = held, .value = if (tag == .array)
            .{ .list = .init() }
        else
            .{ .fields = .init() } };
        count.* += 1;
        break :nested switch (containers[count.* - 1].value) {
            .list => |list| .init(Array, list),
            .fields => |fields| .init(Dictionary, fields),
        };
    } else scalar_of(document, held);
    defer value.deinit();
    switch (container.value) {
        .list => |*list| list.append(value),
        .fields => |*fields| {
            const key = if (document.node(child).tag == .field)
                document.name(child)
            else
                document.entry_key(child);
            var name = variants.string_of(key);
            defer name.deinit();
            const name_value: Variant = .init(String, name);
            defer name_value.deinit();
            _ = fields.set(name_value, value);
        },
    }
}

fn scalar_of(document: *const Document, node: u32) Variant {
    const span = document.text(node);
    const tag = document.node(node).tag;
    switch (tag) {
        .string, .string_escaped, .string_lines => {
            var buffer: [text_bytes_max]u8 = undefined;
            const text = kreate_data.values.decode_string(tag, span, &buffer) catch return .nil;
            var string = variants.string_of(text);
            defer string.deinit();
            return .init(String, string);
        },
        .integer => return .init(i64, kreate_data.values.parse_integer(span) orelse return .nil),
        .float => return .init(f64, kreate_data.values.parse_float(span)),
        .true => return .init(bool, true),
        .false => return .init(bool, false),
        .@"enum", .@"union" => {
            var name: StringName = .fromUtf8(document.name(node));
            defer name.deinit();
            return .init(StringName, name);
        },
        .null, .@"struct", .map, .array, .field, .entry => return .nil,
    }
}
