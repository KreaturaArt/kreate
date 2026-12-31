//! The Zig types a decode reaches from its root type, collected at compile time, so the
//! decoder and the agreement check walk them with an explicit stack and an `inline for` over
//! this table instead of recursing through the types.

const std = @import("std");
const assert = std.debug.assert;

/// The kinds of Zig type kreate_data decodes into.
pub const Kind = enum {
    bool,
    int,
    float,
    /// `[]const u8`: bytes, or an item's name.
    string,
    /// A Zig enum: a union of plain cases, an item, or an area by its path.
    @"enum",
    /// A `union(enum)`: a union whose cases may carry values (a plain case is `void`).
    tagged_union,
    @"struct",
    optional,
    /// `[]const T`: an array.
    slice,
    /// `std.EnumArray(E, V)`: a map whose keys are exactly E's tags.
    enum_array,
    /// `[]const Entry(V)`, or of a `KeyedEntry(K, V)`: a map in written order.
    entries,
    void,
};

/// A map's entry in written order: its key and its value.
pub fn Entry(comptime V: type) type {
    return KeyedEntry([]const u8, V);
}

/// An entry whose key is a tag of `Key`, a Zig enum of the story's areas, for a map marked
/// `kreate: area` (spec §3.6.8).
pub fn KeyedEntry(comptime Key: type, comptime V: type) type {
    comptime assert(Key == []const u8 or @typeInfo(Key) == .@"enum");
    return struct {
        pub const kreate_data_entry = true;
        key: Key,
        value: V,
    };
}

pub fn kind_of(comptime T: type) Kind {
    switch (@typeInfo(T)) {
        .bool => return .bool,
        .int => return .int,
        .float => return .float,
        .@"enum" => return .@"enum",
        .void => return .void,
        .optional => return .optional,
        .@"union" => |info| {
            if (info.tag_type == null) @compileError(@typeName(T) ++ ": a union needs a tag");
            return .tagged_union;
        },
        .@"struct" => {
            if (is_enum_array(T)) return .enum_array;
            return .@"struct";
        },
        .pointer => |info| {
            if (info.size != .slice or !info.attrs.@"const") {
                @compileError(@typeName(T) ++ ": decode into `[]const T` slices");
            }
            if (info.child == u8) return .string;
            if (@typeInfo(info.child) == .@"struct" and @hasDecl(info.child, "kreate_data_entry")) {
                return .entries;
            }
            return .slice;
        },
        else => @compileError(@typeName(T) ++ " can't hold Ziggy data"),
    }
}

/// Whether `T` holds a place: a non-exhaustive Zig enum, `enum(u16) { _ }`, which names a
/// number and not its items (spec §11.3.4.2).
pub fn is_place(comptime T: type) bool {
    return @typeInfo(T) == .@"enum" and @typeInfo(T).@"enum".mode == .nonexhaustive;
}

fn is_enum_array(comptime T: type) bool {
    comptime assert(@typeInfo(T) == .@"struct");
    if (!@hasDecl(T, "Key") or !@hasDecl(T, "Value")) return false;
    if (@TypeOf(T.Key) != type or @TypeOf(T.Value) != type) return false;
    if (@typeInfo(T.Key) != .@"enum") return false;
    return T == std.EnumArray(T.Key, T.Value);
}

/// The types a value of type T holds directly.
fn children(comptime T: type) []const type {
    comptime {
        switch (kind_of(T)) {
            .bool, .int, .float, .string, .@"enum", .void => return &.{},
            .optional => return &.{@typeInfo(T).optional.child},
            .slice, .entries => return &.{@typeInfo(T).pointer.child},
            .enum_array => return &.{T.Value},
            .@"struct" => return @typeInfo(T).@"struct".field_types,
            .tagged_union => return @typeInfo(T).@"union".field_types,
        }
    }
}

/// At most this many distinct types are reached from one root type.
pub const types_max = 256;

/// The comptime branches of a function that walks the table for each of a type's fields, or
/// for each type in it: enough for `types_max` types with some hundred fields each. Every
/// function that does sets it, as the caller, a core's code, has only Zig's own 1000.
pub const evaluation_quota = 10_000_000;

/// Every type reached from Root, Root first; each type once.
pub fn reachable(comptime Root: type) []const type {
    comptime {
        @setEvalBranchQuota(evaluation_quota);
        var types: [types_max]type = undefined;
        types[0] = Root;
        var count: usize = 1;
        var next: usize = 0;
        while (next < count) : (next += 1) {
            for (children(types[next])) |child| {
                const known = for (types[0..count]) |seen| {
                    if (seen == child) break true;
                } else false;
                if (known) continue;
                if (count == types_max) @compileError("more than 256 types reached from " ++
                    @typeName(Root));
                types[count] = child;
                count += 1;
            }
        }
        assert(count >= 1 and types[0] == Root);
        const final = types[0..count].*;
        return &final;
    }
}

/// The index of T in `table`.
pub fn id_of(comptime table: []const type, comptime T: type) u16 {
    comptime {
        @setEvalBranchQuota(evaluation_quota);
        for (table, 0..) |candidate, index| {
            if (candidate == T) return index;
        }
        @compileError(@typeName(T) ++ " is not in the table");
    }
}

test "the table holds every reachable type once" {
    const Kind_ = enum { a, b };
    const Leaf = struct { name: []const u8, kind: Kind_ };
    const Root = struct {
        leaves: []const Leaf,
        optional: ?Leaf,
        by_kind: std.EnumArray(Kind_, u8),
        ordered: []const Entry(u16),
        tagged: union(enum) { none, some: Leaf },
    };
    const table = comptime reachable(Root);
    comptime assert(table[0] == Root);
    try std.testing.expectEqual(Kind.enum_array, kind_of(std.EnumArray(Kind_, u8)));
    try std.testing.expectEqual(Kind.entries, kind_of([]const Entry(u16)));
    try std.testing.expectEqual(Kind.string, kind_of([]const u8));
    const leaf_id = comptime id_of(table, Leaf);
    assert(leaf_id > 0);
    var leaves: u32 = 0;
    inline for (table) |T| leaves += @intFromBool(T == Leaf);
    try std.testing.expectEqual(@as(u32, 1), leaves);
}
