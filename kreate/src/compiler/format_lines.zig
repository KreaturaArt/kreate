//! Where the formatter (format.zig, spec §2.7) starts a line, and how deep: the tree says which
//! tokens start a declaration, a row, a header, an `also:`, an `else` or an `end`, and how many
//! blocks each is in. Nothing here looks at the spaces of the source.
//!
//! No function calls itself: a node's children lie below it in the tree, so a loop from the root
//! down meets every node after its parent, which gave it its depth.

const std = @import("std");
const assert = std.debug.assert;
const ast = @import("ast.zig");
const parser = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");
const Carver = @import("memory_carver.zig").Carver;
const Ast = ast.Ast;
const NodeIndex = ast.NodeIndex;
const TokenIndex = ast.TokenIndex;

/// How deep a line may stand: every block is one level, and what no block closes, an option's
/// rows and an `also:`, stands in one.
pub const depth_max = 2 * parser.nesting_max + 2;

/// How a file's token stands in its line.
pub const Place = packed struct(u8) {
    /// The blocks around a token that starts a line.
    depth: u7,
    /// Whether an `end` closes what the line opens.
    opens: bool,

    /// A token that goes on the line of the one before it.
    pub const continued: Place = .{ .depth = std.math.maxInt(u7), .opens = false };

    pub fn starts_line(place: Place) bool {
        return place != continued;
    }
};

comptime {
    assert(depth_max < Place.continued.depth);
}

pub const Buffers = struct {
    /// Each token's place, as long as the tree's tokens.
    places: []Place,
    /// Each node's first token.
    first_tokens: []TokenIndex,
    /// The depth of each node that starts a line, else `unplaced`.
    node_depths: []u8,

    pub fn carve(carver: *Carver, lengths: parser.BufferLengths) Buffers {
        assert(lengths.tokens > 0 and lengths.nodes > 0);
        const buffers: Buffers = .{
            .places = carver.take(Place, lengths.tokens),
            .first_tokens = carver.take(TokenIndex, lengths.nodes),
            .node_depths = carver.take(u8, lengths.nodes),
        };
        assert(carver.counting or buffers.places.len == lengths.tokens);
        return buffers;
    }
};

const unplaced: u8 = std.math.maxInt(u8);

/// The place of each token of the file, its `end_of_file` included. The tree has no errors.
pub fn place_tokens(tree: *const Ast, buffers: Buffers) []const Place {
    assert(tree.errors.len == 0);
    assert(tree.node_tags.len > 0 and tree.node_tags[0] == .root);
    const tokens_count = std.mem.indexOfScalar(tokenizer.Tag, tree.token_tags, .end_of_file).?;
    const nodes_count = tree.node_tags.len;
    find_first_tokens(tree, buffers.first_tokens[0..nodes_count]);
    const lines: Lines = .{
        .tree = tree,
        .places = buffers.places[0..tokens_count],
        .first_tokens = buffers.first_tokens[0..nodes_count],
        .node_depths = buffers.node_depths[0..nodes_count],
    };
    @memset(lines.places, .continued);
    @memset(lines.node_depths, unplaced);
    var file_children = tree.children(0);
    while (file_children.next()) |child| lines.place(child, 0);
    var node: NodeIndex = @intCast(nodes_count);
    while (node > 1) {
        node -= 1;
        if (lines.node_depths[node] != unplaced) lines.place_children(node);
    }
    place_ends(tree, lines.places);
    return lines.places;
}

/// The first token of each node, where its line may start. A row group's `else` and `also`, and an
/// `extern`, belong to no node.
fn find_first_tokens(tree: *const Ast, first_tokens: []TokenIndex) void {
    assert(first_tokens.len == tree.node_tags.len);
    for (first_tokens, 0..) |*first_token, index| {
        const node: NodeIndex = @intCast(index);
        first_token.* = tree.node_main_tokens[node];
        if (node == 0) continue;
        var children = tree.children(node);
        while (children.next()) |child| {
            assert(child < node);
            // The tokens of a line's inline heads follow the file's, so they are never first.
            first_token.* = @min(first_token.*, first_tokens[child]);
        }
    }
}

