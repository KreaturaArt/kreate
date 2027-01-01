//! The defaults of a schema's fields (spec §3.6.4), once every type and marker is known: each is
//! checked as a document of its field's type, under the field's marker, so it fits the type,
//! is `null` only for a `?T` and stands in a `range`. A default holds no struct or map, and a
//! field marked `text`, `plural`, `template`, `area` or `character` takes none, so translated
//! texts and the host's paths stand where the data file writes them.

const std = @import("std");
const assert = std.debug.assert;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const MarkerKind = schema_module.MarkerKind;
const document_module = @import("document.zig");
const Document = document_module.Document;
const check_value = @import("check.zig").check_value;
const Diagnostic = @import("diagnostic.zig").Diagnostic;

pub fn check(
    schema: *const Schema,
    path: []const u8,
    diagnostic: *Diagnostic,
) error{SchemaInvalid}!void {
    assert(schema.members.len <= std.math.maxInt(u32));
    var given: u32 = 0;
    for (schema.declarations, 0..) |declaration, declaration_index| {
        const first = declaration.first_member;
        for (schema.members_of(@intCast(declaration_index)), first..) |member, index| {
            if (!member.default.is_given()) continue;
            assert(declaration.kind == .@"struct");
            try check_default(schema, @intCast(index), path, diagnostic);
            given += 1;
        }
    }
    assert(given <= schema.members.len);
}

fn check_default(
    schema: *const Schema,
    member_index: u32,
    path: []const u8,
    diagnostic: *Diagnostic,
) error{SchemaInvalid}!void {
    const member = schema.members[member_index];
    assert(member.default.is_given() and member.type != schema_module.none);
    if (takes_no_default(member.marker.kind)) {
        diagnostic.set(path, schema.source, member.default.start, "a field marked " ++
            "'kreate: {s}' takes no default", .{@tagName(member.marker.kind)});
        return error.SchemaInvalid;
    }
    // The default's nodes follow each other, all inside its span.
    for (schema.default_nodes[member.default.node..]) |node| {
        if (node.start >= member.default.end) break;
        const what = kind_taken_not(node.tag) orelse continue;
        const message = "kreate takes no {s} as a default";
        diagnostic.set(path, schema.source, node.start, message, .{what});
        return error.SchemaInvalid;
    }
    const empty: Document = .{ .source = schema.source, .nodes = &.{} };
    const document = schema.read_defaults(empty);
    const value = schema.default_value(member_index).?;
    check_value(&document, schema, value, member.type, member.marker, path, diagnostic) catch
        return error.SchemaInvalid;
}

/// What a default may not be, as kreate reads it: it takes no memory of the decode's, so no
/// string or list, and no struct or map, as Ziggy's defaults hold none.
fn kind_taken_not(tag: document_module.NodeTag) ?[]const u8 {
    return switch (tag) {
        .string, .string_escaped, .string_lines => "string",
        .array => "list",
        .@"struct" => "struct",
        .map => "map",
        .field, .entry => unreachable,
        .@"union", .@"enum", .integer, .float, .true, .false, .null => null,
    };
}

/// Text the reader sees, translated, or a path for the host: written where the data file has it.
fn takes_no_default(kind: MarkerKind) bool {
    return switch (kind) {
        .text, .plural, .template, .area, .character => true,
        .none, .@"enum", .item, .range => false,
    };
}

const testing = std.testing;

const TestBuffers = struct {
    declarations: [16]schema_module.Declaration = undefined,
    members: [32]schema_module.Member = undefined,
    types: [32]schema_module.Type = undefined,
    default_nodes: [32]document_module.Node = undefined,

    fn get(buffers: *TestBuffers) schema_module.Buffers {
        return .{
            .declarations = &buffers.declarations,
            .members = &buffers.members,
            .types = &buffers.types,
            .default_nodes = &buffers.default_nodes,
        };
    }
};

fn parse_test(source: []const u8, diagnostic: *Diagnostic) schema_module.Error!Schema {
    const buffers = struct {
        var value: TestBuffers = .{};
    };
    return schema_module.parse(source, buffers.value.get(), "a.ziggy-schema", true, diagnostic);
}

