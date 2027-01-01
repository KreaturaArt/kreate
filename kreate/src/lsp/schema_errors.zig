//! The errors of a Ziggy document against its schema, in the words of Ziggy's own server, from
//! the trees that Ziggy's module makes of both. The module's check of them (v0.3.0) isn't
//! used: it goes wrong after a value of the wrong type that is a struct or a union, where it
//! misses errors, says that fields are missing that are there, or ends the program.

const std = @import("std");
const assert = std.debug.assert;
const ziggy = @import("ziggy");

const Allocator = std.mem.Allocator;
const Error = ziggy.schema.Ast.ValidationError;
const Location = ziggy.Tokenizer.Token.Loc;
const Node = ziggy.Ast.Node;

const SchemaToken = SchemaTokenizer.Token;
const SchemaTokenizer = ziggy.schema.Tokenizer;

/// A document and its schema, neither with an error of its own.
pub const Pair = struct {
    schema: *const ziggy.schema.Ast,
    schema_source: [:0]const u8,
    document: *const ziggy.Ast,
    document_source: [:0]const u8,
};

/// The type that a value should have: where it stands in the schema, and the struct or union
/// that it stands in, whose types it may name.
const Type = struct {
    offset: u32,
    scope: u32,
};

/// A field of a struct or a map of the document, by the node of that.
const Field = struct {
    owner: u32,
    name: []const u8,

    const Context = struct {
        pub fn hash(_: Context, field: Field) u64 {
            return std.hash.Wyhash.hash(field.owner, field.name);
        }
        pub fn eql(_: Context, left: Field, right: Field) bool {
            return left.owner == right.owner and std.mem.eql(u8, left.name, right.name);
        }
    };
};

/// All errors, as they stand in the document. What needs more memory than the arena has is
/// for the caller to do without.
pub fn find(arena: Allocator, pair: *const Pair) Allocator.Error![]const Error {
    assert(pair.schema.errors.len == 0);
    assert(pair.document.errors.len == 0);
    var check: Check = .{
        .pair = pair,
        .arena = arena,
        .types = try arena.alloc(?Type, pair.document.nodes.len),
    };
    try check.run();
    std.mem.sort(Error, check.errors.items, {}, stands_before);
    return check.errors.items;
}

fn stands_before(_: void, left: Error, right: Error) bool {
    return left.main_location.start < right.main_location.start;
}

