//! Package tests: load the language, compile the queries and parse sources with the
//! tree-sitter runtime.
//!
//! The runtime's C API is declared by hand: only the few calls the tests need.

const std = @import("std");
const kreate = @import("tree-sitter-kreate");
const samples = @import("samples");

const Parser = opaque {};
const Tree = opaque {};
const Query = opaque {};
const QueryCursor = opaque {};

const Node = extern struct {
    context: [4]u32,
    id: ?*const anyopaque,
    tree: ?*const Tree,
};

const QueryCapture = extern struct {
    node: Node,
    index: u32,
};

const QueryMatch = extern struct {
    id: u32,
    pattern_index: u16,
    capture_count: u16,
    captures: [*]const QueryCapture,
};

extern fn ts_language_abi_version(language: *const kreate.Language) callconv(.c) u32;
extern fn ts_parser_new() callconv(.c) ?*Parser;
extern fn ts_parser_delete(parser: *Parser) callconv(.c) void;
extern fn ts_parser_set_language(
    parser: *Parser,
    language: *const kreate.Language,
) callconv(.c) bool;
extern fn ts_parser_parse_string(
    parser: *Parser,
    old_tree: ?*const Tree,
    source: [*]const u8,
    length: u32,
) callconv(.c) ?*Tree;
extern fn ts_tree_delete(tree: *Tree) callconv(.c) void;
extern fn ts_tree_root_node(tree: *const Tree) callconv(.c) Node;
extern fn ts_node_has_error(node: Node) callconv(.c) bool;
extern fn ts_node_start_byte(node: Node) callconv(.c) u32;
extern fn ts_node_end_byte(node: Node) callconv(.c) u32;
extern fn ts_query_new(
    language: *const kreate.Language,
    source: [*]const u8,
    length: u32,
    error_offset: *u32,
    error_type: *u32,
) callconv(.c) ?*Query;
extern fn ts_query_delete(query: *Query) callconv(.c) void;
extern fn ts_query_capture_count(query: *const Query) callconv(.c) u32;
extern fn ts_query_cursor_new() callconv(.c) ?*QueryCursor;
extern fn ts_query_cursor_delete(cursor: *QueryCursor) callconv(.c) void;
extern fn ts_query_cursor_exec(
    cursor: *QueryCursor,
    query: *const Query,
    node: Node,
) callconv(.c) void;
extern fn ts_query_cursor_next_capture(
    cursor: *QueryCursor,
    match: *QueryMatch,
    capture_index: *u32,
) callconv(.c) bool;

/// Nodes that mark an error without being an ERROR or MISSING node.
const unclosed_query = "[(unclosed_inline) (unclosed_block)] @unclosed";

/// At most this many captures are checked per source; 00_showcase.krt has about 300.
const captures_max: u32 = 100_000;

/// A parsed source. `deinit` frees the tree and the parser.
const Parsed = struct {
    parser: *Parser,
    tree: *Tree,

    fn init(source: []const u8) !Parsed {
        std.debug.assert(source.len <= std.math.maxInt(u32));
        const parser = ts_parser_new() orelse return error.OutOfMemory;
        errdefer ts_parser_delete(parser);
        if (!ts_parser_set_language(parser, kreate.language())) return error.IncompatibleLanguage;
        const tree = ts_parser_parse_string(parser, null, source.ptr, @intCast(source.len)) orelse
            return error.ParseFailed;
        return .{ .parser = parser, .tree = tree };
    }

    fn deinit(parsed: Parsed) void {
        ts_tree_delete(parsed.tree);
        ts_parser_delete(parsed.parser);
    }

    fn root(parsed: Parsed) Node {
        const node = ts_tree_root_node(parsed.tree);
        std.debug.assert(node.tree == parsed.tree);
        return node;
    }
};

fn query_new(source: []const u8) !*Query {
    std.debug.assert(source.len <= std.math.maxInt(u32));
    var error_offset: u32 = 0;
    var error_type: u32 = 0;
    const query = ts_query_new(
        kreate.language(),
        source.ptr,
        @intCast(source.len),
        &error_offset,
        &error_type,
    ) orelse {
        std.debug.print("query error {d} at byte {d}\n", .{ error_type, error_offset });
        return error.InvalidQuery;
    };
    std.debug.assert(error_type == 0);
    return query;
}

/// Whether `source` parses with an ERROR, MISSING, `unclosed_inline` or `unclosed_block` node.
fn has_error(source: []const u8) !bool {
    const parsed = try Parsed.init(source);
    defer parsed.deinit();
    if (ts_node_has_error(parsed.root())) return true;

    const query = try query_new(unclosed_query);
    defer ts_query_delete(query);
    const cursor = ts_query_cursor_new() orelse return error.OutOfMemory;
    defer ts_query_cursor_delete(cursor);
    ts_query_cursor_exec(cursor, query, parsed.root());
    var match: QueryMatch = undefined;
    var capture_index: u32 = 0;
    return ts_query_cursor_next_capture(cursor, &match, &capture_index);
}