test "a field's default is read where it is written, and read as a value" {
    var diagnostic: Diagnostic = .{};
    const source =
        \\$ = Root
        \\struct Root {
        \\    count: int = 0x10,
        \\    maybe: ?int = null,
        \\    ratio: float = 1,
        \\    lit: bool = true,
        \\    kind: Kind = .custom(.max(3)),
        \\    plain: Size = .small,
        \\    /// kreate: item CardKind
        \\    summons: ?any = .moth,
        \\    /// kreate: range 1 9
        \\    level: int = 9,
        \\    last: int = -1,
        \\    any_value: any = null,
        \\    written: int,
        \\
        \\    union Kind { big, custom: Limit }
        \\    union Size { small, big }
        \\    union Limit { max: ?int }
        \\}
    ;
    const schema = try parse_test(source, &diagnostic);
    const root = schema.types[schema.root_type].child;
    const expected = [_][]const u8{
        "0x10", "null", "1", "true", ".custom(.max(3))", ".small", ".moth", "9", "-1", "null",
    };
    const first = schema.declarations[root].first_member;
    for (expected, first..) |text, member| {
        try testing.expectEqualStrings(text, schema.default_text(@intCast(member)).?);
    }
    const written: u32 = first + @as(u32, expected.len);
    try testing.expectEqual(null, schema.default_text(written));
    try testing.expectEqual(null, schema.default_value(written));
    // A document reads a default as a value of its own, the case's value too.
    const empty: Document = .{ .source = "", .nodes = &.{} };
    const document = schema.read_defaults(empty);
    const kind = schema.default_value(first + 4).?;
    try testing.expect(document_module.is_default(kind));
    try testing.expectEqualStrings("custom", document.name(kind));
    const limit = document.value(kind);
    try testing.expectEqualStrings("max", document.name(limit));
    try testing.expectEqualStrings("3", document.text(document.value(limit)));
}

fn no_kind(comptime kind: []const u8) []const u8 {
    return "kreate takes no " ++ kind ++ " as a default";
}

fn no_default(comptime kind: []const u8) []const u8 {
    return "a field marked 'kreate: " ++ kind ++ "' takes no default";
}

test "a default that doesn't fit is the schema's error, at the default" {
    var diagnostic: Diagnostic = .{};
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "a: int = 1.5", "1.5", "expected an int, found a float" },
        .{ "a: int = null", "null", "null for a type that isn't optional" },
        .{ "/// kreate: item K\n a: any = null", "null", "null for a type that isn't optional" },
        .{ "a: int = ", "}", "expected a value" },
        .{ "a: int = 1 b: int", "b", "expected ',' or '}'" },
        .{ "a: bytes = \"x\"", "\"x\"", "kreate takes no string as a default" },
        .{ "a: []int = [1]", "[", "kreate takes no list as a default" },
        .{ "a: K = .b(\"x\"), union K { b: bytes }", "\"x\"", no_kind("string") },
        .{ "a: ?S = .{ .b = 1 }, struct S { b: int }", ".{", no_kind("struct") },
        .{ "a: {:}int = {}", "{", "kreate takes no map as a default" },
        .{ "a: K = .c, union K { b }", ".c", "K has no case 'c'" },
        .{ "a: K = .b, union K { b: int }", ".b", "the case 'b' carries a value: '.b(…)'" },
        .{ "/// kreate: range 1 9\n a: int = 10", "10", "10 is not from 1 to 9" },
        .{ "/// kreate: item K\n a: any = 1", "1", "expected an item ('.name') of K" },
        .{ "/// kreate: text\n a: bytes = \"x\"", "\"x\"", no_default("text") },
        .{ "/// kreate: plural\n a: []bytes = []", "[]", no_default("plural") },
        .{ "/// kreate: character\n a: ?bytes = null", "null", no_default("character") },
        .{ "u: U, union U { a = 1 }", "=", "a union's case takes no default" },
    };
    var source_buffer: [256]u8 = undefined;
    for (cases) |case| {
        const source = try std.fmt.bufPrint(&source_buffer, "$ = A struct A {{ {s} }}", .{case[0]});
        if (parse_test(source, &diagnostic)) |_| {
            std.debug.print("{s}\n  parsed\n", .{case[0]});
            return error.TestExpectedError;
        } else |_| {}
        try testing.expectEqualStrings(case[2], diagnostic.message());
        const at = std.mem.indexOfPos(u8, source, 4, "=").?;
        const offset = std.mem.indexOfPos(u8, source, at, case[1]).?;
        const place = @import("diagnostic.zig").line_and_column(source, @intCast(offset));
        try testing.expectEqual(place.line, diagnostic.line);
        try testing.expectEqual(place.column, diagnostic.column);
    }
}

test "a schema with defaults needs room for their nodes" {
    var diagnostic: Diagnostic = .{};
    var declarations: [4]schema_module.Declaration = undefined;
    var members: [4]schema_module.Member = undefined;
    var types: [4]schema_module.Type = undefined;
    const buffers: schema_module.Buffers = .{
        .declarations = &declarations,
        .members = &members,
        .types = &types,
    };
    const source = "$ = A struct A { a: int = 1 }";
    const parsed = schema_module.parse(source, buffers, "a.ziggy-schema", true, &diagnostic);
    try testing.expectError(error.SchemaBufferFull, parsed);
    _ = try schema_module.parse("$ = A struct A { a: int }", buffers, "a", true, &diagnostic);
}
