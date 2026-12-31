//! The story's values as Godot's, and back (spec §12.4): a number, a truth, a text and an item,
//! which is its name as a `StringName`. A set of one item is that item, as in a script; any other
//! set is an array of names.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const runtime = @import("runtime");

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const Heap = kreate.Heap;
const PackedByteArray = godot.builtin.PackedByteArray;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Value = kreate.Value;
const Variant = godot.builtin.Variant;
const values = runtime.values;

/// The bytes of a text or a name that a game gives, at most: a longer one is refused.
pub const text_bytes_max = 1024;

pub const Error = error{
    /// The story has no such type, or no item of the name.
    ValueUnknown,
} || values.Error || kreate.run.Error;

/// A text of the story, which is UTF-8.
pub fn string_of(text: []const u8) String {
    return String.fromUtf8(text) catch unreachable;
}

/// An empty array of objects of the class `T`, as a typed script wants it.
pub fn array_of(comptime T: type) Array {
    var array: Array = .init();
    const class = godot.extension.className(T);
    const script: Variant = .nil;
    // gdzig's own `setTyped` looks for a class that has the Zig type's name.
    godot.raw.arraySetTyped(
        array.ptr(),
        @backingInt(Variant.Tag.object),
        class.constPtr(),
        @ptrCast(&script),
    );
    return array;
}

/// An empty array of names.
pub fn array_of_names() Array {
    return array_of_tag(.string_name);
}

/// An empty array of values of a type that isn't an object's.
pub fn array_of_tag(tag: Variant.Tag) Array {
    assert(tag != .object);
    var array: Array = .init();
    const class: StringName = .init();
    const script: Variant = .nil;
    godot.raw.arraySetTyped(
        array.ptr(),
        @backingInt(tag),
        class.constPtr(),
        @ptrCast(&script),
    );
    return array;
}

/// Adds `value` to `array`, which holds it from then on.
// lint: allow recursion: it calls the array's.
pub fn append(array: *Array, value: Variant) void {
    defer value.deinit();
    array.append(value);
}

/// Sets `key` of `dictionary` to `value`, which it holds from then on.
pub fn put(dictionary: *Dictionary, comptime key: [:0]const u8, value: Variant) void {
    defer value.deinit();
    var name = string_of(key);
    defer name.deinit();
    const held: Variant = .init(String, name);
    defer held.deinit();
    _ = dictionary.set(held, value);
}

pub fn variant_of_text(text: []const u8) Variant {
    var string = string_of(text);
    defer string.deinit();
    return .init(String, string);
}

/// The bytes of a text or a name, in `buffer`, or null for another value and a text too long.
pub fn text_of(value: Variant, buffer: *[text_bytes_max]u8) ?[]const u8 {
    if (value.tag != .string and value.tag != .string_name) return null;
    var string = value.as(String) orelse return null;
    defer string.deinit();
    return bytes_of(string, buffer);
}

/// The bytes of `string` in `buffer`, or null where they don't fit.
pub fn bytes_of(string: String, buffer: *[text_bytes_max]u8) ?[]const u8 {
    var bytes = string.toUtf8Buffer();
    defer bytes.deinit();
    const text = slice_of(&bytes);
    if (text.len > text_bytes_max) return null;
    @memcpy(buffer[0..text.len], text);
    return buffer[0..text.len];
}

/// An array of its own that holds `bytes`.
pub fn bytes_from(bytes: []const u8) PackedByteArray {
    var array: PackedByteArray = .init();
    if (bytes.len == 0) return array;
    assert(array.resize(@intCast(bytes.len)) == 0);
    const first: [*]u8 = @ptrCast(array.index(0));
    @memcpy(first[0..bytes.len], bytes);
    return array;
}

/// The bytes that `bytes` holds, until it changes.
pub fn slice_of(bytes: *const PackedByteArray) []const u8 {
    const size: usize = @intCast(bytes.size());
    if (size == 0) return &.{};
    const first: [*]const u8 = @ptrCast(bytes.indexConst(0));
    return first[0..size];
}

/// `value`, whose words are in `heap`, for a game. Null for what a game can't hold: a struct or a
/// map of a data file.
pub fn variant_of(story: *const kreate.Story, heap: *const Heap, value: Value) Variant {
    switch (value) {
        .whole => |whole| return .init(i64, whole),
        .decimal => |decimal| return .init(f64, decimal),
        .truth => |truth| return .init(bool, truth),
        .text => |text| {
            var string = string_of(heap.text_bytes(text.translated()));
            defer string.deinit();
            return .init(String, string);
        },
        .set => |set| {
            var names = names_of(story, heap, set);
            defer names.deinit();
            if (names.size() == 1) return names.get(0);
            return .init(Array, names);
        },
        .data, .plural, .reference => return .nil,
    }
}

/// The items of `set` as names, in the order of their enums.
pub fn names_of(story: *const kreate.Story, heap: *const Heap, set: values.Set) Array {
    const enums = &story.starting.enums_table;
    var names = array_of_names();
    var parts: values.Parts = .of(heap, set);
    // As many parts as the set has words, at most.
    for (0..set.words + 1) |_| {
        const part = parts.next() orelse break;
        const start = enums.item_starts[part.enum_index];
        for (0..enums.items(part.enum_index)) |place| {
            const bit = part.bitmap[place / 64] >> @intCast(place % 64);
            if (bit & 1 == 0) continue;
            var name: StringName = .fromUtf8(enums.item_names[start + place]);
            defer name.deinit();
            append(&names, .init(StringName, name));
        }
    } else unreachable;
    return names;
}

/// A game's `variant` as the story's, its words on `heap`: a `StringName` is an item, a `String`
/// a text, and an array a set of items.
pub fn value_of(story: *const kreate.Story, variant: Variant, heap: *Heap) Error!Value {
    var buffer: [text_bytes_max]u8 = undefined;
    switch (variant.tag) {
        .int => {
            const whole = std.math.cast(i32, variant.as(i64).?) orelse return error.ValueUnknown;
            return .{ .whole = whole };
        },
        .float => return .{ .decimal = @floatCast(variant.as(f64).?) },
        .bool => return .{ .truth = variant.as(bool).? },
        .string => {
            const text = text_of(variant, &buffer) orelse return error.TextTooLong;
            return heap.add_text(text);
        },
        .string_name => return item_of(story, variant, heap),
        .array => {
            var names = variant.as(Array).?;
            defer names.deinit();
            return set_of(story, names, heap);
        },
        else => return error.ValueUnknown,
    }
}

fn item_of(story: *const kreate.Story, variant: Variant, heap: *Heap) Error!Value {
    var buffer: [text_bytes_max]u8 = undefined;
    const name = text_of(variant, &buffer) orelse return error.ValueUnknown;
    const item = story.find_item(name) orelse return error.ValueUnknown;
    return story.item_value(item, heap);
}

/// The set of the items that `names` names, its words alone on `heap`.
fn set_of(story: *const kreate.Story, names: Array, heap: *Heap) Error!Value {
    const context: runtime.operators.Context = .{
        .heap = heap,
        .enums = &story.starting.enums_table,
    };
    const start = heap.top;
    var set = values.empty_set(heap);
    for (0..@intCast(names.size())) |index| {
        const name = names.get(@intCast(index));
        defer name.deinit();
        const one = try item_of(story, name, heap);
        const both = (try runtime.operators.binary(context, .add, set, one)).set;
        heap.move_down(both.start, start, both.words);
        set = .{ .set = .{ .start = start, .words = both.words } };
    }
    assert(heap.top >= start);
    return set;
}
