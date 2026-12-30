//! A language's data file with the values that a translation brings (spec §10.1.7): `Edit`
//! puts each at its place in the file's tree (data_tree.zig), and `write` writes the tree as a
//! file that people may read, in the story's order: what fits a line stands on one, but each
//! entry of a map has its own.
//!
//! An array is laid over the story's as a whole, so one that gets a value has in its other
//! places what stood there: the story's, or that of the language it falls back on.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kreate_data = @import("kreate_data");
const data_tree = @import("data_tree.zig");
const grammar_units = @import("grammar_units.zig");

const Kind = data_tree.Kind;
const Node = data_tree.Node;
const Step = grammar_units.Step;
const Tree = data_tree.Tree;
const limits = core.limits;
const none = data_tree.none;
const root = Tree.root;

pub const Edit = struct {
    /// The language's.
    tree: *Tree,
    /// The story's.
    source: *const Tree,
    /// What the file is laid over: the story's, or what another language makes of it.
    base: *const Tree,

    /// Puts the value written as `text` at the end of `last`'s steps, that of `unit`.
    pub fn set(edit: *Edit, last: ?*const Step, text: []const u8, unit: u32) Allocator.Error!void {
        assert(text.len > 0);
        var steps: core.BoundedStack(*const Step, limits.data_nesting_max) = .{};
        var maybe_step = last;
        while (maybe_step) |step| : (maybe_step = step.parent) {
            // The story's document nests no deeper.
            steps.push(step) catch unreachable;
        }
        var place = root;
        var below: Below = .{ .edit = edit };
        while (steps.pop()) |step| {
            try edit.open(place, &below, step);
            place = try edit.child_at(place, &below, step);
            below = .{
                .edit = edit,
                .base_place = find_child(edit.base, below.base_place, step),
                .source_place = find_child(edit.source, below.source_place, step),
            };
        }
        const node = &edit.tree.nodes.items[place];
        node.kind = .leaf;
        node.text = text;
        node.unit = unit;
        node.first_child = none;
        node.last_child = none;
    }

    /// What stands under a place of the file, `none` where a document doesn't have it.
    const Below = struct {
        edit: *const Edit,
        base_place: u32 = root,
        source_place: u32 = root,

        const Element = struct { tree: *const Tree, node: u32 };

        /// The element that an array there has at `index`, or null.
        fn element_at(below: *const Below, index: u32) ?Element {
            const step: Step = .{ .parent = null, .kind = .element, .index = index };
            const edit = below.edit;
            const base = find_child(edit.base, below.base_place, &step);
            if (base != none) return .{ .tree = edit.base, .node = base };
            const own = find_child(edit.source, below.source_place, &step);
            return if (own != none) .{ .tree = edit.source, .node = own } else null;
        }
    };

    /// Makes the node at `place` one that `step` goes into.
    fn open(
        edit: *Edit,
        place: u32,
        below: *const Below,
        step: *const Step,
    ) Allocator.Error!void {
        const kind: Kind = switch (step.kind) {
            .field => .@"struct",
            .entry => .map,
            .element => .array,
        };
        const node = &edit.tree.nodes.items[place];
        if (node.kind == kind) return;
        node.kind = kind;
        node.text = "";
        node.first_child = none;
        node.last_child = none;
        if (kind != .array) return;
        for (0..edit.base.nodes.items.len + edit.source.nodes.items.len) |index| {
            const element = below.element_at(@intCast(index)) orelse break;
            try edit.copy(place, element);
        }
    }

    /// The node that `step` goes to from the one at `place`, made if it isn't there.
    fn child_at(
        edit: *Edit,
        place: u32,
        below: *const Below,
        step: *const Step,
    ) Allocator.Error!u32 {
        const found = find_child(edit.tree, place, step);
        if (found != none) return found;
        if (step.kind != .element) {
            const added = try edit.tree.add(.{
                .kind = .leaf,
                .name = step.name,
                .key = step.key,
                .layer = edit.tree.nodes.items[place].layer,
                .start = edit.tree.nodes.items[place].start,
            });
            edit.tree.append(place, added);
            return added;
        }
        // A unit is an element of the story's.
        for (0..step.index + 1) |index| {
            const element: Step = .{ .parent = null, .kind = .element, .index = @intCast(index) };
            if (find_child(edit.tree, place, &element) != none) continue;
            try edit.copy(place, below.element_at(element.index).?);
        }
        const added = find_child(edit.tree, place, step);
        assert(added != none);
        return added;
    }

    /// Adds a copy of `element`, with all it holds, to the children of `parent`.
    fn copy(edit: *Edit, parent: u32, element: Below.Element) Allocator.Error!void {
        const nodes = element.tree.nodes.items;
        const arena = edit.tree.arena;
        const Pair = struct { parent: u32, from: u32 };
        var pairs: std.ArrayList(Pair) = .empty;
        try pairs.append(arena, .{ .parent = parent, .from = element.node });
        var next: u32 = 0;
        while (next < pairs.items.len) : (next += 1) {
            assert(next < nodes.len);
            const pair = pairs.items[next];
            var node = nodes[pair.from];
            var child = node.first_child;
            node.first_child = none;
            node.last_child = none;
            node.next_sibling = none;
            const added = try edit.tree.add(node);
            edit.tree.append(pair.parent, added);
            while (child != none) : (child = nodes[child].next_sibling) {
                try pairs.append(arena, .{ .parent = added, .from = child });
            }
        }
    }

    /// Puts what has a name in the story's order, what the story leaves out last, and drops
    /// the entries of maps that the story doesn't have. Gives whether there were any.
    pub fn arrange(edit: *Edit) Allocator.Error!bool {
        const arena = edit.tree.arena;
        const Pair = struct { own: u32, source: u32 };
        var pairs: std.ArrayList(Pair) = .empty;
        try pairs.append(arena, .{ .own = root, .source = root });
        var has_dropped = false;
        var next: u32 = 0;
        while (next < pairs.items.len) : (next += 1) {
            assert(next < edit.source.nodes.items.len);
            const pair = pairs.items[next];
            const kind = edit.tree.nodes.items[pair.own].kind;
            if (kind == .leaf or kind != edit.source.nodes.items[pair.source].kind) continue;
            if (kind != .array) has_dropped = edit.reorder(pair.own, pair.source) or has_dropped;
            var index: u32 = 0;
            var child = edit.source.nodes.items[pair.source].first_child;
            while (child != none) : (index += 1) {
                const node = &edit.source.nodes.items[child];
                const step: Step = .{
                    .parent = null,
                    .kind = if (kind == .array) .element else .field,
                    .name = node.name,
                    .index = index,
                };
                const own = find_child(edit.tree, pair.own, &step);
                if (own != none) try pairs.append(arena, .{ .own = own, .source = child });
                child = node.next_sibling;
            }
        }
        return has_dropped;
    }

    fn reorder(edit: *Edit, place: u32, source_place: u32) bool {
        const nodes = edit.tree.nodes.items;
        const parent = &nodes[place];
        var kept = parent.first_child;
        parent.first_child = none;
        parent.last_child = none;
        var source_child = edit.source.nodes.items[source_place].first_child;
        while (source_child != none) {
            const source_node = &edit.source.nodes.items[source_child];
            source_child = source_node.next_sibling;
            // Takes the child of its name out of those that are left.
            var link = &kept;
            while (link.* != none) : (link = &nodes[link.*].next_sibling) {
                const child = link.*;
                if (!std.mem.eql(u8, nodes[child].name, source_node.name)) continue;
                link.* = nodes[child].next_sibling;
                nodes[child].next_sibling = none;
                edit.tree.append(place, child);
                break;
            }
        }
        if (parent.kind == .map) return kept != none;
        while (kept != none) {
            const child = kept;
            kept = nodes[child].next_sibling;
            nodes[child].next_sibling = none;
            edit.tree.append(place, child);
        }
        return false;
    }
};

