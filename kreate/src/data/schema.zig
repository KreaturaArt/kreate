//! A Ziggy 0.3.0 schema as flat tables in buffers the caller gives: the root type (`$ = T`),
//! the `struct` and `union` declarations, their members (fields and cases), and the type
//! expressions they use. Declarations nest inside structs, after the fields; a name resolves
//! upwards through the scopes. The parser keeps an explicit stack of open declarations.
//!
//! kreate's markers (spec §3.6.3) are read from each doc comment's first line into `Marker`s
//! and checked by schema_markers.zig.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const tokenizer_module = @import("schema_tokenizer.zig");
const Tokenizer = tokenizer_module.Tokenizer;
const Token = tokenizer_module.Token;
const Diagnostic = @import("diagnostic.zig").Diagnostic;
const text_template_slots = @import("text_template_slots.zig");
const markers = @import("schema_markers.zig");
const resolve = @import("schema_resolve.zig");
const defaults = @import("schema_defaults.zig");
const document_module = @import("document.zig");

pub const none: u32 = std.math.maxInt(u32);

pub const TypeTag = enum(u8) { bytes, int, float, bool, any, slice, map, named };

pub const Type = struct {
    tag: TypeTag,
    optional: bool,
    /// `slice` and `map`: the element's type. `named`: the declaration, once resolved.
    child: u32 = none,
    /// The declaration whose body holds the expression, or `none` for the root's and the top
    /// level's.
    scope: u32,
    /// The expression's span; for `named`, the name.
    start: u32,
    end: u32,
};

pub const DeclarationKind = enum(u8) { @"struct", @"union" };

/// Linked stories hold these by number, so a new one goes last.
pub const MarkerKind = enum(u8) {
    none,
    text,
    area,
    character,
    plural,
    @"enum",
    item,
    template,
    range,
};

pub const Marker = struct {
    kind: MarkerKind = .none,
    /// `text`, `plural` and `template`: the longest text in code points, or 0 for no limit.
    limit: u32 = 0,
    /// `enum NAME` and `item NAME`: the enum's name. `template NAME`: its slots' struct's.
    name: []const u8 = "",
    /// The marker's doc line, for errors.
    start: u32 = 0,
    /// `template NAME`: the struct, set by text_template_slots.zig.
    slots: u32 = none,
    /// `range FIRST LAST`: the whole numbers the field takes.
    range: core.WholeRange = .any,

    /// Where the marker's name stands in `source`, the schema it was read from.
    pub fn name_start(marker: Marker, source: []const u8) u32 {
        assert(marker.name.len > 0);
        const start: u32 = @intCast(@intFromPtr(marker.name.ptr) - @intFromPtr(source.ptr));
        assert(start > marker.start and start + marker.name.len <= source.len);
        return start;
    }
};

/// The doc comment's lines, without the marker line: a source span, `start == end` if none.
pub const Doc = struct { start: u32 = 0, end: u32 = 0 };

/// A field's default, the value after its `=` as a document writes it (spec §3.6.4): a source
/// span, `start == end` if the field has none, and its value's node.
pub const Default = struct {
    start: u32 = 0,
    end: u32 = 0,
    /// The place of the value among the schema's default nodes.
    node: u32 = 0,

    pub fn is_given(default: Default) bool {
        assert(default.start <= default.end);
        return default.start < default.end;
    }
};

/// A default holds at most this many values: a case's value, and the values in that.
pub const default_nodes_max = 64;

pub const Declaration = struct {
    kind: DeclarationKind,
    name_start: u32,
    name_end: u32,
    /// The declaration whose body holds this one, or `none` at the top level.
    parent: u32,
    first_member: u32,
    member_count: u32 = 0,
    marker: Marker = .{},
    doc: Doc = .{},
    /// Set by schema_resolve.zig: a value of this type can be written down.
    finite: bool = false,
    /// Set by text_template_slots.zig: a struct whose fields are a text template's slots.
    holds_slots: bool = false,
};

