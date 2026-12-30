//! A Ziggy document as a tree that another is laid over (spec §10.1.7): a language's table over
//! the story's. A struct's fields and a map's entries are laid over by their names, and every
//! other value, an array too, as a whole. What the upper document doesn't have stays, and an
//! entry of a map that the lower one doesn't have is left out: its line in the story's table is
//! gone.
//!
//! Nothing is checked here: the document it is written as is, and `Writing.places` tells where
//! each of its lines came from.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");

const Document = kreate_data.document.Document;
const limits = core.limits;
pub const none = kreate_data.document.none;

pub const Kind = enum { @"struct", map, array, leaf };

pub const Node = struct {
    kind: Kind,
    /// Its field's name, or its entry's key with the escapes worked out; "" for an array's
    /// element and the root.
    name: []const u8 = "",
    /// The key as it is written, with its quotes; "" but for an entry's value.
    key: []const u8 = "",
    /// A leaf's value as it is written.
    text: []const u8 = "",
    /// Which document it is of, in the order they were laid over, and where it starts there.
    layer: u32,
    start: u32,
    first_child: u32 = none,
    last_child: u32 = none,
    next_sibling: u32 = none,
    /// Something of the upper document was laid over it, so a second of its name isn't.
    is_covered: bool = false,
    /// The unit of the catalogs whose translation it is (data_edit.zig), or `none`.
    unit: u32 = none,

    fn holds_names(node: *const Node) bool {
        return node.kind == .@"struct" or node.kind == .map;
    }
};