const Check = struct {
    pair: *const Pair,
    arena: Allocator,
    /// Of each node of the document, the type its value should have. Null for what stands in
    /// something that is wrong itself, of which nothing more is said.
    types: []?Type,
    seen: std.HashMapUnmanaged(Field, void, Field.Context, 80) = .empty,
    errors: std.ArrayList(Error) = .empty,

    fn run(check: *Check) Allocator.Error!void {
        const nodes = check.pair.document.nodes;
        assert(nodes[0].tag == .root);
        // The root's type is the second node, after the `$`.
        const root = check.pair.schema.nodes[2].loc.start;
        check.types[0] = .{ .offset = root, .scope = 0 };
        if (nodes.len == 1) return check.look_at_nothing();
        for (nodes[1..], 1..) |*node, index| {
            // A parent stands before what it holds.
            assert(node.parent_idx < index);
            check.types[index] = null;
            const outer = check.types[node.parent_idx] orelse continue;
            check.types[index] = switch (node.tag) {
                .struct_field, .dict_field, .array_element => try check.type_of_part(node, outer),
                else => try check.type_of_value(node, outer),
            };
        }
        for (nodes, 0..) |*node, index| switch (node.tag) {
            .braceless_struct, .struct_h, .struct_v => try check.look_for_missing(@intCast(index)),
            else => {},
        };
    }

    /// An empty document may be a struct without fields, or a `null`.
    fn look_at_nothing(check: *Check) Allocator.Error!void {
        const expected = check.types[0].?;
        const token = check.token_of(expected);
        const start: Location = .{ .start = 0, .end = 0 };
        if (token.tag == .any_kw) return;
        if (check.container_of(expected)) |container| {
            if (check.kind_of(container) == .@"struct") {
                return check.add_missing(0, container, start);
            }
        }
        try check.add_mismatch(.root, start, token);
    }

    /// The type of a struct's field, of a map's or of a list's element, in a value of the type
    /// `outer`, which is of that sort.
    fn type_of_part(check: *Check, node: *const Node, outer: Type) Allocator.Error!?Type {
        const token = check.token_of(outer);
        if (node.tag == .array_element) return if (token.tag == .any_kw) outer else .{
            .offset = token.loc.end,
            .scope = outer.scope,
        };
        const name, const location = check.name_at(node.loc.start);
        const entry = try check.seen.getOrPut(check.arena, .{
            .owner = node.parent_idx,
            .name = name,
        });
        if (entry.found_existing) {
            try check.add(.duplicate_field, location);
        }
        switch (token.tag) {
            // All that stands in an `any` is one.
            .any_kw => return outer,
            .dict_sigil, .opt_dict_sigil => return .{
                .offset = token.loc.end,
                .scope = outer.scope,
            },
            else => {},
        }
        const container = check.container_of(outer).?;
        const field = check.pair.schema.scopes.get(container).?.fields.get(name) orelse {
            if (!entry.found_existing) try check.add(.unknown_field, node.loc);
            return null;
        };
        return check.type_in(field.idx, container).?;
    }

    /// The type of what stands in the value `node`, which should have the type `expected`:
    /// that type, or for a union the one of its case. Null when it is wrong.
    fn type_of_value(check: *Check, node: *const Node, expected: Type) Allocator.Error!?Type {
        const token = check.token_of(expected);
        if (token.tag == .any_kw) return expected;
        const container = check.container_of(expected);
        const kind = if (container) |index| check.kind_of(index) else null;
        const fits = switch (node.tag) {
            .null => is_optional(token.tag),
            .bool => token.tag == .bool_kw or token.tag == .opt_bool_kw,
            .integer => is_number(token.tag),
            .float => token.tag == .float_kw or token.tag == .opt_float_kw,
            .bytes_no_escapes,
            .bytes_escapes_or_invalid,
            .bytes_multiline,
            => token.tag == .bytes_kw or token.tag == .opt_bytes_kw,
            .array_h, .array_v => token.tag == .slice_sigil or token.tag == .opt_slice_sigil,
            .dict_h, .dict_v => token.tag == .dict_sigil or token.tag == .opt_dict_sigil,
            .braceless_struct, .struct_h, .struct_v => kind == .@"struct",
            .@"enum", .@"union" => kind == .@"union",
            else => unreachable,
        };
        if (!fits) {
            try check.add_mismatch(node.tag, node.loc, token);
            return null;
        }
        return switch (node.tag) {
            .@"enum", .@"union" => check.type_of_case(node, container.?),
            else => expected,
        };
    }

    fn type_of_case(check: *Check, node: *const Node, container: u32) Allocator.Error!?Type {
        const name, _ = check.name_at(node.loc.start);
        const field = check.pair.schema.scopes.get(container).?.fields.get(name) orelse {
            try check.add(.unknown_union_case, node.loc);
            return null;
        };
        const inner = check.type_in(field.idx, container);
        const has_value = node.tag == .@"union";
        if (inner) |expected| {
            if (has_value) return expected;
            const text = check.pair.schema.fieldTypeExpr(field.idx).?.loc;
            const value = text.slice(check.pair.schema_source);
            try check.add(.{ .missing_union_value = value }, node.loc);
        } else if (has_value) {
            try check.add(.erroneous_union_case_value, node.loc);
        }
        return null;
    }

    /// Says which fields of its type the struct at `index` doesn't have.
    fn look_for_missing(check: *Check, index: u32) Allocator.Error!void {
        const expected = check.types[index] orelse return;
        const container = check.container_of(expected) orelse return;
        const end = check.pair.document.nodes[index].loc.end;
        assert(end > 0);
        try check.add_missing(index, container, .{ .start = end - 1, .end = end });
    }

    fn add_missing(
        check: *Check,
        owner: u32,
        container: u32,
        location: Location,
    ) Allocator.Error!void {
        const fields = &check.pair.schema.scopes.get(container).?.fields;
        for (fields.keys(), fields.values()) |name, field| {
            if (check.seen.contains(.{ .owner = owner, .name = name })) continue;
            // A field with a default may be left out, and reads as that.
            if (check.pair.schema.fieldDefault(field.idx) != null) continue;
            const expected = check.type_in(field.idx, container).?;
            // A list or a map that isn't there is empty.
            const tag = check.token_of(expected).tag;
            if (is_optional(tag) or tag == .slice_sigil or tag == .dict_sigil) continue;
            try check.add(.{ .missing_field = name }, location);
        }
    }

    fn add(check: *Check, tag: @FieldType(Error, "tag"), at: Location) Allocator.Error!void {
        assert(at.end <= check.pair.document_source.len);
        try check.errors.append(check.arena, .{ .tag = tag, .main_location = at });
    }

    fn add_mismatch(
        check: *Check,
        found: Node.Tag,
        location: Location,
        expected: SchemaToken,
    ) Allocator.Error!void {
        const text = expected.loc.slice(check.pair.schema_source);
        try check.add(.{ .mismatch = .{ .expected = text, .found = found } }, location);
    }

    /// The first token of a type, which says what sort it is.
    fn token_of(check: *const Check, expected: Type) SchemaToken {
        var tokenizer: SchemaTokenizer = .initFrom(expected.offset);
        const token = tokenizer.next(check.pair.schema_source);
        assert(token.tag.isExpr());
        return token;
    }

    /// The struct or the union that a type names, if it is just a name.
    fn container_of(check: *const Check, expected: Type) ?u32 {
        const token = check.token_of(expected);
        const text = token.loc.slice(check.pair.schema_source);
        const name = switch (token.tag) {
            .identifier => text,
            .opt_identifier => text[1..],
            else => return null,
        };
        // Else the schema has an error.
        return check.pair.schema.findContainerType(expected.scope, name).?;
    }

    fn kind_of(check: *const Check, container: u32) enum { @"struct", @"union" } {
        return switch (check.pair.schema.nodes[container].tag) {
            .@"struct" => .@"struct",
            .@"union" => .@"union",
            else => unreachable,
        };
    }

    /// The type of the schema's field at `index`; null for a union's case without a value.
    fn type_in(check: *const Check, index: u32, container: u32) ?Type {
        const expression = check.pair.schema.fieldTypeExpr(index) orelse return null;
        return .{ .offset = expression.loc.start, .scope = container };
    }

    /// The name of a field or a case: of `.a`, `.a(` or `"a"`.
    fn name_at(check: *const Check, start: u32) struct { []const u8, Location } {
        var tokenizer: ziggy.Tokenizer = .{ .lines = 0, .delimiter = .none, .idx = start };
        const token = tokenizer.next(check.pair.document_source, true);
        const text = token.loc.slice(check.pair.document_source);
        const name = switch (token.tag) {
            .identifier => text[1..],
            .union_case, .bytes_no_escapes, .bytes_escapes_or_invalid => text[1 .. text.len - 1],
            else => unreachable,
        };
        return .{ name, token.loc };
    }
};

fn is_optional(tag: SchemaToken.Tag) bool {
    return switch (tag) {
        .opt_int_kw,
        .opt_float_kw,
        .opt_bytes_kw,
        .opt_bool_kw,
        .opt_slice_sigil,
        .opt_dict_sigil,
        .opt_identifier,
        => true,
        else => false,
    };
}

/// Whether an integer is a value of the type.
fn is_number(tag: SchemaToken.Tag) bool {
    return switch (tag) {
        .int_kw, .opt_int_kw, .float_kw, .opt_float_kw => true,
        else => false,
    };
}
