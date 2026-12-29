//! The operators (operators.zig) on each type they take, and their errors.

const std = @import("std");
const testing = std.testing;
const values = @import("values.zig");
const operators = @import("operators.zig");

const Value = values.Value;
const Heap = values.Heap;
const Enums = values.Enums;
const Binary = operators.Binary;

/// `enum Spice: .saffron, .clove, .mace = 5` and `enum Mood: .calm, .wild`.
const enums: Enums = .{
    .item_starts = &.{ 0, 3, 5 },
    .item_values = &.{ 1, 2, 5, 1, 2 },
    .item_names = &.{ "saffron", "clove", "mace", "calm", "wild" },
    .enum_names = &.{ "Spice", "Mood" },
};
const spice = 0;
const mood = 1;

var heap_words: [256]u64 = undefined;

fn fresh() operators.Context {
    heap = .{ .words = &heap_words };
    return .{ .heap = &heap, .enums = &enums };
}

var heap: Heap = undefined;

fn item(enum_index: u32, place: u32) !Value {
    return values.item(&heap, &enums, enum_index, place);
}

fn binary(context: operators.Context, operator: Binary, left: Value, right: Value) !Value {
    return operators.binary(context, operator, left, right);
}

fn expect_truth(expected: bool, result: anyerror!Value) !void {
    try testing.expectEqual(Value{ .truth = expected }, try result);
}

fn printed(context: operators.Context, value: Value) ![]const u8 {
    const buffer = struct {
        var bytes: [2048]u8 = undefined;
    };
    var writer: std.Io.Writer = .fixed(&buffer.bytes);
    try operators.write_value(context, &writer, value);
    return writer.buffered();
}

test "whole numbers wrap, and divide toward zero" {
    const context = fresh();
    const seven: Value = .{ .whole = 7 };
    const minus_two: Value = .{ .whole = -2 };
    const product = try binary(context, .multiply, seven, minus_two);
    try testing.expectEqual(Value{ .whole = -14 }, product);
    try testing.expectEqual(Value{ .whole = -3 }, try binary(context, .divide, seven, minus_two));
    try testing.expectEqual(Value{ .whole = 5 }, try binary(context, .add, seven, minus_two));
    try testing.expectEqual(Value{ .whole = 9 }, try binary(context, .subtract, seven, minus_two));
    const max: Value = .{ .whole = std.math.maxInt(i32) };
    const min: Value = .{ .whole = std.math.minInt(i32) };
    try testing.expectEqual(min, try binary(context, .add, max, .{ .whole = 1 }));
    try testing.expectEqual(min, try binary(context, .divide, min, .{ .whole = -1 }));
    try testing.expectEqual(min, try operators.negate(min));
    try testing.expectError(error.DivisionByZero, binary(context, .divide, seven, .{ .whole = 0 }));
}

test "a decimal on either side makes a decimal" {
    const context = fresh();
    const half: Value = .{ .decimal = 0.5 };
    const three: Value = .{ .whole = 3 };
    try testing.expectEqual(Value{ .decimal = 3.5 }, try binary(context, .add, three, half));
    try testing.expectEqual(Value{ .decimal = 6 }, try binary(context, .divide, three, half));
    try testing.expectEqual(Value{ .decimal = -0.5 }, try operators.negate(half));
    const zero: Value = .{ .decimal = 0 };
    try testing.expectError(error.DivisionByZero, binary(context, .divide, half, zero));
    try expect_truth(true, binary(context, .equal, three, .{
        .decimal = 3,
    }));
    try expect_truth(true, binary(context, .less, half, three));
    try expect_truth(false, binary(context, .greater_equal, half, three));
}

test "text joins with anything, which prints as §9.5 says" {
    var context = fresh();
    const coins = try heap.add_text("coins: ");
    const joined = try binary(context, .add, coins, .{ .whole = 7 });
    try testing.expectEqualStrings("coins: 7", try printed(context, joined));
    try testing.expectEqualStrings("2.5", try printed(context, .{ .decimal = 2.5 }));
    try testing.expectEqualStrings("2", try printed(context, .{ .decimal = 2 }));
    try testing.expectEqualStrings("true", try printed(context, .{ .truth = true }));
    context.format.decimal_sign = ",";
    try testing.expectEqualStrings("0,25", try printed(context, .{ .decimal = 0.25 }));
    const data: Value = .{ .data = .{ .data_file = 0, .node = 0, .type = 0 } };
    try testing.expectError(error.NotPrintable, binary(context, .add, coins, data));
    const long = try heap.add_text(&@as([1000]u8, @splat('x')));
    try testing.expectError(error.TextTooLong, binary(context, .add, long, long));
    try testing.expectError(error.TextTooLong, heap.add_text(&@as([1025]u8, @splat('x'))));
}