pub const Tree = struct {
    arena: Allocator,
    nodes: std.ArrayList(Node) = .empty,

    pub const root: u32 = 0;

    /// A document of the kind `kind` that has nothing, as the layer `layer`.
    pub fn empty(arena: Allocator, kind: Kind, layer: u32) Allocator.Error!Tree {
        assert(kind != .leaf);
        var tree: Tree = .{ .arena = arena };
        _ = try tree.add(.{ .kind = kind, .layer = layer, .start = 0 });
        return tree;
    }

    /// The tree of `document`, which it borrows, as the layer `layer`.
    pub fn of(arena: Allocator, document: *const Document, layer: u32) Allocator.Error!Tree {
        var tree: Tree = .{ .arena = arena };
        const places = try arena.alloc(u32, document.nodes.len);
        @memset(places, none);
        places[Document.root] = try tree.add(node_of(document, Document.root, layer));
        // A container's children follow it.
        for (document.nodes, 0..) |found, index| {
            const parent = places[index];
            // A field, an entry, or in a case's payload, which is a part of its leaf.
            if (parent == none or !found.tag.is_container()) continue;
            var child = found.first_child;
            while (child != none) : (child = document.node(child).next_sibling) {
                const has_name = found.tag != .array;
                const value = if (has_name) document.value(child) else child;
                assert(value > index and places[value] == none);
                var node = node_of(document, value, layer);
                switch (found.tag) {
                    .@"struct" => node.name = document.name(child),
                    .map => {
                        node.key = document.text(child);
                        const buffer = try arena.alloc(u8, node.key.len);
                        // A decoded string is no longer than it is written.
                        node.name = kreate_data.values.decode_string(
                            .string_escaped,
                            node.key,
                            buffer,
                        ) catch unreachable;
                    },
                    else => {},
                }
                places[value] = try tree.add(node);
                tree.append(parent, places[value]);
            }
        }
        assert(tree.nodes.items.len > 0);
        return tree;
    }

    fn node_of(document: *const Document, index: u32, layer: u32) Node {
        const found = document.node(index);
        const kind: Kind = switch (found.tag) {
            .@"struct" => .@"struct",
            .map => .map,
            .array => .array,
            else => .leaf,
        };
        return .{
            .kind = kind,
            .text = if (kind == .leaf) document.text(index) else "",
            .layer = layer,
            .start = found.start,
        };
    }

    pub fn add(tree: *Tree, node: Node) Allocator.Error!u32 {
        assert(tree.nodes.items.len < none);
        try tree.nodes.append(tree.arena, node);
        return @intCast(tree.nodes.items.len - 1);
    }

    /// Makes `child`, which has no siblings yet, the last of `parent`.
    pub fn append(tree: *Tree, parent: u32, child: u32) void {
        const nodes = tree.nodes.items;
        assert(parent != child and nodes[child].next_sibling == none);
        const last = nodes[parent].last_child;
        if (last == none) nodes[parent].first_child = child else nodes[last].next_sibling = child;
        nodes[parent].last_child = child;
    }

    /// The child of `parent` named `name`, or `none`.
    pub fn find(tree: *const Tree, parent: u32, name: []const u8) u32 {
        const nodes = tree.nodes.items;
        assert(nodes[parent].holds_names());
        var child = nodes[parent].first_child;
        while (child != none) : (child = nodes[child].next_sibling) {
            if (std.mem.eql(u8, nodes[child].name, name)) return child;
        }
        return none;
    }

    /// Lays `upper` over the tree.
    pub fn lay_over(tree: *Tree, upper: *const Tree) Allocator.Error!void {
        const offset: u32 = @intCast(tree.nodes.items.len);
        for (upper.nodes.items) |node| {
            var added = node;
            for ([_]*u32{ &added.first_child, &added.last_child, &added.next_sibling }) |link| {
                if (link.* != none) link.* += offset;
            }
            _ = try tree.add(added);
        }
        const Pair = struct { lower: u32, upper: u32 };
        var pairs: std.ArrayList(Pair) = .empty;
        try pairs.append(tree.arena, .{ .lower = root, .upper = offset + root });
        var next: u32 = 0;
        // Each node of `upper` is in one pair at most.
        while (next < pairs.items.len) : (next += 1) {
            assert(next < upper.nodes.items.len);
            const pair = pairs.items[next];
            const nodes = tree.nodes.items;
            const above = nodes[pair.upper];
            const below = &nodes[pair.lower];
            if (above.kind != below.kind or !above.holds_names()) {
                tree.replace(pair.lower, above);
                continue;
            }
            var child = above.first_child;
            while (child != none) {
                const following = nodes[child].next_sibling;
                nodes[child].next_sibling = none;
                defer child = following;
                const found = tree.find(pair.lower, nodes[child].name);
                if (found != none and !nodes[found].is_covered) {
                    nodes[found].is_covered = true;
                    try pairs.append(tree.arena, .{ .lower = found, .upper = child });
                } else if (found != none or above.kind == .@"struct") {
                    // One written twice, or a field that the lower one leaves out: the schema
                    // says whether it may.
                    nodes[child].is_covered = true;
                    tree.append(pair.lower, child);
                }
            }
        }
    }

    /// Puts the value `node` in the place of the one at `place`, which keeps its name.
    fn replace(tree: *Tree, place: u32, node: Node) void {
        const own = &tree.nodes.items[place];
        const before = own.*;
        own.* = node;
        own.name = before.name;
        own.key = before.key;
        own.next_sibling = before.next_sibling;
        own.is_covered = before.is_covered;
        assert(own.kind == node.kind);
    }

    /// The next layer is laid over what this one covered.
    pub fn uncover(tree: *Tree) void {
        assert(tree.nodes.items.len > 0);
        for (tree.nodes.items) |*node| node.is_covered = false;
    }
};

/// Where a line of the written document came from: the first one that starts at `line` or
/// before it, from the last.
pub const Place = struct { line: u32, node: u32 };

