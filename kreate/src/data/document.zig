//! A Ziggy 0.3.0 document as a flat tree of nodes in a buffer the caller gives: a braceless
//! top-level struct (`.a = 1, .b = 2`) or one value. The parser keeps an explicit stack of
//! open containers, at most `limits.data_nesting_max` deep, so it never recurses.
//!
//! A container's children are linked by `next_sibling`. A struct's children are `field` nodes
//! and a map's are `entry` nodes, each with its value as its one child; a union has its payload
//! as its one child. Values keep their source span: their bytes are read when they are checked
//! or decoded.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer_module = @import("tokenizer.zig");
const Tokenizer = tokenizer_module.Tokenizer;
const Token = tokenizer_module.Token;
const Diagnostic = @import("diagnostic.zig").Diagnostic;

pub const none: u32 = std.math.maxInt(u32);

/// The number of a list or map that its struct leaves out, which reads as empty (spec §3.6.4):
/// this bit, `absent_map_bit` for a map, and the struct's node. `none` is no such number.
const absent_bit: u32 = 1 << 31;
const absent_map_bit: u32 = 1 << 30;
/// The number of a schema's default node (spec §3.6.4): this bit and its place among the
/// schema's default nodes, which every document of the schema shares.
const default_bit: u32 = 1 << 29;
const nodes_max: u32 = default_bit - 1;

/// Whether `index` is the number of a list or map that isn't written.
pub fn is_absent(index: u32) bool {
    return index != none and index & absent_bit != 0;
}

/// Whether `index` is the number of a node of a schema's defaults.
pub fn is_default(index: u32) bool {
    return index != none and index & absent_bit == 0 and index & default_bit != 0;
}

/// The number that a document gives the default node at `place` of its schema's defaults.
pub fn default_index(place: u32) u32 {
    assert(place < nodes_max);
    return default_bit | place;
}

/// The struct that leaves out the list or map of number `index`.
pub fn absent_parent(index: u32) u32 {
    assert(is_absent(index));
    return index & (absent_map_bit - 1);
}

pub const NodeTag = enum(u8) {
    @"struct",
    map,
    array,
    /// A struct's field: its span is `.name`, its child the value.
    field,
    /// A map's entry: its span is the key's string, its child the value.
    entry,
    /// `.case(payload)`: its span runs from `.case(` to `)`, its child is the payload.
    @"union",
    /// `.name`: an enum literal.
    @"enum",
    string,
    string_escaped,
    /// One or more `\\` lines: its span runs from the first to the end of the last.
    string_lines,
    integer,
    float,
    true,
    false,
    null,

    pub fn is_container(tag: NodeTag) bool {
        return tag == .@"struct" or tag == .map or tag == .array;
    }
};

pub const Node = struct {
    tag: NodeTag,
    start: u32,
    end: u32,
    first_child: u32 = none,
    last_child: u32 = none,
    next_sibling: u32 = none,
    child_count: u32 = 0,
};

pub const Error = error{
    /// The document doesn't parse, or is over a limit; the diagnostic says where.
    DocumentInvalid,
    /// The caller's node buffer is too small for the document.
    NodeBufferFull,
};