test "a set prints its items by value, ties by enum name" {
    const context = fresh();
    const both = try binary(context, .add, try item(spice, 2), try item(mood, 0));
    const three = try binary(context, .add, both, try item(spice, 0));
    try testing.expectEqualStrings("calm, saffron, mace", try printed(context, three));
    try testing.expectEqualStrings("", try printed(context, values.empty_set(&heap)));
}

test "sets join, part and move within their enum" {
    const context = fresh();
    const all = try values.all_items(&heap, &enums, spice);
    const without = try binary(context, .subtract, all, try item(spice, 1));
    try testing.expectEqualStrings("saffron, mace", try printed(context, without));
    // `.saffron + 1` is `.clove`; `.clove + 1` has no item of value 3, so it is dropped.
    const moved = try binary(context, .add, all, .{ .whole = 1 });
    try testing.expectEqualStrings("clove", try printed(context, moved));
    const back = try binary(context, .subtract, all, .{ .whole = 3 });
    try testing.expectEqualStrings("clove", try printed(context, back));
    const none = try binary(context, .subtract, all, all);
    try testing.expectEqual(@as(u32, 0), none.set.words);
    const empty = values.empty_set(&heap);
    try expect_truth(true, binary(context, .equal, none, empty));
    try testing.expectEqual(@as(u32, 3), operators.count(context, all.set));
}

test "sets compare by their items' values, and has holds every item" {
    const context = fresh();
    const low = try binary(context, .add, try item(spice, 0), try item(spice, 1));
    const high = try item(spice, 2);
    const empty = values.empty_set(&heap);
    try expect_truth(true, binary(context, .less, low, high));
    try expect_truth(false, binary(context, .greater, low, high));
    try expect_truth(true, binary(context, .less_equal, low, high));
    try expect_truth(false, binary(context, .less, low, empty));
    try expect_truth(true, binary(context, .has, low, try item(spice, 1)));
    try expect_truth(false, binary(context, .has, low, high));
    try expect_truth(false, binary(context, .has, low, empty));
    try expect_truth(true, binary(context, .lacks, low, high));
    try expect_truth(false, binary(context, .equal, low, high));
}

test "texts compare and contain" {
    const context = fresh();
    const harbour = try heap.add_text("harbour");
    const bour = try heap.add_text("bour");
    try expect_truth(true, binary(context, .has, harbour, bour));
    try expect_truth(false, binary(context, .has, bour, harbour));
    try expect_truth(false, binary(context, .equal, harbour, bour));
}

test "any other combination is a type error" {
    const context = fresh();
    const truth: Value = .{ .truth = true };
    const one: Value = .{ .whole = 1 };
    const spices = try values.all_items(&heap, &enums, spice);
    const text = try heap.add_text("x");
    try testing.expectError(error.TypeMismatch, binary(context, .add, truth, one));
    try testing.expectError(error.TypeMismatch, binary(context, .multiply, spices, one));
    try testing.expectError(error.TypeMismatch, binary(context, .equal, text, one));
    try testing.expectError(error.TypeMismatch, binary(context, .less, text, text));
    try testing.expectError(error.TypeMismatch, binary(context, .has, spices, text));
    try testing.expectError(error.TypeMismatch, operators.not(one));
    try testing.expectError(error.TypeMismatch, operators.negate(text));
    try testing.expectError(error.TypeMismatch, operators.truth_of(one));
}

test "the heap is full, not overrun" {
    _ = fresh();
    var small_words: [2]u64 = undefined;
    var small: Heap = .{ .words = &small_words };
    try testing.expectError(error.HeapFull, small.add_text(&@as([17]u8, @splat('x'))));
    _ = try small.add_text(&@as([16]u8, @splat('x')));
}

test "§10.5: a text with a translation is itself but where it prints translated" {
    var context = fresh();
    const moth = try heap.add_translated("Moth", "Motte, die");
    const plain = try heap.add_text("Moth");
    try testing.expect((try operators.binary(context, .equal, moth, plain)).truth);
    const joined = try operators.binary(context, .add, moth, .{ .decimal = 0.5 });
    try testing.expectEqual(joined.heap_end(0), heap.top);
    const alone = try operators.binary(context, .add, plain, .{ .decimal = 0.5 });
    try testing.expectEqual(values.Text.none, alone.text.translation_bytes);
    // Moved down, it keeps its translation.
    heap.move_down(joined.text.start, 0, joined.text.words());
    const moved = joined.relocate(joined.text.start, 0);
    for ([_]bool{ false, true }, [_][]const u8{ "Moth0.5", "Motte, die0.5" }) |own, expected| {
        context.format = .{ .decimal_sign = ",", .is_translated = own };
        var buffer: [32]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try operators.write_value(context, &writer, moved);
        try testing.expectEqualStrings(expected, writer.buffered());
    }
}