/// The node that `step` goes to from the one at `place`, or `none`.
fn find_child(tree: *const Tree, place: u32, step: *const Step) u32 {
    if (place == none) return none;
    const nodes = tree.nodes.items;
    const parent = &nodes[place];
    if (step.kind != .element) {
        if (parent.kind != .@"struct" and parent.kind != .map) return none;
        return tree.find(place, step.name);
    }
    if (parent.kind != .array) return none;
    var child = parent.first_child;
    for (0..step.index) |_| {
        if (child == none) return none;
        child = nodes[child].next_sibling;
    }
    return child;
}

/// The value at the end of `last`'s steps in `tree`, as it is written, or null when it has
/// none there.
pub fn value_at(tree: *const Tree, last: ?*const Step) ?[]const u8 {
    var steps: core.BoundedStack(*const Step, limits.data_nesting_max) = .{};
    var maybe_step = last;
    while (maybe_step) |step| : (maybe_step = step.parent) steps.push(step) catch unreachable;
    var place = root;
    while (steps.pop()) |step| {
        place = find_child(tree, place, step);
        if (place == none) return null;
    }
    const node = &tree.nodes.items[place];
    return if (node.kind == .leaf) node.text else null;
}

/// The comments that `source` starts with, before its data.
pub fn heading_of(source: []const u8) []const u8 {
    var end: usize = 0;
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        const text = std.mem.trim(u8, line, " \t\r");
        if (text.len > 0 and !std.mem.startsWith(u8, text, "//")) break;
        if (text.len > 0) end = @min(line.ptr - source.ptr + line.len + 1, source.len);
    }
    assert(end <= source.len);
    return source[0..end];
}