pub const Member = struct {
    name_start: u32,
    name_end: u32,
    /// A field's type, a case's payload, or `none` for a case without one.
    type: u32,
    marker: Marker = .{},
    doc: Doc = .{},
    /// A struct field's default; a union's case has none.
    default: Default = .{},
};

pub const Buffers = struct {
    declarations: []Declaration,
    members: []Member,
    types: []Type,
    /// The nodes of the fields' defaults; a schema without any needs none.
    default_nodes: []document_module.Node = &.{},
};

pub const Error = error{
    /// The schema doesn't parse, or breaks a rule; the diagnostic says where.
    SchemaInvalid,
    /// One of the caller's buffers is too small for the schema.
    SchemaBufferFull,
};

pub const Schema = struct {
    source: []const u8,
    root_type: u32,
    root_marker: Marker,
    root_doc: Doc,
    declarations: []const Declaration,
    members: []const Member,
    types: []const Type,
    /// The nodes of the fields' defaults, numbered for a document with
    /// `document.default_index`.
    default_nodes: []const document_module.Node = &.{},
    /// A struct may leave out its lists and maps, which then read as empty (spec §3.6.4).
    /// Not for a file of a tool's own, where one missing is a mistake.
    lists_optional: bool = true,

    /// Whether a struct may leave out its field `member` though it isn't optional, for one that
    /// reads as empty: a list or a map, but for a plural's forms and the map that declares an
    /// enum's items. An optional field left out is null.
    pub fn may_be_left_out(schema: *const Schema, member: u32) bool {
        const field = schema.members[member];
        assert(field.type != none);
        const found = schema.types[field.type];
        if (!schema.lists_optional or found.optional) return false;
        return switch (found.tag) {
            .slice => field.marker.kind != .plural,
            .map => field.marker.kind != .@"enum",
            else => false,
        };
    }

    /// The field that holds a value of type number `type_index`: each field has its own.
    pub fn member_of_type(schema: *const Schema, type_index: u32) ?u32 {
        assert(type_index < schema.types.len);
        for (schema.members, 0..) |member, index| {
            if (member.type == type_index) return @intCast(index);
        }
        return null;
    }

    pub fn declaration_name(schema: *const Schema, index: u32) []const u8 {
        const declaration = schema.declarations[index];
        assert(declaration.name_start < declaration.name_end);
        return schema.source[declaration.name_start..declaration.name_end];
    }

    /// The number of a field's default value in a document of this schema, or null if it has
    /// none: a document's `node` reads it once `read_defaults` gave it the schema's.
    pub fn default_value(schema: *const Schema, member: u32) ?u32 {
        const default = schema.members[member].default;
        if (!default.is_given()) return null;
        assert(default.node < schema.default_nodes.len);
        return document_module.default_index(default.node);
    }

    /// A document that reads this schema's defaults.
    pub fn read_defaults(
        schema: *const Schema,
        document: document_module.Document,
    ) document_module.Document {
        return document.with_defaults(schema.default_nodes, schema.source);
    }

    /// A field's default as it is written, or null if it has none.
    pub fn default_text(schema: *const Schema, member: u32) ?[]const u8 {
        const default = schema.members[member].default;
        if (!default.is_given()) return null;
        assert(default.end <= schema.source.len);
        return schema.source[default.start..default.end];
    }

    pub fn member_name(schema: *const Schema, index: u32) []const u8 {
        const member = schema.members[index];
        assert(member.name_start < member.name_end);
        return schema.source[member.name_start..member.name_end];
    }

    /// A type as it is written: `?bytes`, `{:}[]Card`.
    pub fn type_text(schema: *const Schema, index: u32) []const u8 {
        const first = schema.types[index];
        const start = first.start - @intFromBool(first.optional);
        var last = first;
        for (0..limits.data_nesting_max) |_| {
            if (last.tag != .slice and last.tag != .map) break;
            last = schema.types[last.child];
        }
        assert(last.tag != .slice and last.tag != .map);
        assert(start < last.end);
        return schema.source[start..last.end];
    }

    /// The members of a declaration, in written order.
    pub fn members_of(schema: *const Schema, index: u32) []const Member {
        const declaration = schema.declarations[index];
        assert(declaration.first_member + declaration.member_count <= schema.members.len);
        return schema.members[declaration.first_member..][0..declaration.member_count];
    }

    /// The member of a declaration with this name, as an index into `members`.
    pub fn find_member(schema: *const Schema, declaration: u32, name: []const u8) ?u32 {
        const first = schema.declarations[declaration].first_member;
        for (schema.members_of(declaration), first..) |_, index| {
            if (std.mem.eql(u8, schema.member_name(@intCast(index)), name)) {
                return @intCast(index);
            }
        }
        return null;
    }
};