pub const Document = struct {
    source: []const u8,
    nodes: []const Node,
    /// Its schema's default nodes, whose spans are in `defaults_source`: the values of the
    /// fields its structs leave out. Their children are numbered with `default_index`.
    defaults: []const Node = &.{},
    defaults_source: []const u8 = "",

    pub const root: u32 = 0;

    pub fn node(document: *const Document, index: u32) Node {
        if (is_absent(index)) return document.absent_node(index);
        if (is_default(index)) {
            assert(index & nodes_max < document.defaults.len);
            return document.defaults[index & nodes_max];
        }
        assert(index < document.nodes.len);
        return document.nodes[index];
    }

    /// The document, reading the defaults `nodes` of its schema, whose source is `source`.
    pub fn with_defaults(
        document: Document,
        nodes: []const Node,
        source: []const u8,
    ) Document {
        assert(nodes.len < nodes_max);
        var result = document;
        result.defaults = nodes;
        result.defaults_source = source;
        return result;
    }

    /// The number of a list or map (`tag`) that the struct of node `parent` leaves out.
    pub fn absent(document: *const Document, parent: u32, tag: NodeTag) u32 {
        assert(tag == .array or tag == .map);
        assert(parent < nodes_max);
        assert(document.node(parent).tag == .@"struct");
        const index = absent_bit | parent | if (tag == .map) absent_map_bit else 0;
        assert(is_absent(index));
        return index;
    }

    /// An empty list or map, where the struct that leaves it out starts.
    fn absent_node(document: *const Document, index: u32) Node {
        const parent = absent_parent(index);
        assert(parent < document.nodes.len);
        const start = document.nodes[parent].start;
        const is_map = index & absent_map_bit != 0;
        return .{ .tag = if (is_map) .map else .array, .start = start, .end = start };
    }

    /// Whether `index` is a node's, or that of a list or map that a struct leaves out.
    pub fn has_node(document: *const Document, index: u32) bool {
        if (index == none) return false;
        if (is_default(index)) return index & nodes_max < document.defaults.len;
        const written = if (is_absent(index)) absent_parent(index) else index;
        if (written >= document.nodes.len) return false;
        return written == index or document.nodes[written].tag == .@"struct";
    }

    /// The bytes of a node's span.
    pub fn text(document: *const Document, index: u32) []const u8 {
        const found = document.node(index);
        const source = if (is_default(index)) document.defaults_source else document.source;
        assert(found.start <= found.end and found.end <= source.len);
        return source[found.start..found.end];
    }

    /// A field's name, an enum literal's or a union case's, without its `.` and `(`.
    pub fn name(document: *const Document, index: u32) []const u8 {
        const found = document.node(index);
        assert(found.tag == .field or found.tag == .@"enum" or found.tag == .@"union");
        const span = document.text(index);
        assert(span.len >= 2 and span[0] == '.');
        // A union's span runs to its `)`; its name ends at the `(`.
        const is_union = found.tag == .@"union";
        const end = if (is_union) std.mem.indexOfScalar(u8, span, '(').? else span.len;
        return span[1..end];
    }

    /// The one child of a field, an entry or a union.
    pub fn value(document: *const Document, index: u32) u32 {
        const found = document.node(index);
        assert(found.tag == .field or found.tag == .entry or found.tag == .@"union");
        assert(found.child_count == 1);
        return found.first_child;
    }

    /// The field, entry or union that `index` is the one child of, or `none`.
    pub fn holder(document: *const Document, index: u32) u32 {
        assert(document.has_node(index));
        for (document.nodes, 0..) |found, position| {
            const holds = switch (found.tag) {
                .field, .entry, .@"union" => found.first_child == index,
                else => false,
            };
            if (holds) return @intCast(position);
        }
        return none;
    }

    /// The value of the struct of node `index`'s field named `field_name`, or `none`.
    pub fn find_field(document: *const Document, index: u32, field_name: []const u8) u32 {
        assert(document.node(index).tag == .@"struct");
        var child = document.node(index).first_child;
        while (child != none) : (child = document.node(child).next_sibling) {
            if (std.mem.eql(u8, document.name(child), field_name)) return document.value(child);
        }
        return none;
    }

    /// A map entry's key without its quotes. shortcut: an escaped key is read as written;
    /// decode it if a keyed map ever needs escapes.
    pub fn entry_key(document: *const Document, index: u32) []const u8 {
        assert(document.node(index).tag == .entry);
        const span = document.text(index);
        assert(span.len >= 2 and span[0] == '"');
        return span[1 .. span.len - 1];
    }
};

/// How large a document may be: a data file's limits (spec §13.1), but for a file a tool
/// writes, which holds what a whole story has.
pub const Bounds = struct {
    bytes_max: u32 = limits.data_file_bytes_max,
    entries_per_container_max: u32 = limits.data_entries_per_container_max,
};

/// Parses `source` into `nodes`. On `error.DocumentInvalid`, `diagnostic` says where and why.
pub fn parse(
    source: []const u8,
    nodes: []Node,
    path: []const u8,
    diagnostic: *Diagnostic,
) Error!Document {
    return parse_within(.{}, source, nodes, path, diagnostic);
}