/// Whether `source` has no data.
pub fn has_only_comments(source: []const u8) bool {
    const rest = source[heading_of(source).len..];
    return std.mem.trim(u8, rest, " \t\r\n").len == 0;
}

/// Whether `source` has a comment after its data starts.
pub fn has_inner_comments(source: []const u8) bool {
    var tokenizer: kreate_data.tokenizer.Tokenizer = .init(source);
    var end: u32 = @intCast(heading_of(source).len);
    for (0..source.len + 1) |_| {
        const token = tokenizer.next();
        assert(token.start >= end);
        if (std.mem.indexOf(u8, source[end..token.start], "//") != null) return true;
        if (token.tag == .end_of_file) return false;
        end = token.end;
    }
    unreachable;
}

const columns_max = 100;
const indent_columns = 4;

/// Writes `tree` as a file, under `heading`.
pub fn write(
    tree: *const Tree,
    heading: []const u8,
    writer: *std.Io.Writer,
) (Allocator.Error || std.Io.Writer.Error)!void {
    try writer.writeAll(heading);
    if (heading.len > 0 and heading[heading.len - 1] != '\n') try writer.writeByte('\n');
    var printer: Printer = .{
        .nodes = tree.nodes.items,
        .widths = try widths_of(tree),
        .writer = writer,
    };
    try printer.run();
}

/// What each node takes on one line, without its name; one that can't stand on one is wider
/// than a line.
fn widths_of(tree: *const Tree) Allocator.Error![]const u32 {
    const nodes = tree.nodes.items;
    const widths = try tree.arena.alloc(u32, nodes.len);
    @memset(widths, 0);
    var order: std.ArrayList(u32) = .empty;
    try order.append(tree.arena, root);
    var next: u32 = 0;
    while (next < order.items.len) : (next += 1) {
        assert(next < nodes.len);
        var child = nodes[order.items[next]].first_child;
        while (child != none) : (child = nodes[child].next_sibling) {
            try order.append(tree.arena, child);
        }
    }
    // Each child is after its parent.
    while (next > 0) {
        next -= 1;
        const node = &nodes[order.items[next]];
        const width = &widths[order.items[next]];
        if (node.kind == .leaf) {
            const has_lines = std.mem.startsWith(u8, node.text, "\\\\");
            const count = std.unicode.utf8CountCodepoints(node.text) catch unreachable;
            width.* = if (has_lines) columns_max + 1 else @intCast(count);
            continue;
        }
        if (node.kind == .map and node.first_child != none) {
            width.* = columns_max + 1;
            continue;
        }
        width.* = @intCast(open_text(node.kind).len + 1);
        if (node.kind != .array and node.first_child != none) width.* += 2;
        var child = node.first_child;
        while (child != none) : (child = nodes[child].next_sibling) {
            width.* +|= name_width(&nodes[child]) +| widths[child];
            if (nodes[child].next_sibling != none) width.* +|= 2;
        }
    }
    return widths;
}

fn open_text(kind: Kind) []const u8 {
    return switch (kind) {
        .@"struct" => ".{",
        .map => "{",
        .array => "[",
        .leaf => unreachable,
    };
}

/// Of `.name = ` or `"key": `.
fn name_width(node: *const Node) u32 {
    const count = std.unicode.utf8CountCodepoints(node.key) catch unreachable;
    if (node.key.len > 0) return @intCast(count + 2);
    return if (node.name.len > 0) @intCast(node.name.len + 4) else 0;
}

