//! The struct that types a text template's slots (spec §3.6.11): `kreate: template NAME` names
//! a struct declared around its field, or in the root struct. It is a type only, which no field
//! has, and each of its fields is a slot: a `bool`, `int`, `float` or `bytes`, an optional of
//! one, or an `any` marked `kreate: item NAME`, which may be null.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const schema_module = @import("schema.zig");
const schema_resolve = @import("schema_resolve.zig");
const Schema = schema_module.Schema;
const Buffers = schema_module.Buffers;
const Marker = schema_module.Marker;
const Diagnostic = @import("diagnostic.zig").Diagnostic;
const none = schema_module.none;

/// The struct that `marker`, of a field of `holder`, names, or null if it names none.
fn slots_of(schema: *const Schema, holder: u32, marker: Marker) ?u32 {
    assert(marker.kind == .template and marker.name.len > 0);
    assert(holder < schema.declarations.len);
    const found = schema_resolve.lookup(schema, marker.name, holder) orelse none;
    if (is_nested_struct(schema, found)) return found;
    const root = root_struct(schema) orelse return null;
    const in_root = schema_resolve.lookup(schema, marker.name, root) orelse return null;
    return if (is_nested_struct(schema, in_root)) in_root else null;
}

fn is_nested_struct(schema: *const Schema, declaration: u32) bool {
    if (declaration == none) return false;
    const found = schema.declarations[declaration];
    return found.kind == .@"struct" and found.parent != none;
}

/// The struct the root is, or holds a map or an array of.
fn root_struct(schema: *const Schema) ?u32 {
    var at = schema.root_type;
    for (0..limits.data_nesting_max + 1) |_| {
        const found = schema.types[at];
        switch (found.tag) {
            .slice, .map => at = found.child,
            .named => return found.child,
            .bytes, .int, .float, .bool, .any => return null,
        }
    }
    unreachable;
}

/// Finds each text template's slots, and marks their structs, and each template's marker, in
/// `buffers`, which hold the schema: every marker stands on a type it fits (schema_markers.zig).
pub fn check(
    schema: *const Schema,
    buffers: Buffers,
    path: []const u8,
    has_document: bool,
    diagnostic: *Diagnostic,
) error{SchemaInvalid}!void {
    assert(schema.declarations.len <= buffers.declarations.len);
    const checker: Checker = .{ .schema = schema, .path = path, .diagnostic = diagnostic };
    var count: u32 = 0;
    for (schema.declarations, 0..) |declaration, holder| {
        const first = declaration.first_member;
        for (buffers.members[first..][0..declaration.member_count]) |*member| {
            const marker = member.marker;
            if (marker.kind != .template) continue;
            if (!has_document) {
                return checker.fail(marker.start, "a text template stands in a data file, " ++
                    "beside its schema", .{});
            }
            const slots = slots_of(schema, @intCast(holder), marker) orelse
                return checker.fail_name(@intCast(holder), marker);
            buffers.declarations[slots].holds_slots = true;
            member.marker.slots = slots;
            count += 1;
        }
    }
    if (count == 0) return;
    for (schema.declarations, 0..) |declaration, index| {
        if (declaration.holds_slots) try checker.check_slots(@intCast(index));
    }
    for (schema.types) |found| {
        if (found.tag != .named or !schema.declarations[found.child].holds_slots) continue;
        return checker.fail(found.start, "'{s}' holds a text template's slots, so no value " ++
            "is one", .{schema.declaration_name(found.child)});
    }
}