/// A tree written as a document, each value on a line of its own.
pub const Writing = struct {
    text: std.ArrayList(u8) = .empty,
    places: std.ArrayList(Place) = .empty,
    line: u32 = 1,

    const Open = struct { node: u32, child: u32 };

    pub fn of(tree: *const Tree) Allocator.Error!Writing {
        const arena = tree.arena;
        var writing: Writing = .{};
        var stack: core.BoundedStack(Open, limits.data_nesting_max) = .{};
        try writing.begin(tree, Tree.root, &stack);
        for (0..2 * tree.nodes.items.len) |_| {
            const open = stack.top() orelse break;
            if (open.child != none) {
                const child = open.child;
                open.child = tree.nodes.items[child].next_sibling;
                try writing.begin(tree, child, &stack);
                continue;
            }
            const kind = tree.nodes.items[stack.pop().?.node].kind;
            try writing.add(arena, if (kind == .array) "]" else "}");
            try writing.add(arena, if (stack.is_empty()) "\n" else ",\n");
        }
        assert(stack.is_empty());
        return writing;
    }

    fn begin(
        writing: *Writing,
        tree: *const Tree,
        place: u32,
        stack: *core.BoundedStack(Open, limits.data_nesting_max),
    ) Allocator.Error!void {
        const arena = tree.arena;
        const node = &tree.nodes.items[place];
        try writing.places.append(arena, .{ .line = writing.line, .node = place });
        if (node.key.len > 0) {
            try writing.add(arena, node.key);
            try writing.add(arena, ": ");
        } else if (node.name.len > 0) {
            try writing.add(arena, ".");
            try writing.add(arena, node.name);
            try writing.add(arena, " = ");
        }
        switch (node.kind) {
            .@"struct" => try writing.add(arena, ".{\n"),
            .map => try writing.add(arena, "{\n"),
            .array => try writing.add(arena, "[\n"),
            .leaf => {
                try writing.add(arena, node.text);
                // What follows a line of `\\` is a part of it.
                if (std.mem.startsWith(u8, node.text, "\\\\")) try writing.add(arena, "\n");
                try writing.add(arena, if (stack.is_empty()) "\n" else ",\n");
                return;
            },
        }
        // Each document nests no deeper, and one lies over the other level by level.
        stack.push(.{ .node = place, .child = node.first_child }) catch unreachable;
    }

    fn add(writing: *Writing, arena: Allocator, bytes: []const u8) Allocator.Error!void {
        assert(bytes.len > 0);
        try writing.text.appendSlice(arena, bytes);
        writing.line += @intCast(std.mem.count(u8, bytes, "\n"));
    }

    /// The node whose value the line `line` is of.
    pub fn node_at(writing: *const Writing, line: u32) u32 {
        assert(line > 0);
        var found = Tree.root;
        for (writing.places.items) |place| {
            if (place.line > line) break;
            found = place.node;
        }
        return found;
    }
};

const testing = std.testing;

fn tree_of(arena: Allocator, source: []const u8, layer: u32) !Tree {
    var diagnostic: kreate_data.Diagnostic = .{};
    const nodes = try arena.alloc(kreate_data.document.Node, source.len + 16);
    const document = try kreate_data.document.parse(source, nodes, "t.ziggy", &diagnostic);
    return .of(arena, &document, layer);
}

test "one document is laid over another by its names" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tree = try tree_of(arena,
        \\.lamp = .{ .article = "the", .gender = .n, .cases = ["lamp", "lamp's"] },
        \\.rest = { "a b": .{ .n = 1 }, "c": .{ .n = 2 } },
        \\.last = .round(.{ .n = 1 }),
        \\
    , 0);
    const upper = try tree_of(arena,
        \\.rest = { "gone": .{ .n = 9 }, "a\x20b": .{ .n = 3, .m = null } },
        \\.lamp = .{ .article =
        \\    \\die
        \\, .cases = ["Lampe"] },
        \\.last = .round(.{ .n = 2 }),
        \\
    , 1);
    try tree.lay_over(&upper);
    const writing: Writing = try .of(&tree);
    try testing.expectEqualStrings(
        \\.{
        \\.lamp = .{
        \\.article = \\die
        \\,
        \\.gender = .n,
        \\.cases = [
        \\"Lampe",
        \\],
        \\},
        \\.rest = {
        \\"a b": .{
        \\.n = 3,
        \\.m = null,
        \\},
        \\"c": .{
        \\.n = 2,
        \\},
        \\},
        \\.last = .round(.{ .n = 2 }),
        \\}
        \\
    , writing.text.items);
    // It reads again, and as it is.
    const again: Writing = try .of(&try tree_of(arena, writing.text.items, 0));
    try testing.expectEqualStrings(writing.text.items, again.text.items);
    try testing.expectEqual(0, tree.nodes.items[writing.node_at(5)].layer);
    const element = tree.nodes.items[writing.node_at(7)];
    try testing.expectEqual(1, element.layer);
    try testing.expectEqualStrings("\"Lampe\"", element.text);
}