const Printer = struct {
    nodes: []const Node,
    widths: []const u32,
    writer: *std.Io.Writer,
    stack: core.BoundedStack(Open, limits.data_nesting_max) = .{},

    /// A container that is being written.
    const Open = struct {
        node: u32,
        child: u32,
        /// The columns before each of its children, and of its end.
        indent: u32,
        end_indent: u32,
        is_on_line: bool,
        /// The whole document, whose fields need no braces.
        is_bare: bool = false,
    };

    fn run(printer: *Printer) std.Io.Writer.Error!void {
        const top = &printer.nodes[root];
        if (top.kind == .@"struct" and top.first_child != none) {
            printer.push(.{
                .node = root,
                .child = top.first_child,
                .indent = 0,
                .end_indent = 0,
                .is_on_line = false,
                .is_bare = true,
            });
        } else {
            try printer.begin(root, 0, top.first_child == none);
        }
        for (0..2 * printer.nodes.len) |_| {
            const open = printer.stack.top() orelse break;
            if (open.child == none) {
                try printer.end(open);
                continue;
            }
            const child = open.child;
            open.child = printer.nodes[child].next_sibling;
            if (!open.is_on_line) try printer.writer.splatByteAll(' ', open.indent);
            try printer.begin(child, open.indent, open.is_on_line);
        }
        assert(printer.stack.is_empty());
    }

    fn push(printer: *Printer, open: Open) void {
        // A document nests no deeper.
        printer.stack.push(open) catch unreachable;
    }

    /// Writes the node `place` with its name; of a container that isn't empty, the start.
    fn begin(
        printer: *Printer,
        place: u32,
        indent: u32,
        is_on_line: bool,
    ) std.Io.Writer.Error!void {
        const writer = printer.writer;
        const node = &printer.nodes[place];
        const has_lines = std.mem.startsWith(u8, node.text, "\\\\");
        if (node.key.len > 0) {
            try writer.print("{s}:", .{node.key});
        } else if (node.name.len > 0) {
            try writer.print(".{s} =", .{node.name});
        }
        if (node.name.len + node.key.len > 0 and !has_lines) try writer.writeByte(' ');
        if (node.kind == .leaf) {
            if (has_lines) {
                try printer.write_lines(node, indent);
            } else {
                try writer.writeAll(node.text);
            }
            return printer.separate(place);
        }
        try writer.writeAll(open_text(node.kind));
        if (node.first_child == none) {
            try writer.writeAll(if (node.kind == .array) "]" else "}");
            return printer.separate(place);
        }
        // With the comma that follows it.
        const width = indent +| name_width(node) +| printer.widths[place] +| 1;
        const fits = is_on_line or (place != root and width <= columns_max);
        if (!fits) try writer.writeByte('\n') else if (node.kind != .array) {
            try writer.writeByte(' ');
        }
        printer.push(.{
            .node = place,
            .child = node.first_child,
            .indent = indent + indent_columns,
            .end_indent = indent,
            .is_on_line = fits,
        });
    }

    fn end(printer: *Printer, open: *const Open) std.Io.Writer.Error!void {
        const writer = printer.writer;
        const done = open.*;
        _ = printer.stack.pop();
        if (done.is_bare) return;
        const kind = printer.nodes[done.node].kind;
        if (!done.is_on_line) {
            try writer.splatByteAll(' ', done.end_indent);
        } else if (kind != .array) {
            try writer.writeByte(' ');
        }
        try writer.writeAll(if (kind == .array) "]" else "}");
        try printer.separate(done.node);
    }

    /// What follows the node `place`, which is written.
    fn separate(printer: *Printer, place: u32) std.Io.Writer.Error!void {
        const open = printer.stack.top() orelse return printer.writer.writeByte('\n');
        assert(open.node != place);
        if (!open.is_on_line) return printer.writer.writeAll(",\n");
        if (open.child != none) try printer.writer.writeAll(", ");
    }

    /// The lines of a `\\` string, and the start of the line that its comma stands on.
    fn write_lines(printer: *Printer, node: *const Node, indent: u32) std.Io.Writer.Error!void {
        const writer = printer.writer;
        try writer.writeByte('\n');
        var lines = std.mem.tokenizeScalar(u8, node.text, '\n');
        while (lines.next()) |line| {
            const text = std.mem.trim(u8, line, " \t\r");
            if (text.len == 0) continue;
            assert(std.mem.startsWith(u8, text, "\\\\"));
            try writer.splatByteAll(' ', indent + indent_columns);
            try writer.print("{s}\n", .{std.mem.trimStart(u8, line, " \t")});
        }
        try writer.splatByteAll(' ', indent);
    }
};