/// Fails when a highlight capture lies inside or across another one (dvui drops those).
/// Several captures of one node are fine: the last pattern wins.
fn expect_flat_captures(source: []const u8) !void {
    const parsed = try Parsed.init(source);
    defer parsed.deinit();
    const query = try query_new(kreate.queries.highlights);
    defer ts_query_delete(query);
    const cursor = ts_query_cursor_new() orelse return error.OutOfMemory;
    defer ts_query_cursor_delete(cursor);
    ts_query_cursor_exec(cursor, query, parsed.root());

    var previous_start: u32 = 0;
    var previous_end: u32 = 0;
    var captures: u32 = 0;
    var match: QueryMatch = undefined;
    var capture_index: u32 = 0;
    while (ts_query_cursor_next_capture(cursor, &match, &capture_index)) {
        captures += 1;
        if (captures > captures_max) return error.TooManyCaptures;
        const node = match.captures[capture_index].node;
        const start = ts_node_start_byte(node);
        const end = ts_node_end_byte(node);
        std.debug.assert(start <= end);
        if (start == previous_start and end == previous_end) continue;
        if (start < previous_end) {
            std.debug.print("capture {d}..{d} overlaps {d}..{d}\n", .{
                start, end, previous_start, previous_end,
            });
            return error.OverlappingCaptures;
        }
        previous_start = start;
        previous_end = end;
    }
    try std.testing.expect(captures > 0);
}

test "the language has the expected ABI" {
    try std.testing.expectEqual(kreate.abi_version, ts_language_abi_version(kreate.language()));
}

test "every query compiles" {
    const sources = [_][]const u8{
        kreate.queries.highlights, kreate.queries.locals,  kreate.queries.tags,
        kreate.queries.folds,      kreate.queries.indents, kreate.queries.textobjects,
    };
    for (sources) |source| {
        const query = try query_new(source);
        defer ts_query_delete(query);
        try std.testing.expect(ts_query_capture_count(query) > 0);
    }
}

test "comments and notes parse without errors" {
    try std.testing.expect(!try has_error("// a comment\n/// a note\n//// also a comment\n"));
}

test "a reserved //! line is an error" {
    try std.testing.expect(try has_error("//! reserved\n"));
}

test "a CRLF line end is a line end" {
    try std.testing.expect(!try has_error("var x = 1\r\n// a comment\r\nvar y = 2\r\n"));
}

test "a bare carriage return is an error" {
    try std.testing.expect(try has_error("var x\r= 1\n"));
}

test "a tab inside text is an error" {
    try std.testing.expect(try has_error("function f = | a\tb\n"));
}

// Here, not in test/corpus: the tree-sitter CLI reads corpus files as UTF-8.
test "invalid UTF-8 is an error everywhere" {
    const sources = [_][]const u8{
        "// a\xffb\nvar x = 1\n",
        "/// a\xffb\nvar x = 1\n",
        "var x = \"a\xffb\"\n",
        "var @\"a\xffb\" = 1\n",
        "var x = .@\"a\xffb\"\n",
        "function f = | a\xffb\n",
        "function f = | {a\xff}\n",
        "# a\xffb\n",
        "area a\ncue b\ndo ? a\xffb\nend cue\nend area\n",
        "var x\xff = 1\n",
    };
    for (sources) |source| try std.testing.expect(try has_error(source));
    // Valid UTF-8 beyond ASCII stays text.
    const valid = "// café\n/// café\nvar x = \"café\"\nfunction f = | café {x}\n";
    try std.testing.expect(!try has_error(valid));
}

// Here, not in test/corpus: a corpus case can't start a file. The tree-sitter runtime skips a
// byte order mark at offset 0 itself (lib/src/lexer.c), as spec §2.1.7 asks.
test "a byte order mark at the start is skipped, and is text or an error elsewhere" {
    try std.testing.expect(!try has_error("\xef\xbb\xbfvar coins = 7\n"));
    try std.testing.expect(!try has_error("\xef\xbb\xbf// only a comment\n"));
    try std.testing.expect(!try has_error("function f = | a\xef\xbb\xbfb\n"));
    try std.testing.expect(try has_error("var coins = 7\n\xef\xbb\xbfvar x = 1\n"));
}

test "a missing closer is an error" {
    try std.testing.expect(try has_error("area a\ncue b\n| text\nend area\n"));
}

test "the design samples parse without errors" {
    for (samples.all) |sample| {
        if (try has_error(sample.text)) {
            std.debug.print("{s} has errors\n", .{sample.path});
            return error.SampleHasErrors;
        }
    }
}

test "highlight captures don't overlap" {
    for (samples.all) |sample| try expect_flat_captures(sample.text);
}
