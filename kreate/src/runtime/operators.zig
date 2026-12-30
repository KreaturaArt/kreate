//! The operators of spec §6.4, and the built-ins that work on values alone (§7). Each takes
//! its operands and leaves its result at the heap's top; the evaluator moves it down to where
//! the operands began. Any other combination of types is an error (§13.3.1).
//!
//! Whole numbers wrap, as ink's do; `/` truncates toward zero. Sets compare by their items'
//! values, as ink's lists: `a < b` when every item of `a` is below every item of `b`, and a
//! comparison with an empty set is false, as `has` with one is.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const Language = @import("core").Language;
const values = @import("values.zig");

const Error = values.Error;
const Value = values.Value;
const Heap = values.Heap;
const Enums = values.Enums;
const Set = values.Set;
const Parts = values.Parts;
const SetBuilder = values.SetBuilder;

pub const Binary = enum {
    multiply,
    divide,
    add,
    subtract,
    equal,
    not_equal,
    less,
    less_equal,
    greater,
    greater_equal,
    has,
    lacks,
};

/// How values print in the line's language (§9.5, §10.1.5). The defaults are the raw form, a
/// tag's (§9.4.3).
pub const Format = struct {
    decimal_sign: []const u8 = ".",
    list_separator: []const u8 = ", ",
    /// The items' names in the language, in the order of `Enums.item_names`; null for their
    /// identifiers, which the source language and a tag print.
    item_names: ?[]const []const u8 = null,
    /// Whether a text prints as its translation, where it has one.
    is_translated: bool = false,

    pub fn of(language: Language) Format {
        return .{
            .decimal_sign = language.decimal_sign(),
            .list_separator = language.list_separator(),
        };
    }
};

/// What the operators read: the heap, the enums, and how values print.
pub const Context = struct {
    heap: *Heap,
    enums: *const Enums,
    format: Format = .{},
};

pub fn binary(context: Context, operator: Binary, left: Value, right: Value) Error!Value {
    assert(context.heap.top <= context.heap.words.len);
    return switch (operator) {
        .multiply, .divide, .add, .subtract => arithmetic(context, operator, left, right),
        .equal => .{ .truth = try equal(context, left, right) },
        .not_equal => .{ .truth = !try equal(context, left, right) },
        .less, .less_equal, .greater, .greater_equal => .{
            .truth = try compare(context, operator, left, right),
        },
        .has => .{ .truth = try has(context, left, right) },
        .lacks => .{ .truth = !try has(context, left, right) },
    };
}

pub fn negate(value: Value) Error!Value {
    return switch (value) {
        .whole => |whole| .{ .whole = -%whole },
        .decimal => |decimal| .{ .decimal = -decimal },
        else => error.TypeMismatch,
    };
}

pub fn not(value: Value) Error!Value {
    return switch (value) {
        .truth => |truth| .{ .truth = !truth },
        else => error.TypeMismatch,
    };
}

/// A truth value, as a condition or an operand of `and` and `or` must be: no truthiness.
pub fn truth_of(value: Value) Error!bool {
    return switch (value) {
        .truth => |truth| truth,
        else => error.TypeMismatch,
    };
}

fn arithmetic(context: Context, operator: Binary, left: Value, right: Value) Error!Value {
    assert(operator == .multiply or operator == .divide or operator == .add or
        operator == .subtract);
    if (operator == .add and (left == .text or right == .text)) {
        return join_texts(context, left, right);
    }
    if (left == .whole and right == .whole) {
        return whole_arithmetic(operator, left.whole, right.whole);
    }
    if (number_of(left)) |a| if (number_of(right)) |b| {
        return switch (operator) {
            .multiply => .{ .decimal = a * b },
            .divide => if (b == 0) error.DivisionByZero else .{ .decimal = a / b },
            .add => .{ .decimal = a + b },
            .subtract => .{ .decimal = a - b },
            else => unreachable,
        };
    };
    if (left == .set and operator == .add) {
        if (right == .set) return set_union(context, left.set, right.set);
        if (right == .whole) return shift(context, left.set, right.whole);
    }
    if (left == .set and operator == .subtract) {
        if (right == .set) return set_difference(context, left.set, right.set);
        if (right == .whole) return shift(context, left.set, -%right.whole);
    }
    return error.TypeMismatch;
}

fn whole_arithmetic(operator: Binary, a: i32, b: i32) Error!Value {
    assert(operator != .equal and operator != .has);
    return .{ .whole = switch (operator) {
        .multiply => a *% b,
        .divide => if (b == 0)
            return error.DivisionByZero
        else if (b == -1)
            -%a
        else
            @divTrunc(a, b),
        .add => a +% b,
        .subtract => a -% b,
        else => unreachable,
    } };
}

