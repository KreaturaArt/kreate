//! What operators, conditions, variables and built-ins take (spec §6.4, §7), by the types the
//! linker knows (story_types.zig). A type it doesn't know may be any, so a fault stands only
//! where no value could do: what the run may still get right is left to it (§13.3.1).
//!
//! A fault is a sentence for its report, which story_keys.zig gives a place:
//! `'<' takes two numbers or two sets, not a text and a whole number`.

const std = @import("std");
const assert = std.debug.assert;
const unit_names = @import("unit_names.zig");
const unit_instructions = @import("unit_instructions.zig");
const story_tree = @import("story_tree.zig");
const story_types = @import("story_types.zig");

const Opcode = unit_instructions.Opcode;
const Tree = story_tree.Tree;
const Type = story_types.Type;
const Kind = Type.Kind;
const Writer = std.Io.Writer;
const none = story_tree.none;

/// What one place takes: a built-in's argument, or what a condition or an operator needs.
pub const Takes = enum {
    truth,
    whole,
    number,
    set,
    /// A bound of `@range`: a number, or an item for its value.
    bound,
    /// What `@count` counts.
    counted,
    plural,

    fn accepts(takes: Takes, kind: Kind) bool {
        assert(kind != .unknown);
        return switch (takes) {
            .truth => kind == .truth,
            .whole => kind == .whole,
            .number => is_number(kind),
            .set => kind == .set,
            .bound => is_number(kind) or kind == .set,
            .counted => kind == .set or kind == .data,
            .plural => kind == .plural,
        };
    }

    fn words(takes: Takes) []const u8 {
        return switch (takes) {
            .truth => "a truth value",
            .whole => "a whole number",
            .number => "a number",
            .set => "a set",
            .bound => "a number or an item",
            .counted => "a set, a map or an array",
            .plural => "a plural text",
        };
    }

    /// Whether a value of `the_type` may do, as far as it is known.
    pub fn may_take(takes: Takes, the_type: Type) bool {
        return the_type.kind == .unknown or takes.accepts(the_type.kind);
    }
};

/// Each argument of the built-ins whose arguments' types matter; the rest take a name or
/// anything.
const arguments_by_name = std.StaticStringMap([]const Takes).initComptime(.{
    .{ "@random", &.{ .whole, .whole } },
    .{ "@min", &.{ .number, .number } },
    .{ "@max", &.{ .number, .number } },
    .{ "@mod", &.{ .whole, .whole } },
    .{ "@int", &.{.number} },
    .{ "@floor", &.{.number} },
    .{ "@float", &.{.number} },
    .{ "@count", &.{.counted} },
    .{ "@lowest", &.{.set} },
    .{ "@highest", &.{.set} },
    .{ "@range", &.{ .set, .bound, .bound } },
    .{ "@random_item", &.{.set} },
    .{ "@value", &.{.set} },
    .{ "@item", &.{ .set, .whole } },
    .{ "@plural_of", &.{ .number, .plural } },
    .{ "@seed_random", &.{.whole} },
    .{ "@plural", &.{.number} },
    .{ "@style", &.{.set} },
    .{ "@pause", &.{.number} },
});

/// What the built-in `name` takes, none for one that is not checked.
pub fn arguments_of(name: []const u8) []const Takes {
    assert(name.len > 1 and name[0] == '@');
    return arguments_by_name.get(name) orelse &.{};
}

/// `'needs' takes a truth value, not a whole number`.
pub fn write_taken(
    writer: *Writer,
    tree: *const Tree,
    word: []const u8,
    takes: Takes,
    given: Type,
) Writer.Error!void {
    assert(word.len > 0 and !takes.may_take(given));
    try writer.print("'{s}' takes {s}, not ", .{ word, takes.words() });
    try write_type(writer, tree, given);
}

/// Whether values of these types may stand left and right of the operator `opcode`: there are
/// kinds for what isn't known that do.
pub fn may_stand(opcode: Opcode, left: Type, right: Type) bool {
    for (std.enums.values(Kind)) |left_kind| {
        if (left_kind == .unknown) continue;
        if (left.kind != .unknown and left.kind != left_kind) continue;
        for (std.enums.values(Kind)) |right_kind| {
            if (right_kind == .unknown) continue;
            if (right.kind != .unknown and right.kind != right_kind) continue;
            if (stands(opcode, left_kind, right_kind)) return true;
        }
    }
    return false;
}

/// The table of §6.4, as operators.zig works it out.
fn stands(opcode: Opcode, left: Kind, right: Kind) bool {
    assert(left != .unknown and right != .unknown);
    const numbers = is_number(left) and is_number(right);
    const sets = left == .set and right == .set;
    const moved = left == .set and right == .whole;
    return switch (opcode) {
        .multiply, .divide => numbers,
        .add => numbers or sets or moved or joins(left, right),
        .subtract => numbers or sets or moved,
        .equal, .not_equal => numbers or left == right,
        .less, .less_equal, .greater, .greater_equal => numbers or sets,
        .has, .lacks => sets or (left == .text and right == .text),
        else => unreachable,
    };
}

