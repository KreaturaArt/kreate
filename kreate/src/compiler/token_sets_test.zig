//! The parser decides by switches of its own, not by the sets of token_sets.zig that name what
//! may start a line. So every token is put at the start of a line of every block, and the parser
//! must report it there exactly when its set lacks it.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const tokenizer = @import("tokenizer.zig");
const ast = @import("ast.zig");
const token_sets = @import("token_sets.zig");
const parser_expressions = @import("parser_expressions.zig");
const parser_testing = @import("parser_testing.zig");
const Tag = tokenizer.Tag;
const TagSet = tokenizer.TagSet;

const Place = struct {
    /// What stands before the token. A token of the set may follow one of them; no other may
    /// follow the last.
    before: []const []const u8,
    set: TagSet,
    /// What ends the block or the expression before it, so an outer block reads it.
    outer: TagSet = .empty,
};

const cue = "area a\ncue c\n";

fn place_of(kind: anytype, before: []const []const u8) Place {
    const set = token_sets.line_start_of(kind);
    if (kind != .option) {
        const outer = token_sets.unended_closers_of(kind);
        return .{ .before = before, .set = set, .outer = outer };
    }
    // An option ends at whatever isn't its own, which its cue reads.
    const lines = token_sets.line_start_of(.cue);
    const outer = lines.unionWith(token_sets.unended_closers_of(.cue));
    return .{ .before = before, .set = set, .outer = outer };
}

const places = [_]Place{
    // A built-in right after the name would be the header's, and a cue's header has a word too.
    place_of(.area, &.{ "area a\n", cue ++ "end cue\n" }),
    // An `actor` line stands before the `var` lines, and tags and notes belong to the name.
    place_of(.character, &.{ "character c\n| C\n", "character c\n| C\nvar v = 1\n" }),
    place_of(.routine, &.{"routine r\nfinish\n"}),
    place_of(.function_table, &.{
        "function f\n", "function f\nif x: 1\n", "function f\nif x: 1\nelse: 1\n",
    }),
    place_of(.cue, &.{ cue, cue ++ "finish\n" }),
    place_of(.option, &.{cue ++ "do ? D\nneeds 1\n"}),
    place_of(.ask, &.{cue ++ "ask\n"}),
    .{ .before = &.{cue ++ "if x: "}, .set = token_sets.branch_row_start },
    .{ .before = &.{"var v = "}, .set = token_sets.operand_start },
    .{
        .before = &.{""},
        .set = token_sets.declaration_start.unionWith(.initMany(&.{
            // The story's tags and notes come first.
            .tag, .note,
        })),
    },
    .{ .before = &.{"on enter: a\n"}, .set = token_sets.declaration_start, .outer = .initMany(&.{
        .dot_name, .keyword_or,
    }) },
};

/// A token of this tag, as a file writes it.
fn spelling(tag: Tag) []const u8 {
    // An ask without an option is reported at the `ask`.
    if (tag == .keyword_ask) return "ask\ndo ? D\nend ask";
    if (tag.keyword()) |word| return word;
    return switch (tag) {
        .prose => "| text",
        .prompt => "? title",
        .tag => "# tag",
        .note => "/// note",
        .string => "\"string\"",
        .identifier => "name",
        .dot_name => ".name",
        .builtin => "@name()",
        .integer => "1",
        .float => "1.5",
        .paren_left => "(",
        .paren_right => ")",
        .bracket_left => "[",
        .bracket_right => "]",
        .comma => ",",
        .colon => ":",
        .equal => "=",
        .equal_equal => "==",
        .bang_equal => "!=",
        .less => "<",
        .less_equal => "<=",
        .greater => ">",
        .greater_equal => ">=",
        .plus => "+",
        .minus => "-",
        .star => "*",
        .slash => "/",
        .invalid => "$",
        else => unreachable,
    };
}

/// Whether the parser reports the token of this tag that follows `before`.
fn is_reported(before: []const u8, tag: Tag) !bool {
    var buffer: [256]u8 = undefined;
    const source = try std.fmt.bufPrint(&buffer, "{s}{s}", .{ before, spelling(tag) });
    var parser = try parser_testing.parser_for(source);
    _ = try parser.parse_file();
    const tree = parser.tree();
    const token = std.mem.findScalar(u32, tree.token_starts, @intCast(before.len)).?;
    assert(tree.token_tags[token] == tag);
    for (tree.errors) |failure| {
        // A block without its `end` is reported at its opener, or at this token if it is one.
        if (failure.token == token and failure.closer == ast.none) return true;
    }
    return false;
}

test "the parser takes a token at the start of a line exactly when its set has it" {
    for (places) |place| {
        for (std.enums.values(Tag)) |tag| {
            if (tag == .end_of_file) continue;
            errdefer std.debug.print("{t} after\n{s}\n", .{ tag, place.before[0] });
            if (place.set.contains(tag)) {
                var taken = false;
                for (place.before) |before| taken = taken or !try is_reported(before, tag);
                try testing.expect(taken);
                continue;
            }
            // An operator goes on the expression before it.
            const goes_on = parser_expressions.binary_tokens.contains(tag);
            if (goes_on or place.outer.contains(tag)) continue;
            try testing.expect(try is_reported(place.before[place.before.len - 1], tag));
        }
    }
}

test "two tokens tell an option's name from its first row" {
    for (std.enums.values(Tag)) |tag| {
        if (tag == .end_of_file or tag == .invalid) continue;
        var buffer: [128]u8 = undefined;
        const source = try std.fmt.bufPrint(&buffer, cue ++ "do name {s}", .{spelling(tag)});
        var parser = try parser_testing.parser_for(source);
        _ = try parser.parse_file();
        const tree = parser.tree();
        const keyword = std.mem.findScalar(Tag, tree.token_tags, .keyword_do).?;
        const option = for (tree.node_tags, tree.node_main_tokens, 0..) |node, main, index| {
            if (node == .option and main == keyword) break tree.node_data[index].lhs;
        } else unreachable;
        const has_name = tree.extra_data[option] != ast.none;
        try testing.expectEqual(!token_sets.path_row_continues.contains(tag), has_name);
    }
}