const Checker = struct {
    schema: *const Schema,
    path: []const u8,
    diagnostic: *Diagnostic,

    /// The marker names no struct: which it was meant to name, of those it could.
    fn fail_name(checker: *const Checker, holder: u32, marker: Marker) error{SchemaInvalid} {
        const schema = checker.schema;
        var nearest: core.nearest.Nearest = .init(marker.name);
        for (0..schema.declarations.len) |declaration| {
            const name = schema.declaration_name(@intCast(declaration));
            const other: Marker = .{ .kind = .template, .name = name };
            if (slots_of(schema, holder, other) != null) nearest.offer(name);
        }
        const failure = checker.fail(marker.start, "'{s}' names no struct declared in the root " ++
            "struct or around this field", .{marker.name});
        const start = marker.name_start(schema.source);
        if (nearest.found()) |name| checker.diagnostic.suggestion = .{
            .start = start,
            .end = start + @as(u32, @intCast(marker.name.len)),
            .text = name,
        };
        return failure;
    }

    fn check_slots(checker: *const Checker, declaration: u32) error{SchemaInvalid}!void {
        const schema = checker.schema;
        assert(schema.declarations[declaration].kind == .@"struct");
        const members = schema.members_of(declaration);
        if (members.len > limits.text_template_slots_max) {
            const past = members[limits.text_template_slots_max];
            return checker.fail(past.name_start, "a text template has at most {d} slots", .{
                limits.text_template_slots_max,
            });
        }
        const first = schema.declarations[declaration].first_member;
        for (members, first..) |member, index| {
            const name = schema.member_name(@intCast(index));
            if (core.keywords.is_keyword(name)) {
                return checker.fail(member.name_start, "'{s}' is a keyword, so no slot's name", .{
                    name,
                });
            }
            const found = schema.types[member.type];
            const fits = switch (found.tag) {
                .bool, .int, .float, .bytes => member.marker.kind == .none,
                .any => member.marker.kind == .item,
                .slice, .map, .named => false,
            };
            if (!fits) {
                return checker.fail(member.name_start, "the slot '{s}' is a bool, int, float " ++
                    "or bytes without a marker, or an any marked 'kreate: item'", .{name});
            }
        }
    }

    fn fail(
        checker: *const Checker,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{SchemaInvalid} {
        checker.diagnostic.set(checker.path, checker.schema.source, offset, format, arguments);
        return error.SchemaInvalid;
    }
};

const testing = std.testing;

const TestBuffers = struct {
    declarations: [8]schema_module.Declaration = undefined,
    members: [64]schema_module.Member = undefined,
    types: [64]schema_module.Type = undefined,

    fn parse(buffers: *TestBuffers, source: []const u8, diagnostic: *Diagnostic) !Schema {
        return schema_module.parse(source, .{
            .declarations = &buffers.declarations,
            .members = &buffers.members,
            .types = &buffers.types,
        }, "cards.ziggy-schema", true, diagnostic);
    }
};

test "§3.6.11: a text template's slots are a struct around its field, or in the root's" {
    var buffers: TestBuffers = .{};
    var diagnostic: Diagnostic = .{};
    const schema = try buffers.parse(
        \\/// kreate: enum CardKind
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    /// kreate: template CardText 80
        \\    /// The rules text.
        \\    rules: bytes,
        \\    upgrade: ?Upgrade,
        \\    other: ?Other,
        \\
        \\    struct CardText {
        \\        damage: int,
        \\        weight: ?float,
        \\        burns: bool,
        \\        player: ?bytes,
        \\        /// kreate: item CardKind
        \\        summons: any,
        \\    }
        \\    struct Upgrade {
        \\        /// kreate: template CardText
        \\        rules: ?bytes,
        \\        /// kreate: template Own
        \\        more: ?bytes,
        \\
        \\        struct Own { left: int }
        \\    }
        \\}
        \\struct Other {
        \\    /// kreate: template CardText
        \\    rules: bytes,
        \\}
    , &diagnostic);
    const names = [_][]const u8{ "CardText", "CardText", "Own", "CardText" };
    var found: u32 = 0;
    for (schema.declarations, 0..) |declaration, holder| {
        const name = schema.declaration_name(@intCast(holder));
        const is_slots = std.mem.eql(u8, name, "CardText") or std.mem.eql(u8, name, "Own");
        try testing.expectEqual(is_slots, declaration.holds_slots);
        for (schema.members_of(@intCast(holder))) |member| {
            if (member.marker.kind != .template) continue;
            const slots = member.marker.slots;
            try testing.expectEqualStrings(names[found], schema.declaration_name(slots));
            found += 1;
        }
    }
    try testing.expectEqual(names.len, found);
    const rules = schema.members[schema.find_member(0, "rules").?];
    try testing.expectEqual(80, rules.marker.limit);
}

fn expect_message(source: []const u8, expected: []const u8) !void {
    var buffers: TestBuffers = .{};
    var diagnostic: Diagnostic = .{};
    try testing.expectError(error.SchemaInvalid, buffers.parse(source, &diagnostic));
    try testing.expectEqualStrings(expected, diagnostic.message());
}

const no_struct = "'T' names no struct declared in the root struct or around this field";
const no_slot = "the slot 'a' is a bool, int, float or bytes without a marker, or an any " ++
    "marked 'kreate: item'";

test "§13.2.7: a template's NAME is no struct in reach, and a field is no slot" {
    const marked = "$ = A struct A { /// kreate: template T\n t: bytes ";
    try expect_message(marked ++ "}", no_struct);
    try expect_message(marked ++ ", union T { a } }", no_struct);
    try expect_message(marked ++ "} struct T { a: int }", no_struct);
    try expect_message(marked ++ ", b: B } struct B { b: int, struct T { a: int } }", no_struct);
    try expect_message(marked ++ ", struct T { a: []int } }", no_slot);
    try expect_message(marked ++ ", struct T { a: {:}int } }", no_slot);
    try expect_message(marked ++ ", struct T { a: A } }", no_slot);
    try expect_message(marked ++ ", struct T { a: any } }", no_slot);
    try expect_message(marked ++ ", struct T { /// kreate: item E\n a: []any } }", no_slot);
    try expect_message(marked ++ ", struct T { /// kreate: text\n a: bytes } }", no_slot);
    try expect_message(marked ++ ", struct T { cue: int } }", "'cue' is a keyword, so no " ++
        "slot's name");
    try expect_message(marked ++ ", held: ?T, struct T { a: int } }", "'T' holds a text " ++
        "template's slots, so no value is one");
}

test "§13.1: a text template has 32 slots at most" {
    var buffer: [1024]u8 = undefined;
    for ([_]u32{ limits.text_template_slots_max, limits.text_template_slots_max + 1 }) |count| {
        var source: std.Io.Writer = .fixed(&buffer);
        try source.writeAll("$ = A struct A { /// kreate: template T\n t: bytes, struct T { ");
        for (0..count) |index| try source.print("s{d}: int, ", .{index});
        try source.writeAll("} }");
        var buffers: TestBuffers = .{};
        var diagnostic: Diagnostic = .{};
        const result = buffers.parse(source.buffered(), &diagnostic);
        if (count <= limits.text_template_slots_max) {
            _ = try result;
        } else {
            try testing.expectError(error.SchemaInvalid, result);
            const expected = "a text template has at most 32 slots";
            try testing.expectEqualStrings(expected, diagnostic.message());
        }
    }
}