fn number_of(value: Value) ?f32 {
    return switch (value) {
        .whole => |whole| @floatFromInt(whole),
        .decimal => |decimal| decimal,
        else => null,
    };
}

/// `"x" + 1`: the other side prints as text (§9.5).
fn join_texts(context: Context, left: Value, right: Value) Error!Value {
    assert(left == .text or right == .text);
    var buffer: [2 * limits.text_value_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try write_value(context, &writer, left);
    try write_value(context, &writer, right);
    if (!has_translation(left) and !has_translation(right)) {
        return context.heap.add_text(writer.buffered());
    }
    // A number and an item in it print as in the source's text, which a variable may hold.
    var translated = context;
    translated.format.is_translated = true;
    var translated_buffer: [2 * limits.text_value_bytes_max]u8 = undefined;
    var translated_writer: std.Io.Writer = .fixed(&translated_buffer);
    try write_value(translated, &translated_writer, left);
    try write_value(translated, &translated_writer, right);
    return context.heap.add_translated(writer.buffered(), translated_writer.buffered());
}

fn has_translation(value: Value) bool {
    return value == .text and value.text.translation_bytes != values.Text.none;
}

/// Prints `value` as §9.5 says; a text past the limit is `TextTooLong`.
pub fn write_value(context: Context, writer: *std.Io.Writer, value: Value) Error!void {
    switch (value) {
        .whole => |whole| writer.print("{d}", .{whole}) catch return error.TextTooLong,
        .decimal => |decimal| try write_decimal(context.format, writer, decimal),
        .truth => |truth| writer.writeAll(if (truth) "true" else "false") catch
            return error.TextTooLong,
        .text => |text| {
            const printed = if (context.format.is_translated) text.translated() else text;
            writer.writeAll(context.heap.text_bytes(printed)) catch return error.TextTooLong;
        },
        .set => |set| try print_set(context, writer, set),
        .data, .plural, .reference => return error.NotPrintable,
    }
    if (writer.end > limits.text_value_bytes_max) return error.TextTooLong;
}

/// Which form of a text prints for `number` (§10.1.2): the place of its plural category in
/// `language`, by the number as it prints.
pub fn plural_form_index(language: Language, number: Value) Error!u32 {
    var buffer: [number_bytes_max]u8 = undefined;
    const printed = switch (number) {
        .whole => |whole| std.fmt.bufPrint(&buffer, "{d}", .{whole}) catch unreachable,
        .decimal => |decimal| decimal_text(&buffer, decimal),
        else => return error.TypeMismatch,
    };
    const index = language.form_index(printed);
    assert(index < language.forms_count());
    return index;
}

/// The longest a number prints: the smallest decimal has 45 places.
pub const number_bytes_max = 64;

/// The shortest form that reads back as the same decimal, without a trailing `.0`.
fn decimal_text(buffer: *[number_bytes_max]u8, decimal: f32) []const u8 {
    return std.fmt.bufPrint(buffer, "{d}", .{decimal}) catch unreachable;
}

/// `decimal`'s text, with the language's decimal sign.
pub fn write_decimal(
    format: Format,
    writer: *std.Io.Writer,
    decimal: f32,
) error{TextTooLong}!void {
    var buffer: [number_bytes_max]u8 = undefined;
    const text = decimal_text(&buffer, decimal);
    const sign = std.mem.indexOfScalar(u8, text, '.') orelse
        return writer.writeAll(text) catch error.TextTooLong;
    writer.writeAll(text[0..sign]) catch return error.TextTooLong;
    writer.writeAll(format.decimal_sign) catch return error.TextTooLong;
    writer.writeAll(text[sign + 1 ..]) catch return error.TextTooLong;
}

/// An item of a set, for printing and `@lowest`: its value, enum and place.
pub const Member = struct { value: i32, enum_index: u32, place: u32 };

/// Whether `a` prints before `b`: by value, ties by enum name.
fn member_less(enums: *const Enums, a: Member, b: Member) bool {
    if (a.value != b.value) return a.value < b.value;
    const a_name = enums.enum_names[a.enum_index];
    const b_name = enums.enum_names[b.enum_index];
    return std.mem.order(u8, a_name, b_name) == .lt;
}

/// The items' names, by value, ties by enum name, with the list separator; `[]` prints
/// nothing. Every name takes a byte and every item past the first a separator, so a set that
/// prints within the text limit has at most that many items.
fn print_set(context: Context, writer: *std.Io.Writer, set: Set) Error!void {
    var members: [limits.text_value_bytes_max]Member = undefined;
    var members_count: u32 = 0;
    var parts: Parts = .of(context.heap, set);
    var steps: u32 = 0;
    while (parts.next()) |part| : (steps += 1) {
        assert(steps < context.enums.count());
        var bits = Bits.of(part.bitmap);
        while (bits.next()) |place| {
            if (members_count == members.len) return error.TextTooLong;
            members[members_count] = .{
                .value = context.enums.value_of(part.enum_index, place),
                .enum_index = part.enum_index,
                .place = place,
            };
            members_count += 1;
        }
    }
    std.sort.heap(Member, members[0..members_count], context.enums, member_less);
    const item_names = context.format.item_names orelse context.enums.item_names;
    assert(item_names.len == context.enums.item_names.len);
    for (members[0..members_count], 0..) |member, index| {
        if (index > 0) writer.writeAll(context.format.list_separator) catch
            return error.TextTooLong;
        const start = context.enums.item_starts[member.enum_index];
        writer.writeAll(item_names[start + member.place]) catch
            return error.TextTooLong;
    }
}

/// The places of a bitmap's set bits, in order.
pub const Bits = struct {
    bitmap: []const u64,
    word: u32 = 0,
    rest: u64,

    pub fn of(bitmap: []const u64) Bits {
        return .{ .bitmap = bitmap, .rest = if (bitmap.len > 0) bitmap[0] else 0 };
    }

    pub fn next(bits: *Bits) ?u32 {
        while (bits.rest == 0) {
            bits.word += 1;
            if (bits.word >= bits.bitmap.len) return null;
            bits.rest = bits.bitmap[bits.word];
        }
        const bit: u32 = @ctz(bits.rest);
        bits.rest &= bits.rest - 1;
        return bits.word * 64 + bit;
    }
};

fn equal(context: Context, left: Value, right: Value) Error!bool {
    assert(context.heap.top <= context.heap.words.len);
    if (number_of(left)) |a| if (number_of(right)) |b| {
        if (left == .whole and right == .whole) return left.whole == right.whole;
        return a == b;
    };
    if (std.meta.activeTag(left) != std.meta.activeTag(right)) return error.TypeMismatch;
    return switch (left) {
        .truth => left.truth == right.truth,
        .text => std.mem.eql(
            u8,
            context.heap.text_bytes(left.text),
            context.heap.text_bytes(right.text),
        ),
        .set => std.mem.eql(
            u64,
            context.heap.words[left.set.start..][0..left.set.words],
            context.heap.words[right.set.start..][0..right.set.words],
        ),
        .data => left.data.data_file == right.data.data_file and left.data.node == right.data.node,
        .plural => left.plural.data_file == right.plural.data_file and
            left.plural.node == right.plural.node,
        .reference => left.reference.target == right.reference.target,
        .whole, .decimal => unreachable,
    };
}

fn compare(context: Context, operator: Binary, left: Value, right: Value) Error!bool {
    if (number_of(left)) |a| if (number_of(right)) |b| {
        if (left == .whole and right == .whole) {
            return order_holds(operator, std.math.order(left.whole, right.whole));
        }
        return order_holds(operator, std.math.order(a, b));
    };
    if (left != .set or right != .set) return error.TypeMismatch;
    const a = lowest_highest(context, left.set) orelse return false;
    const b = lowest_highest(context, right.set) orelse return false;
    return switch (operator) {
        .less => a.highest.value < b.lowest.value,
        .greater => a.lowest.value > b.highest.value,
        .less_equal => a.highest.value <= b.highest.value and a.lowest.value <= b.lowest.value,
        .greater_equal => a.lowest.value >= b.lowest.value and
            a.highest.value >= b.highest.value,
        else => unreachable,
    };
}

fn order_holds(operator: Binary, order: std.math.Order) bool {
    assert(operator == .less or operator == .less_equal or operator == .greater or
        operator == .greater_equal);
    return switch (operator) {
        .less => order == .lt,
        .less_equal => order != .gt,
        .greater => order == .gt,
        .greater_equal => order != .lt,
        else => unreachable,
    };
}

pub const Extremes = struct { lowest: Member, highest: Member };

/// A set's lowest and highest items, by value, ties by enum name; null for `[]`.
pub fn lowest_highest(context: Context, set: Set) ?Extremes {
    var result: ?Extremes = null;
    var parts: Parts = .of(context.heap, set);
    var steps: u32 = 0;
    while (parts.next()) |part| : (steps += 1) {
        assert(steps < context.enums.count());
        var bits = Bits.of(part.bitmap);
        while (bits.next()) |place| {
            const member: Member = .{
                .value = context.enums.value_of(part.enum_index, place),
                .enum_index = part.enum_index,
                .place = place,
            };
            if (result) |*extremes| {
                if (member_less(context.enums, member, extremes.lowest)) extremes.lowest = member;
                if (member_less(context.enums, extremes.highest, member)) extremes.highest = member;
            } else {
                result = .{ .lowest = member, .highest = member };
            }
        }
    }
    return result;
}

fn has(context: Context, left: Value, right: Value) Error!bool {
    assert(context.heap.top <= context.heap.words.len);
    if (left == .text and right == .text) {
        const haystack = context.heap.text_bytes(left.text);
        return std.mem.indexOf(u8, haystack, context.heap.text_bytes(right.text)) != null;
    }
    if (left != .set or right != .set) return error.TypeMismatch;
    if (left.set.words == 0 or right.set.words == 0) return false;
    var needles: Parts = .of(context.heap, right.set);
    while (needles.next()) |needle| {
        const own = part_of(context, left.set, needle.enum_index) orelse return false;
        for (needle.bitmap, own) |wanted, held| if (wanted & ~held != 0) return false;
    }
    return true;
}

/// The bitmap of `enum_index` in `set`, if it has an item of it.
fn part_of(context: Context, set: Set, enum_index: u32) ?[]const u64 {
    var parts: Parts = .of(context.heap, set);
    while (parts.next()) |part| {
        if (part.enum_index == enum_index) return part.bitmap;
        if (part.enum_index > enum_index) return null;
    }
    return null;
}

fn set_union(context: Context, a: Set, b: Set) Error!Value {
    var builder: SetBuilder = .init(context.heap);
    var left: Parts = .of(context.heap, a);
    var right: Parts = .of(context.heap, b);
    var next_left = left.next();
    var next_right = right.next();
    var steps: u32 = 0;
    while (next_left != null or next_right != null) : (steps += 1) {
        assert(steps <= 2 * context.enums.count());
        const take_left = next_right == null or
            (next_left != null and next_left.?.enum_index <= next_right.?.enum_index);
        const take_right = next_left == null or
            (next_right != null and next_right.?.enum_index <= next_left.?.enum_index);
        const first = if (take_left) next_left.? else next_right.?;
        const bitmap = try builder.part(first.enum_index, @intCast(first.bitmap.len));
        if (take_left) {
            for (bitmap, next_left.?.bitmap) |*word, from| word.* |= from;
            next_left = left.next();
        }
        if (take_right) {
            for (bitmap, next_right.?.bitmap) |*word, from| word.* |= from;
            next_right = right.next();
        }
    }
    return builder.finish();
}

fn set_difference(context: Context, a: Set, b: Set) Error!Value {
    assert(a.start + a.words <= context.heap.top and b.start + b.words <= context.heap.top);
    var builder: SetBuilder = .init(context.heap);
    var parts: Parts = .of(context.heap, a);
    while (parts.next()) |part| {
        const bitmap = try builder.part(part.enum_index, @intCast(part.bitmap.len));
        @memcpy(bitmap, part.bitmap);
        if (part_of(context, b, part.enum_index)) |taken| {
            for (bitmap, taken) |*word, away| word.* &= ~away;
        }
        builder.keep_if_any(bitmap);
    }
    return builder.finish();
}

/// `set + n`: each item moved by `n` in value within its enum; an item without one there is
/// dropped.
fn shift(context: Context, set: Set, by: i32) Error!Value {
    assert(set.start + set.words <= context.heap.top);
    var builder: SetBuilder = .init(context.heap);
    var parts: Parts = .of(context.heap, set);
    while (parts.next()) |part| {
        const bitmap = try builder.part(part.enum_index, @intCast(part.bitmap.len));
        var bits = Bits.of(part.bitmap);
        while (bits.next()) |place| {
            const moved = @as(i64, context.enums.value_of(part.enum_index, place)) + by;
            const value = std.math.cast(i32, moved) orelse continue;
            const target = context.enums.place_of(part.enum_index, value) orelse continue;
            bitmap[target / 64] |= @as(u64, 1) << @intCast(target % 64);
        }
        builder.keep_if_any(bitmap);
    }
    return builder.finish();
}

/// The number of items in a set.
pub fn count(context: Context, set: Set) u32 {
    var result: u32 = 0;
    var parts: Parts = .of(context.heap, set);
    while (parts.next()) |part| {
        for (part.bitmap) |word| result += @popCount(word);
    }
    assert(result <= context.enums.item_values.len);
    return result;
}