const Lines = struct {
    tree: *const Ast,
    places: []Place,
    first_tokens: []const TokenIndex,
    node_depths: []u8,

    fn start(lines: *const Lines, token: TokenIndex, depth: u8, opens: bool) void {
        assert(depth <= depth_max);
        assert(!lines.places[token].starts_line());
        lines.places[token] = .{ .depth = @intCast(depth), .opens = opens };
    }

    /// `node` starts a line, and `place_children` is to place what it holds.
    fn place(lines: *const Lines, node: NodeIndex, depth: u8) void {
        assert(lines.node_depths[node] == unplaced);
        const tree = lines.tree;
        var token = lines.first_tokens[node];
        const tag = tree.node_tags[node];
        // A text run's first line, or a group's first branch, starts where it does.
        if (tag == .function or tag == .function_table or tag == .routine) {
            if (token > 0 and tree.token_tags[token - 1] == .keyword_extern) token -= 1;
        }
        lines.start(token, depth, lines.is_closed_by_end(node));
        lines.node_depths[node] = depth;
    }

    fn is_closed_by_end(lines: *const Lines, node: NodeIndex) bool {
        return switch (lines.tree.node_tags[node]) {
            .area, .character, .cue, .ask, .function_table => true,
            // An extern routine without rows has no `end routine`.
            .routine => !lines.is_extern(node) or lines.count_header_notes(node) <
                lines.tree.list(lines.tree.node_data[node].rhs).len,
            else => false,
        };
    }

    fn is_extern(lines: *const Lines, routine: NodeIndex) bool {
        const token = lines.tree.node_main_tokens[routine];
        assert(lines.tree.token_tags[token] == .keyword_routine);
        return token > 0 and lines.tree.token_tags[token - 1] == .keyword_extern;
    }

    /// How many notes stand between an extern routine's header and its rows.
    fn count_header_notes(lines: *const Lines, routine: NodeIndex) u32 {
        assert(lines.tree.node_tags[routine] == .routine);
        if (!lines.is_extern(routine)) return 0;
        const rows = lines.tree.list(lines.tree.node_data[routine].rhs);
        for (rows, 0..) |row, count| {
            if (lines.tree.node_tags[row] != .note) return @intCast(count);
        }
        return @intCast(rows.len);
    }

    fn place_list(lines: *const Lines, nodes: []const NodeIndex, depth: u8) void {
        for (nodes) |node| lines.place(node, depth);
    }

    fn place_children(lines: *const Lines, node: NodeIndex) void {
        const tree = lines.tree;
        const depth = lines.node_depths[node];
        assert(depth <= depth_max);
        const data = tree.node_data[node];
        switch (tree.node_tags[node]) {
            .area, .character, .cue, .ask => lines.place_list(tree.list(data.lhs), depth + 1),
            .routine => {
                const rows = tree.list(data.rhs);
                const notes_count = lines.count_header_notes(node);
                lines.place_list(rows[0..notes_count], depth);
                lines.place_list(rows[notes_count..], depth + 1);
            },
            .option => {
                const title = tree.option_header(node).title;
                if (title != ast.none) lines.place_list(tree.list(title)[1..], depth + 1);
                lines.place_list(tree.list(data.rhs), depth + 1);
            },
            .function => lines.place_after_text(data.rhs, depth),
            .function_table => lines.place_arms(tree.list(data.rhs), depth + 1),
            .if_group, .variation => for (tree.list(data.lhs), 0..) |branch, index| {
                if (index > 0) lines.start(lines.branch_start(branch), depth, false);
                lines.place_branch_rows(tree.list(tree.node_data[branch].rhs), depth);
            },
            .refusal => lines.place_branch_rows(tree.list(data.lhs), depth),
            .text_run, .spoken => lines.place_after_text(node, depth),
            else => {},
        }
    }

    /// The tags and notes after a text line, and a text run's further lines, each on a line.
    fn place_after_text(lines: *const Lines, node: NodeIndex, depth: u8) void {
        assert(node > 0);
        const data = lines.tree.node_data[node];
        const list = switch (lines.tree.node_tags[node]) {
            .text_run => data.lhs,
            .spoken => data.rhs,
            else => return,
        };
        const texts = lines.tree.list(list);
        assert(texts.len > 0 and lines.tree.node_tags[texts[0]] == .prose);
        lines.place_list(texts[1..], depth);
    }

    fn place_arms(lines: *const Lines, arms: []const NodeIndex, depth: u8) void {
        assert(arms.len > 0);
        for (arms) |arm| {
            lines.start(lines.branch_start(arm), depth, false);
            lines.place_after_text(lines.tree.node_data[arm].rhs, depth);
        }
    }

    /// The `if` or `else` of a branch or a table's arm.
    fn branch_start(lines: *const Lines, branch: NodeIndex) TokenIndex {
        const tree = lines.tree;
        assert(tree.node_tags[branch] == .branch or tree.node_tags[branch] == .table_arm);
        const condition = tree.node_data[branch].lhs;
        const before = if (condition == ast.none)
            tree.node_main_tokens[branch]
        else
            lines.first_tokens[condition];
        const word = before - 1;
        if (condition == ast.none) {
            assert(tree.token_tags[word] == .keyword_else);
            return word;
        }
        assert(tree.token_tags[word] == .keyword_if);
        const is_else_if = word > 0 and tree.token_tags[word - 1] == .keyword_else;
        return if (is_else_if) word - 1 else word;
    }

    /// A branch's row goes on after its `:`, and each `also:` row is one level deeper.
    fn place_branch_rows(lines: *const Lines, rows: []const NodeIndex, depth: u8) void {
        assert(rows.len > 0);
        lines.place_after_text(rows[0], depth);
        for (rows[1..]) |row| {
            const also = lines.first_tokens[row] - 2;
            assert(lines.tree.token_tags[also] == .keyword_also);
            lines.start(also, depth + 1, false);
            lines.place_after_text(row, depth + 1);
        }
    }
};

/// Each `end` starts a line at the depth of what it closes.
fn place_ends(tree: *const Ast, places: []Place) void {
    assert(places.len < tree.token_tags.len);
    var open: [parser.nesting_max]u7 = undefined;
    var open_count: u32 = 0;
    for (places, tree.token_tags[0..places.len]) |*place, tag| {
        if (tag == .keyword_end) {
            assert(!place.starts_line());
            open_count -= 1;
            place.* = .{ .depth = open[open_count], .opens = false };
        } else if (place.opens) {
            open[open_count] = place.depth;
            open_count += 1;
        }
    }
    // Without errors every block is closed.
    assert(open_count == 0);
}
