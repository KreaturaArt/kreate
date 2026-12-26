//! A schema's names, as stock ziggy checks them: duplicate fields and declarations, a nested
//! name that collides with an outer one, undeclared types, and types that can only be written
//! as an infinite value. A nested type no field names is fine: an enum schema's unions are.
//! It resolves every named type to its declaration.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const Buffers = schema_module.Buffers;
const Diagnostic = @import("diagnostic.zig").Diagnostic;
const none = schema_module.none;

pub fn check(
    schema: *const Schema,
    buffers: Buffers,
    path: []const u8,
    diagnostic: *Diagnostic,
) error{SchemaInvalid}!void {
    assert(schema.declarations.len <= buffers.declarations.len);
    assert(schema.types.len <= buffers.types.len);
    const resolver: Resolver = .{
        .schema = schema,
        .buffers = buffers,
        .path = path,
        .diagnostic = diagnostic,
    };
    try resolver.check_duplicates();
    try resolver.resolve_names();
    try resolver.check_finite();
}

const Resolver = struct {
    schema: *const Schema,
    buffers: Buffers,
    path: []const u8,
    diagnostic: *Diagnostic,

    fn check_duplicates(resolver: *const Resolver) error{SchemaInvalid}!void {
        const schema = resolver.schema;
        for (schema.declarations, 0..) |declaration, index| {
            const first = declaration.first_member;
            for (first..first + declaration.member_count) |member| {
                for (first..member) |earlier| {
                    const name = schema.member_name(@intCast(member));
                    if (std.mem.eql(u8, name, schema.member_name(@intCast(earlier)))) {
                        return resolver.fail(
                            schema.members[member].name_start,
                            "duplicate field name",
                            .{},
                        );
                    }
                }
            }
            const name = schema.declaration_name(@intCast(index));
            for (schema.declarations[0..index], 0..) |earlier, earlier_index| {
                if (earlier.parent == declaration.parent and
                    std.mem.eql(u8, schema.declaration_name(@intCast(earlier_index)), name))
                {
                    return resolver.fail(declaration.name_start, "duplicate type definition", .{});
                }
            }
            if (declaration.parent != none) {
                const outer = schema.declarations[declaration.parent].parent;
                if (resolver.lookup(name, outer) != null) {
                    return resolver.fail(
                        declaration.name_start,
                        "type name collides with one in an outer scope",
                        .{},
                    );
                }
            }
        }
    }

    /// The declaration named `name` seen from `scope`: its own declarations, then each outer
    /// scope's, then the top level's.
    fn lookup(resolver: *const Resolver, name: []const u8, scope: u32) ?u32 {
        const schema = resolver.schema;
        var current = scope;
        var depth: u32 = 0;
        while (depth <= limits.parser_nesting_max) : (depth += 1) {
            for (schema.declarations, 0..) |declaration, index| {
                if (declaration.parent == current and
                    std.mem.eql(u8, schema.declaration_name(@intCast(index)), name))
                {
                    return @intCast(index);
                }
            }
            if (current == none) return null;
            current = schema.declarations[current].parent;
        }
        unreachable;
    }

    fn resolve_names(resolver: *const Resolver) error{SchemaInvalid}!void {
        const schema = resolver.schema;
        for (resolver.buffers.types[0..schema.types.len]) |*type_expression| {
            if (type_expression.tag != .named) continue;
            const name = schema.source[type_expression.start..type_expression.end];
            const found = resolver.lookup(name, type_expression.scope) orelse
                return resolver.fail(type_expression.start, "undeclared identifier '{s}'", .{name});
            assert(found < schema.declarations.len);
            type_expression.child = found;
        }
    }

    /// A struct is finite when every field is; a union when one case is. A field is finite
    /// unless it names a type that isn't, as `?T`, `[]T` and `{:}T` may be empty. The rounds
    /// mark what is finite until nothing changes; what is left loops forever.
    fn check_finite(resolver: *const Resolver) error{SchemaInvalid}!void {
        const schema = resolver.schema;
        const declarations = resolver.buffers.declarations[0..schema.declarations.len];
        for (declarations) |*declaration| declaration.finite = false;
        var changed = true;
        var rounds: u32 = 0;
        while (changed) : (rounds += 1) {
            assert(rounds <= declarations.len);
            changed = false;
            for (declarations, 0..) |*declaration, index| {
                if (declaration.finite) continue;
                if (resolver.is_finite(@intCast(index))) {
                    declaration.finite = true;
                    changed = true;
                }
            }
        }
        for (declarations) |declaration| {
            if (declaration.finite) continue;
            return resolver.fail(declaration.name_start, "this {t} is part of an infinite loop", .{
                declaration.kind,
            });
        }
    }

    fn is_finite(resolver: *const Resolver, index: u32) bool {
        const schema = resolver.schema;
        assert(!schema.declarations[index].finite);
        const kind = schema.declarations[index].kind;
        for (schema.members_of(index)) |member| {
            const finite = member.type == none or resolver.type_is_finite(member.type);
            if (kind == .@"union" and finite) return true;
            if (kind == .@"struct" and !finite) return false;
        }
        return kind == .@"struct";
    }

    fn type_is_finite(resolver: *const Resolver, index: u32) bool {
        const found = resolver.schema.types[index];
        if (found.optional or found.tag != .named) return true;
        assert(found.child != none);
        return resolver.schema.declarations[found.child].finite;
    }

    fn fail(
        resolver: *const Resolver,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{SchemaInvalid} {
        resolver.diagnostic.set(resolver.path, resolver.schema.source, offset, format, arguments);
        return error.SchemaInvalid;
    }
};