/// Parses and checks `source`: names, duplicates, infinite types (as stock ziggy does), and
/// kreate's markers. `has_document`: a document stands beside the schema, so it is not an
/// enum schema (§3.6.5).
pub fn parse(
    source: []const u8,
    buffers: Buffers,
    path: []const u8,
    has_document: bool,
    diagnostic: *Diagnostic,
) Error!Schema {
    if (source.len > limits.file_bytes_max) {
        diagnostic.set(path, "", 0, "larger than {d} bytes", .{limits.file_bytes_max});
        return error.SchemaInvalid;
    }
    var parser: Parser = .{
        .source = source,
        .tokenizer = .init(source),
        .buffers = buffers,
        .path = path,
        .diagnostic = diagnostic,
    };
    try parser.parse_schema();
    assert(parser.stack.is_empty());
    const schema: Schema = .{
        .source = source,
        .root_type = 0,
        .root_marker = parser.root_marker,
        .root_doc = parser.root_doc,
        .declarations = buffers.declarations[0..parser.declaration_count],
        .members = buffers.members[0..parser.member_count],
        .types = buffers.types[0..parser.type_count],
        .default_nodes = buffers.default_nodes[0..parser.default_node_count],
    };
    try resolve.check(&schema, buffers, path, diagnostic);
    try markers.check(&schema, path, has_document, diagnostic);
    try text_template_slots.check(&schema, buffers, path, has_document, diagnostic);
    try defaults.check(&schema, path, diagnostic);
    return schema;
}

const Frame = struct { declaration: u32, fields_done: bool };