/// As `parse`, for a document as large as `bounds` allow.
pub fn parse_within(
    bounds: Bounds,
    source: []const u8,
    nodes: []Node,
    path: []const u8,
    diagnostic: *Diagnostic,
) Error!Document {
    // Each node takes a byte of the source, so none has the number of one left out.
    assert(bounds.bytes_max < nodes_max and bounds.entries_per_container_max > 0);
    if (source.len > bounds.bytes_max) {
        diagnostic.set(path, "", 0, "larger than {d} bytes", .{bounds.bytes_max});
        return error.DocumentInvalid;
    }
    var parser: Parser = .{
        .source = source,
        .tokenizer = .init(source),
        .nodes = nodes,
        .path = path,
        .diagnostic = diagnostic,
        .entries_max = bounds.entries_per_container_max,
    };
    try parser.parse_document();
    assert(parser.stack.is_empty());
    assert(parser.count > 0);
    return .{ .source = source, .nodes = nodes[0..parser.count] };
}

/// One value written inside another file, a schema field's default, and where it ends.
pub const Embedded = struct {
    /// Its nodes, the value at `Document.root`, with spans into the whole file's source.
    document: Document,
    /// The offset right after the value.
    end: u32,
};

/// Parses the one value that starts at offset `start` of `source`, another file's text, and
/// stops right after it: what follows is the other file's to read.
pub fn parse_embedded(
    source: []const u8,
    start: u32,
    nodes: []Node,
    path: []const u8,
    diagnostic: *Diagnostic,
) Error!Embedded {
    // Each node takes a byte of the source, so none has the number of one left out.
    assert(start <= source.len and source.len < nodes_max);
    assert(nodes.len > 0);
    var parser: Parser = .{
        .source = source,
        .tokenizer = .{ .source = source, .index = start, .takes_comments = false },
        .nodes = nodes,
        .path = path,
        .diagnostic = diagnostic,
        .entries_max = limits.data_entries_per_container_max,
    };
    try parser.start_value(parser.tokenizer.next(), none);
    while (parser.stack.top()) |top| try parser.continue_container(top.*);
    assert(parser.count > 0);
    const end = nodes[Document.root].end;
    assert(end > start and end <= source.len);
    return .{ .document = .{ .source = source, .nodes = nodes[0..parser.count] }, .end = end };
}