/// A text with anything that prints (§9.5).
fn joins(left: Kind, right: Kind) bool {
    if (left != .text and right != .text) return false;
    return prints(left) and prints(right);
}

/// Whether a value of `kind` has a text: data has none, and a plural text one per number.
pub fn prints(kind: Kind) bool {
    return kind != .data and kind != .plural;
}

fn is_number(kind: Kind) bool {
    return kind == .whole or kind == .decimal;
}

/// An operator as written, and what it takes, or null for one that takes too many pairs to say.
fn operator_words(opcode: Opcode) struct { sign: []const u8, takes: ?[]const u8 } {
    const ordered = "two numbers or two sets";
    const same = "two values of one type";
    const held = "two sets or two texts";
    return switch (opcode) {
        .multiply => .{ .sign = "*", .takes = "two numbers" },
        .divide => .{ .sign = "/", .takes = "two numbers" },
        .add => .{ .sign = "+", .takes = null },
        .subtract => .{ .sign = "-", .takes = null },
        .equal => .{ .sign = "==", .takes = same },
        .not_equal => .{ .sign = "!=", .takes = same },
        .less => .{ .sign = "<", .takes = ordered },
        .less_equal => .{ .sign = "<=", .takes = ordered },
        .greater => .{ .sign = ">", .takes = ordered },
        .greater_equal => .{ .sign = ">=", .takes = ordered },
        .has => .{ .sign = "has", .takes = held },
        .lacks => .{ .sign = "lacks", .takes = held },
        else => unreachable,
    };
}

/// `'<' takes two numbers or two sets, not a text and a whole number`, or `'+' can't take a
/// whole number and a truth value`: those that are known.
pub fn write_operands(
    writer: *Writer,
    tree: *const Tree,
    opcode: Opcode,
    left: Type,
    right: Type,
) Writer.Error!void {
    assert(!may_stand(opcode, left, right));
    assert(left.kind != .unknown or right.kind != .unknown);
    const operator = operator_words(opcode);
    if (operator.takes) |takes| {
        try writer.print("'{s}' takes {s}, not ", .{ operator.sign, takes });
    } else {
        try writer.print("'{s}' can't take ", .{operator.sign});
    }
    if (left.kind != .unknown) try write_type(writer, tree, left);
    if (left.kind != .unknown and right.kind != .unknown) try writer.writeAll(" and ");
    if (right.kind != .unknown) try write_type(writer, tree, right);
}

/// `a whole number`, `an item of 'Spice'`.
pub fn write_type(writer: *Writer, tree: *const Tree, the_type: Type) Writer.Error!void {
    switch (the_type.kind) {
        .unknown => unreachable,
        .whole => try writer.writeAll("a whole number"),
        .decimal => try writer.writeAll("a decimal"),
        .truth => try writer.writeAll("a truth value"),
        .text => try writer.writeAll("a text"),
        .plural => try writer.writeAll("a plural text"),
        .data => try writer.writeAll("data"),
        .set => if (the_type.index == none) {
            try writer.writeAll("a set");
        } else {
            try writer.writeAll("an item of ");
            const name = tree.strings.get(tree.declarations[the_type.index].name);
            try unit_names.write_quoted(writer, "", name);
        },
    }
}

const testing = std.testing;

test "what isn't known may be any, but one known operand can rule all out" {
    try testing.expect(may_stand(.multiply, .unknown, .whole));
    try testing.expect(!may_stand(.multiply, .unknown, .truth));
    try testing.expect(may_stand(.add, .truth, .unknown));
    try testing.expect(may_stand(.add, .truth, .text));
    try testing.expect(!may_stand(.add, .truth, .whole));
    try testing.expect(may_stand(.subtract, .set(none), .whole));
    try testing.expect(!may_stand(.subtract, .whole, .set(none)));
    try testing.expect(!may_stand(.subtract, .set(none), .decimal));
    try testing.expect(may_stand(.equal, .whole, .decimal));
    try testing.expect(!may_stand(.equal, .set(none), .whole));
    try testing.expect(!may_stand(.less, .unknown, .text));
    try testing.expect(may_stand(.has, .text, .unknown));
    try testing.expect(!may_stand(.has, .text, .set(none)));
}

test "a built-in's arguments, and what each takes" {
    try testing.expectEqual(3, arguments_of("@range").len);
    try testing.expectEqual(0, arguments_of("@times").len);
    try testing.expect(Takes.bound.may_take(.set(none)));
    try testing.expect(Takes.bound.may_take(.decimal));
    try testing.expect(!Takes.bound.may_take(.text));
    try testing.expect(Takes.truth.may_take(.unknown));
}
