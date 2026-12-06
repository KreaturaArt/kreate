//! Package tests: load the language and parse sources with the tree-sitter runtime.
//!
//! The runtime's C API is declared by hand: only the few calls the tests need.

const std = @import("std");
const kreate = @import("tree-sitter-kreate");

const Parser = opaque {};
const Tree = opaque {};

const Node = extern struct {
    context: [4]u32,
    id: ?*const anyopaque,
    tree: ?*const Tree,
};

extern fn ts_language_abi_version(language: *const kreate.Language) callconv(.c) u32;
extern fn ts_parser_new() callconv(.c) ?*Parser;
extern fn ts_parser_delete(parser: *Parser) callconv(.c) void;
extern fn ts_parser_set_language(parser: *Parser, language: *const kreate.Language) callconv(.c) bool;
extern fn ts_parser_parse_string(
    parser: *Parser,
    old_tree: ?*const Tree,
    source: [*]const u8,
    length: u32,
) callconv(.c) ?*Tree;
extern fn ts_tree_delete(tree: *Tree) callconv(.c) void;
extern fn ts_tree_root_node(tree: *const Tree) callconv(.c) Node;
extern fn ts_node_has_error(node: Node) callconv(.c) bool;
extern fn ts_node_child_count(node: Node) callconv(.c) u32;

/// Parses `source` and reports whether the tree holds an ERROR or MISSING node.
fn parse_has_error(source: []const u8) !bool {
    std.debug.assert(source.len <= std.math.maxInt(u32));
    const parser = ts_parser_new() orelse return error.OutOfMemory;
    defer ts_parser_delete(parser);
    if (!ts_parser_set_language(parser, kreate.language())) return error.IncompatibleLanguage;

    const tree = ts_parser_parse_string(parser, null, source.ptr, @intCast(source.len)) orelse
        return error.ParseFailed;
    defer ts_tree_delete(tree);
    const root = ts_tree_root_node(tree);
    std.debug.assert(root.tree == tree);
    return ts_node_has_error(root);
}

test "the language has the expected ABI" {
    try std.testing.expectEqual(kreate.abi_version, ts_language_abi_version(kreate.language()));
}

test "comments and notes parse without errors" {
    try std.testing.expect(!try parse_has_error("// a comment\n/// a note\n//// also a comment\n"));
}

test "a reserved //! line is an error" {
    try std.testing.expect(try parse_has_error("//! reserved\n"));
}