const Parser = struct {
    source: []const u8,
    tokenizer: Tokenizer,
    nodes: []Node,
    count: u32 = 0,
    path: []const u8,
    diagnostic: *Diagnostic,
    entries_max: u32,
    /// The open containers and unions, innermost on top.
    stack: core.BoundedStack(u32, limits.data_nesting_max) = .{},
    /// The root is a braceless struct, closed by the end of the file.
    braceless: bool = false,

    fn parse_document(parser: *Parser) Error!void {
        const first = parser.tokenizer.next();
        if (first.tag == .identifier and parser.peek().tag == .equal) {
            parser.braceless = true;
            const root = try parser.add(.@"struct", first.start, none);
            try parser.open(root);
            try parser.start_field(first, root);
        } else if (first.tag == .end_of_file) {
            // A struct whose fields are all left out, as Ziggy reads it.
            parser.braceless = true;
            _ = try parser.add(.@"struct", first.start, first.end);
        } else {
            try parser.start_value(first, none);
        }
        while (parser.stack.top()) |top| try parser.continue_container(top.*);
        const last = parser.tokenizer.next();
        if (last.tag != .end_of_file) {
            return parser.fail(last.start, "expected the end of the document", .{});
        }
    }

    fn peek(parser: *const Parser) Token {
        var copy = parser.tokenizer;
        return copy.next();
    }

    /// One step inside the open container on top of the stack: close it, or start its next
    /// element.
    fn continue_container(parser: *Parser, container: u32) Error!void {
        const found = parser.nodes[container];
        if (found.tag == .@"union") return parser.continue_union(container, found);
        assert(found.tag.is_container());
        const is_root = parser.braceless and container == 0;
        const close: tokenizer_module.Tag = switch (found.tag) {
            .array => .bracket_right,
            else => if (is_root) .end_of_file else .brace_right,
        };
        var token = if (is_root) parser.peek() else parser.tokenizer.next();
        if (found.child_count > 0 and token.tag != close) {
            if (is_root) _ = parser.tokenizer.next();
            if (token.tag != .comma) {
                return parser.fail(token.start, "expected ',' or the end", .{});
            }
            token = if (is_root) parser.peek() else parser.tokenizer.next();
        }
        if (token.tag == close) {
            parser.nodes[container].end = token.end;
            _ = parser.stack.pop();
            return;
        }
        if (is_root) token = parser.tokenizer.next();
        switch (found.tag) {
            .array => try parser.start_value(token, container),
            .@"struct" => try parser.start_field(token, container),
            .map => try parser.start_entry(token, container),
            else => unreachable,
        }
    }

    /// A union reads its payload right after `.case(`, then its `)`.
    fn continue_union(parser: *Parser, container: u32, found: Node) Error!void {
        assert(found.tag == .@"union");
        const token = parser.tokenizer.next();
        if (found.child_count == 0) return parser.start_value(token, container);
        assert(found.child_count == 1);
        if (token.tag != .paren_right) return parser.fail(token.start, "expected ')'", .{});
        parser.nodes[container].end = token.end;
        _ = parser.stack.pop();
    }

    fn start_field(parser: *Parser, key: Token, container: u32) Error!void {
        if (key.tag != .identifier) {
            return parser.fail(key.start, "expected a field name ('.name')", .{});
        }
        const field = try parser.add(.field, key.start, key.end);
        try parser.link(container, field);
        const equal = parser.tokenizer.next();
        if (equal.tag != .equal) return parser.fail(equal.start, "expected '='", .{});
        try parser.start_value(parser.tokenizer.next(), field);
    }

    fn start_entry(parser: *Parser, key: Token, container: u32) Error!void {
        if (key.tag != .string and key.tag != .string_escaped) {
            return parser.fail(key.start, "expected a key (a string)", .{});
        }
        const entry = try parser.add(.entry, key.start, key.end);
        try parser.link(container, entry);
        const colon = parser.tokenizer.next();
        if (colon.tag != .colon) return parser.fail(colon.start, "expected ':'", .{});
        try parser.start_value(parser.tokenizer.next(), entry);
    }

    /// Adds the value that starts with `token` as `parent`'s child; a container or a union is
    /// opened, to be filled by `continue_container`.
    fn start_value(parser: *Parser, token: Token, parent: u32) Error!void {
        const tag: NodeTag = switch (token.tag) {
            .dot_brace_left => .@"struct",
            .brace_left => .map,
            .bracket_left => .array,
            .union_case => .@"union",
            .identifier => .@"enum",
            .string => .string,
            .string_escaped => .string_escaped,
            .string_line => .string_lines,
            .integer => .integer,
            .float => .float,
            .true => .true,
            .false => .false,
            .null => .null,
            .invalid => return parser.fail(token.start, "invalid token", .{}),
            else => return parser.fail(token.start, "expected a value", .{}),
        };
        var end = token.end;
        if (tag == .string_lines) {
            while (parser.peek().tag == .string_line) end = parser.tokenizer.next().end;
        }
        const index = try parser.add(tag, token.start, end);
        try parser.link(parent, index);
        if (tag.is_container() or tag == .@"union") try parser.open(index);
    }

    fn open(parser: *Parser, index: u32) Error!void {
        assert(parser.nodes[index].tag.is_container() or parser.nodes[index].tag == .@"union");
        parser.stack.push(index) catch return parser.fail(
            parser.nodes[index].start,
            "nested deeper than {d}",
            .{limits.data_nesting_max},
        );
    }

    fn add(parser: *Parser, tag: NodeTag, start: u32, end: u32) Error!u32 {
        if (parser.count == parser.nodes.len) return error.NodeBufferFull;
        const index = parser.count;
        parser.nodes[index] = .{ .tag = tag, .start = start, .end = end };
        parser.count += 1;
        assert(parser.count <= parser.nodes.len);
        return index;
    }

    /// Appends `child` to `parent`'s children; `none` as the parent makes it the root.
    fn link(parser: *Parser, parent: u32, child: u32) Error!void {
        if (parent == none) {
            assert(child == 0);
            return;
        }
        const nodes = parser.nodes;
        assert(parent < child);
        if (nodes[parent].child_count == parser.entries_max) {
            return parser.fail(
                nodes[child].start,
                "more than {d} entries",
                .{parser.entries_max},
            );
        }
        if (nodes[parent].last_child == none) {
            nodes[parent].first_child = child;
        } else {
            nodes[nodes[parent].last_child].next_sibling = child;
        }
        nodes[parent].last_child = child;
        nodes[parent].child_count += 1;
    }

    fn fail(
        parser: *Parser,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{DocumentInvalid} {
        // A byte that no file may hold says more than what was expected in its place.
        if (parser.tokenizer.fault) |fault| {
            const message = .{fault.message()};
            parser.diagnostic.set(parser.path, parser.source, fault.start, "{s}", message);
            return error.DocumentInvalid;
        }
        parser.diagnostic.set(parser.path, parser.source, offset, format, arguments);
        return error.DocumentInvalid;
    }
};

const testing = std.testing;

fn parse_test(source: []const u8, nodes: []Node, diagnostic: *Diagnostic) Error!Document {
    return parse(source, nodes, "test.ziggy", diagnostic);
}

test "a braceless struct with nested values" {
    var nodes: [64]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const document = try parse_test(
        \\.cards = [
        \\    .{ .id = "strike", .ops = [.damage(6)], .upgraded = null },
        \\],
        \\.names = { "moth": .moth, "adder": 2.5 },
    , &nodes, &diagnostic);
    const root = document.node(Document.root);
    try testing.expectEqual(NodeTag.@"struct", root.tag);
    try testing.expectEqual(@as(u32, 2), root.child_count);
    const cards_field = root.first_child;
    try testing.expectEqualStrings("cards", document.name(cards_field));
    const cards = document.value(cards_field);
    const card = document.node(cards).first_child;
    const id_field = document.node(card).first_child;
    try testing.expectEqualStrings("\"strike\"", document.text(document.value(id_field)));
    const ops = document.value(document.node(id_field).next_sibling);
    const damage = document.node(ops).first_child;
    try testing.expectEqualStrings("damage", document.name(damage));
    try testing.expectEqual(NodeTag.integer, document.node(document.value(damage)).tag);
    const names = document.value(document.node(cards_field).next_sibling);
    try testing.expectEqual(NodeTag.map, document.node(names).tag);
    try testing.expectEqual(@as(u32, 2), document.node(names).child_count);
}

test "one value, multiline strings, trailing commas and empty containers" {
    var nodes: [16]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const source = ".{ .a = \\\\one\n \\\\two\n, .b = [], .c = .{}, }";
    const document = try parse_test(source, &nodes, &diagnostic);
    const a = document.value(document.node(Document.root).first_child);
    try testing.expectEqual(NodeTag.string_lines, document.node(a).tag);
    try testing.expectEqualStrings("\\\\one\n \\\\two", document.text(a));
    _ = try parse_test(".moth", &nodes, &diagnostic);
    _ = try parse_test("[1, 2, 3,]", &nodes, &diagnostic);
}

test "errors carry the place" {
    var nodes: [64]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const cases = [_]struct { []const u8, u32, u32 }{
        .{ ".a = 1\n.b = 2", 2, 1 },
        .{ ".{ .a 1 }", 1, 7 },
        .{ "{ .a: 1 }", 1, 3 },
        .{ ".{ .a = }", 1, 9 },
        .{ "[1, 2", 1, 6 },
        .{ ".damage(1", 1, 10 },
        .{ "1 2", 1, 3 },
        .{ "\"open", 1, 1 },
    };
    for (cases) |case| {
        try testing.expectError(error.DocumentInvalid, parse_test(case[0], &nodes, &diagnostic));
        try testing.expectEqual(case[1], diagnostic.line);
        try testing.expectEqual(case[2], diagnostic.column);
    }
}

test "an empty document is a struct without fields" {
    var nodes: [1]Node = undefined;
    var diagnostic: Diagnostic = .{};
    for ([_][]const u8{ "", "\n", "// a\n\n// b" }) |source| {
        const document = try parse_test(source, &nodes, &diagnostic);
        try testing.expectEqual(NodeTag.@"struct", document.node(Document.root).tag);
        try testing.expectEqual(0, document.node(Document.root).child_count);
        try testing.expectEqualStrings("", document.text(Document.root));
    }
}

test "a byte that no document may hold is the error, where it stands" {
    var nodes: [8]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const cases = [_]struct { []const u8, u32, u32, []const u8 }{
        .{ "// \xc3\n.a = 1", 1, 4, "not valid UTF-8" },
        .{ ".a = 1, // b\x01", 1, 13, "a control byte can't stand here" },
        .{ "{ \"a\xff\": 1 }", 1, 5, "not valid UTF-8" },
        .{ ".a = \"b\tc\"", 1, 8, "a control byte can't stand here" },
        .{ "[1,\n\x002]", 2, 1, "a control byte can't stand here" },
    };
    for (cases) |case| {
        try testing.expectError(error.DocumentInvalid, parse_test(case[0], &nodes, &diagnostic));
        try testing.expectEqualStrings(case[3], diagnostic.message());
        try testing.expectEqual(case[1], diagnostic.line);
        try testing.expectEqual(case[2], diagnostic.column);
    }
}

/// `depth` arrays, each inside the last: `[[…]]`.
fn nested_arrays(comptime depth: u32) [2 * depth]u8 {
    var bytes: [2 * depth]u8 = undefined;
    @memset(bytes[0..depth], '[');
    @memset(bytes[depth..], ']');
    return bytes;
}

test "limits: nesting and the node buffer" {
    var nodes: [64]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const deep = nested_arrays(limits.data_nesting_max + 1);
    try testing.expectError(error.DocumentInvalid, parse_test(&deep, &nodes, &diagnostic));
    try testing.expectEqualStrings("nested deeper than 32", diagnostic.message());
    const fits = nested_arrays(limits.data_nesting_max);
    _ = try parse_test(&fits, &nodes, &diagnostic);
    var small: [2]Node = undefined;
    try testing.expectError(error.NodeBufferFull, parse_test("[1, 2]", &small, &diagnostic));
}

test "a value embedded in another file ends where it does" {
    var nodes: [16]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "a: int = 10, b: int", "10" },
        .{ "a: K = .shop(2) }", ".shop(2)" },
        .{ "a: []K = [.a, .b(1)],", "[.a, .b(1)]" },
        .{ "a: bytes = \"x, }\",", "\"x, }\"" },
        .{ "a: bytes =\n    \\\\one\n    \\\\two\n,", "\\\\one\n    \\\\two" },
    };
    for (cases) |case| {
        const start: u32 = @intCast(std.mem.indexOfScalar(u8, case[0], '=').? + 1);
        const found = try parse_embedded(case[0], start, &nodes, "a.ziggy-schema", &diagnostic);
        try testing.expectEqualStrings(case[1], found.document.text(Document.root));
        try testing.expectEqual(found.document.node(Document.root).end, found.end);
    }
    const open = parse_embedded("a: int = [1,", 8, &nodes, "a.ziggy-schema", &diagnostic);
    try testing.expectError(error.DocumentInvalid, open);
    const nothing = parse_embedded("a: int = ,", 8, &nodes, "a.ziggy-schema", &diagnostic);
    try testing.expectError(error.DocumentInvalid, nothing);
    try testing.expectEqualStrings("expected a value", diagnostic.message());
    const comment = "a: K = .b( // c\n 1),";
    const commented = parse_embedded(comment, 6, &nodes, "a.ziggy-schema", &diagnostic);
    try testing.expectError(error.DocumentInvalid, commented);
    try testing.expectEqual(12, diagnostic.column);
}

test "bounds: a tool's document has its own" {
    var nodes: [8]Node = undefined;
    var diagnostic: Diagnostic = .{};
    const bounds: Bounds = .{ .bytes_max = 9, .entries_per_container_max = 2 };
    _ = try parse_within(bounds, "[1, 2]", &nodes, "test.ziggy", &diagnostic);
    const more = parse_within(bounds, "[1, 2, 3]", &nodes, "test.ziggy", &diagnostic);
    try testing.expectError(error.DocumentInvalid, more);
    try testing.expectEqualStrings("more than 2 entries", diagnostic.message());
    const longer = parse_within(bounds, "[1, 2    ]", &nodes, "test.ziggy", &diagnostic);
    try testing.expectError(error.DocumentInvalid, longer);
    try testing.expectEqualStrings("larger than 9 bytes", diagnostic.message());
}