const Parser = struct {
    source: []const u8,
    tokenizer: Tokenizer,
    buffers: Buffers,
    path: []const u8,
    diagnostic: *Diagnostic,
    declaration_count: u32 = 0,
    member_count: u32 = 0,
    type_count: u32 = 0,
    default_node_count: u32 = 0,
    root_marker: Marker = .{},
    root_doc: Doc = .{},
    /// The declarations whose bodies are open, innermost on top.
    stack: core.BoundedStack(Frame, limits.parser_nesting_max) = .{},

    fn parse_schema(parser: *Parser) Error!void {
        const docs = try parser.read_docs();
        parser.root_marker = docs.marker;
        parser.root_doc = docs.doc;
        const root = docs.next;
        if (root.tag != .root) return parser.fail(root.start, "expected '$ = …'", .{});
        try parser.expect(.equal, "'='");
        const root_type = try parser.parse_type(none);
        assert(root_type == 0);
        while (true) {
            const before = try parser.read_docs();
            if (before.next.tag == .end_of_file) {
                if (before.lines > 0) return parser.fail(
                    before.next.start,
                    "doc comment on nothing",
                    .{},
                );
                return;
            }
            try parser.open_declaration(before, none);
            while (parser.stack.top()) |top| try parser.continue_body(top);
        }
    }

    const Docs = struct { marker: Marker, doc: Doc, lines: u32, next: Token };

    /// The `///` lines before the next token, its marker read from the first line.
    fn read_docs(parser: *Parser) Error!Docs {
        var docs: Docs = .{
            .marker = .{},
            .doc = .{},
            .lines = 0,
            .next = parser.tokenizer.next(),
        };
        while (docs.next.tag == .doc_comment) : (docs.next = parser.tokenizer.next()) {
            const line = parser.source[docs.next.start..docs.next.end];
            const found = markers.read_line(line, docs.next.start) catch |err| {
                const failure = parser.fail(docs.next.start, "{s}", .{markers.message(err)});
                parser.diagnostic.suggestion = markers.suggestion_of(line, docs.next.start);
                return failure;
            };
            if (found) |marker| {
                if (docs.lines > 0 or docs.marker.kind != .none) {
                    return parser.fail(docs.next.start, "a marker must be the first doc line", .{});
                }
                docs.marker = marker;
            } else {
                if (docs.doc.start == docs.doc.end) docs.doc.start = docs.next.start;
                docs.doc.end = docs.next.end;
            }
            docs.lines += 1;
        }
        return docs;
    }

    fn open_declaration(parser: *Parser, docs: Docs, parent: u32) Error!void {
        const kind: DeclarationKind = switch (docs.next.tag) {
            .keyword_struct => .@"struct",
            .keyword_union => .@"union",
            else => return parser.fail(docs.next.start, "expected 'struct' or 'union'", .{}),
        };
        const name = parser.tokenizer.next();
        if (name.tag != .identifier) return parser.fail(name.start, "expected a type name", .{});
        try parser.expect(.brace_left, "'{'");
        if (parser.declaration_count == parser.buffers.declarations.len) {
            return error.SchemaBufferFull;
        }
        const index = parser.declaration_count;
        parser.buffers.declarations[index] = .{
            .kind = kind,
            .name_start = name.start,
            .name_end = name.end,
            .parent = parent,
            .first_member = parser.member_count,
            .marker = docs.marker,
            .doc = docs.doc,
        };
        parser.declaration_count += 1;
        parser.stack.push(.{ .declaration = index, .fields_done = false }) catch
            return parser.fail(name.start, "nested deeper than {d}", .{limits.parser_nesting_max});
    }

    /// One step in the body on top of the stack: its `}`, a nested declaration, or a member.
    fn continue_body(parser: *Parser, top: *Frame) Error!void {
        const docs = try parser.read_docs();
        const declaration = top.declaration;
        switch (docs.next.tag) {
            .brace_right => {
                if (docs.lines > 0) return parser.fail(
                    docs.next.start,
                    "doc comment on nothing",
                    .{},
                );
                if (parser.buffers.declarations[declaration].member_count == 0 and
                    parser.buffers.declarations[declaration].kind == .@"union")
                {
                    return parser.fail(docs.next.start, "a union needs at least one case", .{});
                }
                _ = parser.stack.pop();
            },
            .keyword_struct, .keyword_union => {
                top.fields_done = true;
                try parser.open_declaration(docs, declaration);
            },
            .identifier => {
                if (top.fields_done) {
                    return parser.fail(
                        docs.next.start,
                        "fields must come before declarations",
                        .{},
                    );
                }
                try parser.add_member(declaration, docs);
            },
            else => return parser.fail(docs.next.start, "expected a field, a case or '}}'", .{}),
        }
    }

    fn add_member(parser: *Parser, declaration: u32, docs: Docs) Error!void {
        const name = docs.next;
        assert(name.tag == .identifier);
        const kind = parser.buffers.declarations[declaration].kind;
        var member_type: u32 = none;
        var default: Default = .{};
        const after_name = parser.tokenizer.next();
        var separator = after_name;
        if (after_name.tag == .colon) {
            member_type = try parser.parse_type(declaration);
            separator = parser.tokenizer.next();
        } else if (kind == .@"struct") {
            return parser.fail(after_name.start, "expected ':' and the field's type", .{});
        }
        if (separator.tag == .equal) {
            if (kind == .@"union") {
                return parser.fail(separator.start, "a union's case takes no default", .{});
            }
            default = try parser.parse_default(separator);
            separator = parser.tokenizer.next();
        }
        if (parser.member_count == parser.buffers.members.len) return error.SchemaBufferFull;
        parser.buffers.members[parser.member_count] = .{
            .name_start = name.start,
            .name_end = name.end,
            .type = member_type,
            .marker = docs.marker,
            .doc = docs.doc,
            .default = default,
        };
        parser.member_count += 1;
        parser.buffers.declarations[declaration].member_count += 1;
        if (separator.tag == .comma) return;
        // A `,` is optional before `}`, and after a type or a default before a declaration, as
        // in Ziggy. What stands there is read again by `continue_body`.
        const is_ended = switch (separator.tag) {
            .brace_right => true,
            .keyword_struct, .keyword_union => member_type != none,
            .doc_comment => member_type != none and !parser.is_field_next(),
            else => false,
        };
        if (!is_ended) return parser.fail(separator.start, "expected ',' or '}}'", .{});
        parser.tokenizer.index = separator.start;
    }

    /// Whether a field or a case comes after the doc comment read last.
    fn is_field_next(parser: *const Parser) bool {
        var ahead = parser.tokenizer;
        // Every token takes a byte at least.
        for (ahead.index..ahead.source.len + 1) |_| {
            const tag = ahead.next().tag;
            if (tag != .doc_comment) return tag == .identifier;
        }
        unreachable;
    }

    /// The value after a field's `=`, read as a document writes it, into the default nodes;
    /// the tokenizer goes on after it. schema_defaults.zig checks it against the field's type
    /// once every type is known.
    fn parse_default(parser: *Parser, equal: Token) Error!Default {
        assert(equal.tag == .equal);
        const base = parser.default_node_count;
        const room = parser.buffers.default_nodes[base..];
        const nodes = room[0..@min(room.len, default_nodes_max)];
        if (nodes.len == 0) return error.SchemaBufferFull;
        const embedded = document_module.parse_embedded(
            parser.source,
            equal.end,
            nodes,
            parser.path,
            parser.diagnostic,
        ) catch |err| switch (err) {
            error.DocumentInvalid => return error.SchemaInvalid,
            error.NodeBufferFull => {
                if (nodes.len < default_nodes_max) return error.SchemaBufferFull;
                return parser.fail(equal.end, "a default holds at most {d} values", .{
                    default_nodes_max,
                });
            },
        };
        const count: u32 = @intCast(embedded.document.nodes.len);
        for (nodes[0..count]) |*node| {
            inline for (.{ "first_child", "last_child", "next_sibling" }) |link| {
                const place = @field(node, link);
                if (place != document_module.none) {
                    @field(node, link) = document_module.default_index(base + place);
                }
            }
        }
        parser.default_node_count = base + count;
        const start = nodes[0].start;
        assert(start >= equal.end and start < embedded.end);
        parser.tokenizer.index = embedded.end;
        return .{ .start = start, .end = embedded.end, .node = base };
    }

    /// A type expression: prefixes `?`, `[]` and `{:}`, then a keyword or a name. Each prefix
    /// is a type whose child is the next one, so the expression is one run of types.
    fn parse_type(parser: *Parser, scope: u32) Error!u32 {
        const first = parser.type_count;
        var depth: u32 = 0;
        while (depth < limits.data_nesting_max) : (depth += 1) {
            var token = parser.tokenizer.next();
            var optional = false;
            if (token.tag == .question) {
                const after = parser.tokenizer.next();
                if (after.start != token.end) return parser.fail(
                    after.start,
                    "'?' must touch its type",
                    .{},
                );
                optional = true;
                token = after;
            }
            const tag: TypeTag = switch (token.tag) {
                .slice => .slice,
                .map => .map,
                .keyword_bytes => .bytes,
                .keyword_int => .int,
                .keyword_float => .float,
                .keyword_bool => .bool,
                .keyword_any => .any,
                .identifier => .named,
                else => return parser.fail(token.start, "expected a type", .{}),
            };
            const index = try parser.add_type(tag, optional, scope, token);
            if (tag != .slice and tag != .map) return first;
            parser.buffers.types[index].child = index + 1;
        }
        return parser.fail(
            parser.tokenizer.index,
            "a type nested deeper than {d}",
            .{limits.data_nesting_max},
        );
    }

    fn add_type(parser: *Parser, tag: TypeTag, optional: bool, scope: u32, token: Token) Error!u32 {
        if (parser.type_count == parser.buffers.types.len) return error.SchemaBufferFull;
        const index = parser.type_count;
        parser.buffers.types[index] = .{
            .tag = tag,
            .optional = optional,
            .scope = scope,
            .start = token.start,
            .end = token.end,
        };
        parser.type_count += 1;
        assert(parser.type_count <= parser.buffers.types.len);
        return index;
    }

    fn expect(parser: *Parser, tag: tokenizer_module.Tag, comptime what: []const u8) Error!void {
        const token = parser.tokenizer.next();
        if (token.tag != tag) return parser.fail(token.start, "expected {s}", .{what});
    }

    fn fail(
        parser: *Parser,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{SchemaInvalid} {
        // A byte that no file may hold says more than what was expected in its place.
        if (parser.tokenizer.fault) |fault| {
            const message = .{fault.message()};
            parser.diagnostic.set(parser.path, parser.source, fault.start, "{s}", message);
            return error.SchemaInvalid;
        }
        parser.diagnostic.set(parser.path, parser.source, offset, format, arguments);
        return error.SchemaInvalid;
    }
};

const testing = std.testing;

const TestBuffers = struct {
    declarations: [32]Declaration = undefined,
    members: [64]Member = undefined,
    types: [64]Type = undefined,
    default_nodes: [64]document_module.Node = undefined,

    fn get(buffers: *TestBuffers) Buffers {
        return .{
            .declarations = &buffers.declarations,
            .members = &buffers.members,
            .types = &buffers.types,
            .default_nodes = &buffers.default_nodes,
        };
    }
};

fn parse_test(source: []const u8, buffers: *TestBuffers, diagnostic: *Diagnostic) Error!Schema {
    return parse(source, buffers.get(), "test.ziggy-schema", true, diagnostic);
}

test "a keyed map of structs with markers and nested types" {
    var buffers: TestBuffers = .{};
    var diagnostic: Diagnostic = .{};
    const schema = try parse_test(
        \\/// kreate: enum CardKind
        \\/// The cards of the table.
        \\$ = {:}Card
        \\
        \\/// One card.
        \\struct Card {
        \\    /// kreate: text 16
        \\    /// The name printed on the card.
        \\    name: bytes,
        \\    power: int,
        \\    /// kreate: item CardKind
        \\    grows_into: any,
        \\    /// kreate: plural
        \\    plural: []bytes,
        \\    ability: Ability,
        \\    upgraded: ?Card,
        \\
        \\    union Ability { none, burrow, light: int }
        \\}
    , &buffers, &diagnostic);
    try testing.expectEqual(MarkerKind.@"enum", schema.root_marker.kind);
    try testing.expectEqualStrings("CardKind", schema.root_marker.name);
    const root = schema.types[schema.root_type];
    try testing.expectEqual(TypeTag.map, root.tag);
    const card = schema.types[root.child].child;
    try testing.expectEqualStrings("Card", schema.declaration_name(card));
    const name = schema.find_member(card, "name").?;
    try testing.expectEqual(@as(u32, 16), schema.members[name].marker.limit);
    try testing.expectEqualStrings(
        "/// The name printed on the card.",
        schema.source[schema.members[name].doc.start..schema.members[name].doc.end],
    );
    const ability = schema.types[schema.members[schema.find_member(card, "ability").?].type];
    try testing.expectEqual(DeclarationKind.@"union", schema.declarations[ability.child].kind);
    try testing.expectEqual(@as(u32, 3), schema.declarations[ability.child].member_count);
}

test "top-level declarations and an enum schema's event data" {
    var buffers: TestBuffers = .{};
    var diagnostic: Diagnostic = .{};
    _ = try parse_test(
        \\$ = CardsFile
        \\struct CardsFile { cards: []Card }
        \\struct Card { id: bytes, kind: Kind, ops: ?[]Op }
        \\union Kind { attack, skill }
        \\union Op { damage: int, add: Add }
        \\struct Add { card: bytes, times: ?int }
    , &buffers, &diagnostic);
    const enum_schema =
        \\$ = Game
        \\struct Game {
        \\    /// kreate: enum
        \\    union Moment { begins, sacrificed: Sacrificed }
        \\    struct Sacrificed {
        \\        /// kreate: item CardKind
        \\        spent: any,
        \\    }
        \\}
    ;
    _ = try parse(enum_schema, buffers.get(), "game.ziggy-schema", false, &diagnostic);
    try testing.expectError(error.SchemaInvalid, parse_test(enum_schema, &buffers, &diagnostic));
    const with_template =
        \\$ = Game
        \\struct Game {
        \\    /// kreate: enum
        \\    union Moment { begins: Begins }
        \\    struct Begins {
        \\        /// kreate: template Slots
        \\        rules: bytes,
        \\        struct Slots { left: int }
        \\    }
        \\}
    ;
    const parsed = parse(with_template, buffers.get(), "game.ziggy-schema", false, &diagnostic);
    try testing.expectError(error.SchemaInvalid, parsed);
    const expected = "a text template stands in a data file, beside its schema";
    try testing.expectEqualStrings(expected, diagnostic.message());
}

test "schema errors carry the place" {
    var buffers: TestBuffers = .{};
    var diagnostic: Diagnostic = .{};
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "$ = Missing", "undeclared identifier 'Missing'" },
        .{ "$ = A struct A { a: int, a: int }", "duplicate field name" },
        .{ "$ = A struct A { b: int } struct A { c: int }", "duplicate type definition" },
        .{
            "$ = A struct A { b: B, struct A { c: int } struct B { d: int } }",
            "type name collides with one in an outer scope",
        },
        .{ "$ = A struct A { b: int, struct B { c: int } }", "" },
        .{ "$ = A struct A { b: A }", "this struct is part of an infinite loop" },
        .{ "$ = A struct A { b: ?A }", "" },
        .{ "$ = U union U { }", "a union needs at least one case" },
        .{ "$ = A struct A { struct B { c: int } b: B }", "fields must come before declarations" },
        .{ "$ = U union U { a: S, b, struct S { n: int } }", "" },
        .{
            "$ = A struct A { a: S, u: U, union U { b, struct S { n: int } } }",
            "undeclared identifier 'S'",
        },
        .{ "$ = U union U { a, struct S { n: int } b }", "fields must come before declarations" },
        .{ "$ = A struct A { a: int struct B { b: int } }", "" },
        .{ "$ = A struct A { a: int = 1 /// B\n/// B\n union B { b } }", "" },
        .{ "$ = A union A { a: int /// B\n struct B { b: int } }", "" },
        .{ "$ = A union A { a struct B { b: int } }", "expected ',' or '}'" },
        .{ "$ = A union A { a /// B\n struct B { b: int } }", "expected ',' or '}'" },
        .{ "$ = A struct A { a: int /// B\n/// B\n b: int }", "expected ',' or '}'" },
        .{ "$ = A struct A { a: int b: int }", "expected ',' or '}'" },
        .{ "$ = A struct A { a: int /// B\n }", "doc comment on nothing" },
        .{ "$ = ? int", "'?' must touch its type" },
        .{ "$ = ?any", "" },
        .{ "$ = A struct A { /// kreate: item CardKind\n n: ?any }", "" },
        .{
            "$ = A struct A { /// kreate: item CardKind\n n: []?any }",
            "'kreate: item' can't stand on this field",
        },
        .{
            "$ = A struct A { /// kreate: text\n n: int }",
            "'kreate: text' can't stand on this field",
        },
        .{
            "$ = A struct A { /// kreate: item CardKind\n n: bytes }",
            "'kreate: item' can't stand on this field",
        },
        .{
            "$ = A struct A { /// kreate: template T\n n: []bytes, struct T { a: int } }",
            "'kreate: template' can't stand on this field",
        },
        .{
            "/// kreate: template T\n$ = {:}bytes",
            "'kreate: template' can't stand on the root",
        },
        .{ "/// kreate: text\n$ = bytes", "'kreate: text' can't stand on the root" },
        .{
            "/// kreate: enum E\n$ = A struct A { a: int }",
            "'kreate: enum' can't stand on the root",
        },
        .{
            "$ = A /// kreate: enum\nstruct A { a: int }",
            "a marker stands on a field, a union or the root",
        },
        .{
            "$ = A struct A { u: U } /// kreate: enum Name\nunion U { a }",
            "a union is its own enum: write 'kreate: enum'",
        },
        .{
            "$ = A struct A { /// x\n/// kreate: text\n n: bytes }",
            "a marker must be the first doc line",
        },
        .{
            "$ = A struct A { /// kraete: text\n n: bytes }",
            "this doc line comes close to a marker: write '/// kreate: KIND'",
        },
        .{
            "$ = A struct A { /// kreate: range 1 9\n n: float }",
            "'kreate: range' can't stand on this field",
        },
        .{
            "$ = A struct A { /// kreate: range 1 9\n n: []int }",
            "'kreate: range' can't stand on this field",
        },
        .{
            "$ = A struct A { /// kreate: range 9 1\n n: int }",
            "a range has its lower number first: '/// kreate: range 1 100'",
        },
        .{
            "$ = A struct A { u: U, union U { /// kreate: range 1 9\n a: int, b } }",
            "",
        },
        .{
            "$ = A struct A { u: U, union U { /// kreate: range 1 9\n a: ?int } }",
            "",
        },
        .{
            "$ = A struct A { u: U, union U { /// kreate: range 1 9\n a: float } }",
            "'kreate: range' can't stand on this case",
        },
        .{
            "$ = A struct A { u: U, union U { /// kreate: range 1 9\n a } }",
            "'kreate: range' can't stand on this case",
        },
        .{
            "$ = A struct A { u: U, union U { /// kreate: text\n a: bytes } }",
            "only 'kreate: range' stands on a union's case",
        },
        .{ "$ = A // no\nstruct A { a: int }", "expected 'struct' or 'union'" },
        .{ "$ = A struct A { /// x\x00\n a: int }", "a control byte can't stand here" },
        .{ "$ = A struct A { a: int, /// \xc3\n b: int }", "not valid UTF-8" },
        .{ "$ = A struct A { a: int = \x01 }", "a control byte can't stand here" },
    };
    for (cases) |case| {
        const result = parse_test(case[0], &buffers, &diagnostic);
        if (case[1].len == 0) {
            _ = try result;
            continue;
        }
        _ = result catch {
            if (!std.mem.eql(u8, case[1], diagnostic.message())) {
                std.debug.print("{s}\n  got: {s}\n", .{ case[0], diagnostic.message() });
                return error.TestUnexpectedMessage;
            }
            continue;
        };
        std.debug.print("{s}\n  parsed\n", .{case[0]});
        return error.TestExpectedError;
    }
}

test "a type is told as it is written" {
    var buffers: TestBuffers = .{};
    var diagnostic: Diagnostic = .{};
    const source = "$ = A\n\nstruct A {\n    a: ?bytes,\n    b: {:}[]?A,\n    c: int,\n}\n";
    const schema = try parse(source, buffers.get(), "a.ziggy-schema", true, &diagnostic);
    for ([_][]const u8{ "?bytes", "{:}[]?A", "int" }, schema.members) |expected, member| {
        try testing.expectEqualStrings(expected, schema.type_text(member.type));
    }
}
