//! Values (spec §6.3) and the operators on them (§6.4), as the evaluator works them out.
//!
//! A whole number, a decimal and a truth value are held in the value. A text and an item set
//! keep their bytes in a heap of 64-bit words, and a value holds where they start. The
//! evaluator's stack owns the heap in stack order: what a popped value held is free again, and
//! a result is moved down to where its operands began (`Value.relocate`). A data value or a
//! plural text names a node of a data file's document, which the environment reads.
//!
//! A set is a list of parts, one per enum that has an item in it, by enum: a word that holds
//! the enum and the part's word count, then the enum's bitmap, a bit per item by its place in
//! the enum, as many words as the enum needs. A part has at least one item, so two sets are
//! equal when their words are.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;

pub const Error = error{
    /// An operator or a built-in given values of types it doesn't take (§13.3.1).
    TypeMismatch,
    /// `/` by zero (§13.3.2).
    DivisionByZero,
    /// `@mod` by zero or less (§13.3.2).
    ModulusNotPositive,
    /// `@value` of a set that isn't one item (§13.3.2).
    NotOneItem,
    /// A text over `limits.text_value_bytes_max` bytes (§13.1).
    TextTooLong,
    /// A data value or a plural text printed (§13.3.7).
    NotPrintable,
    /// More values than the heap holds: a limit of §13.1, exceeded (§13.3.4).
    HeapFull,
    /// A number past what its type holds: a decimal made a whole number, a data integer
    /// past 32 bits (§6.3).
    OutOfRange,
    /// A data value read where it is `null` (§13.3.7).
    DataNull,
    /// `@field` with a key the data value doesn't have, or a step it can't take (§13.3.7).
    DataMissing,
    /// A text template read as a value: the host renders it (§3.6.11).
    TextTemplate,
    /// An area's variable read before the area's first visit, which gives it its starting
    /// value (§4.1.3).
    NotVisited,
    /// `@random(lo, hi)` with `lo` above `hi` (§7).
    EmptyRange,
};

pub const Value = union(enum) {
    whole: i32,
    decimal: f32,
    truth: bool,
    text: Text,
    set: Set,
    data: Node,
    plural: Node,
    /// A cue, option, area or folder, unevaluated, for the built-in that takes it (`@times`).
    reference: Reference,

    /// The same value with its heap words moved from `from` to `to`.
    pub fn relocate(value: Value, from: u32, to: u32) Value {
        assert(to <= from);
        return switch (value) {
            .text => |text| moved: {
                var moved = text;
                moved.start = text.start - from + to;
                break :moved .{ .text = moved };
            },
            .set => |set| .{ .set = .{ .start = set.start - from + to, .words = set.words } },
            else => value,
        };
    }

    /// The first heap word past this value's, or `floor` when it holds none.
    pub fn heap_end(value: Value, floor: u32) u32 {
        return switch (value) {
            .text => |text| @max(floor, text.start + text.words()),
            .set => |set| @max(floor, set.start + set.words),
            else => floor,
        };
    }
};

pub const Text = struct {
    start: u32,
    bytes: u32,
    /// The bytes of its translation, whose words follow its own, or `none`. A line in another
    /// language than the source's prints it. Whatever else reads the text, a comparison, a key
    /// or a function of the host's, reads the text itself, so it does the same in every
    /// language (§10.5).
    translation_bytes: u32 = none,

    pub const none = std.math.maxInt(u32);

    /// The heap words it takes, with its translation's.
    pub fn words(text: Text) u32 {
        const own = words_for(text.bytes);
        return if (text.translation_bytes == none) own else own + words_for(text.translation_bytes);
    }

    /// What prints in its translation's language: that, or the text itself without one.
    pub fn translated(text: Text) Text {
        if (text.translation_bytes == none) return text;
        return .{ .start = text.start + words_for(text.bytes), .bytes = text.translation_bytes };
    }
};
/// A cue, option, area or folder, for the built-in that takes it: the code's operand, a
/// target (`core.code.Target`) the environment knows.
pub const Reference = struct { target: u32 };
pub const Set = struct { start: u32, words: u32 };
/// A value in a data file's document, and its type in the file's schema.
pub const Node = struct { data_file: u32, node: u32, type: u32 };

/// The heap words a text of `bytes` takes.
pub fn words_for(bytes: u32) u32 {
    return (bytes + 7) / 8;
}

/// The story's enums, as sets need them: each enum's items, by their place in it.
pub const Enums = struct {
    /// Enum `e`'s items are `item_values[item_starts[e]..item_starts[e + 1]]`.
    item_starts: []const u32,
    item_values: []const i32,
    item_names: []const []const u8,
    enum_names: []const []const u8,

    pub fn count(enums: *const Enums) u32 {
        assert(enums.item_starts.len >= 1);
        return @intCast(enums.item_starts.len - 1);
    }

    pub fn items(enums: *const Enums, enum_index: u32) u32 {
        assert(enum_index < enums.count());
        return enums.item_starts[enum_index + 1] - enums.item_starts[enum_index];
    }

    pub fn value_of(enums: *const Enums, enum_index: u32, place: u32) i32 {
        assert(place < enums.items(enum_index));
        return enums.item_values[enums.item_starts[enum_index] + place];
    }

    /// The place of the item of `enum_index` whose value is `value`, if one has it.
    pub fn place_of(enums: *const Enums, enum_index: u32, value: i32) ?u32 {
        const start = enums.item_starts[enum_index];
        for (enums.item_values[start..enums.item_starts[enum_index + 1]], 0..) |item_value, place| {
            if (item_value == value) return @intCast(place);
        }
        return null;
    }

    /// The words of an enum's bitmap: one per 64 items.
    pub fn words(enums: *const Enums, enum_index: u32) u32 {
        const result = (enums.items(enum_index) + 63) / 64;
        assert(result <= limits.items_per_enum_max / 64);
        return result;
    }
};

/// The heap: words, the first `top` of them taken.
pub const Heap = struct {
    words: []u64,
    top: u32 = 0,

    pub fn take(heap: *Heap, count: u32) Error!u32 {
        if (count > heap.words.len - heap.top) return error.HeapFull;
        const start = heap.top;
        heap.top += count;
        @memset(heap.words[start..heap.top], 0);
        return start;
    }

    pub fn text_bytes(heap: *const Heap, text: Text) []const u8 {
        const bytes = std.mem.sliceAsBytes(heap.words[text.start..][0..words_for(text.bytes)]);
        return bytes[0..text.bytes];
    }

    /// A new text of `bytes`, which mustn't be in the heap's free words.
    pub fn add_text(heap: *Heap, bytes: []const u8) Error!Value {
        if (bytes.len > limits.text_value_bytes_max) return error.TextTooLong;
        const length: u32 = @intCast(bytes.len);
        const start = try heap.take(words_for(length));
        const target = std.mem.sliceAsBytes(heap.words[start..][0..words_for(length)]);
        @memcpy(target[0..length], bytes);
        return .{ .text = .{ .start = start, .bytes = length } };
    }

    /// A new text of `bytes` with its translation, neither in the heap's free words.
    pub fn add_translated(heap: *Heap, bytes: []const u8, translation: []const u8) Error!Value {
        const text = (try heap.add_text(bytes)).text;
        const added = (try heap.add_text(translation)).text;
        return heap.with_translation(text, added);
    }

    /// `text` with the text `translation`, which was added right after it, as its translation.
    pub fn with_translation(heap: *const Heap, text: Text, translation: Text) Value {
        assert(text.translation_bytes == Text.none and translation.translation_bytes == Text.none);
        assert(translation.start == text.start + words_for(text.bytes));
        assert(translation.start + words_for(translation.bytes) <= heap.top);
        var result = text;
        result.translation_bytes = translation.bytes;
        return .{ .text = result };
    }

    /// Moves `count` words from `from` down to `to`: a result to where its operands began.
    pub fn move_down(heap: *Heap, from: u32, to: u32, count: u32) void {
        assert(to <= from and from + count <= heap.top);
        std.mem.copyForwards(u64, heap.words[to..][0..count], heap.words[from..][0..count]);
        heap.top = to + count;
    }
};

/// `value` with its text's or set's words copied from `from` onto `to`: a text without its
/// translation.
pub fn copy(from: *const Heap, value: Value, to: *Heap) Error!Value {
    assert(from.words.ptr != to.words.ptr or from.words.len == 0);
    switch (value) {
        .text => |text| return to.add_text(from.text_bytes(text)),
        .set => |set| {
            const start = try to.take(set.words);
            @memcpy(to.words[start..][0..set.words], from.words[set.start..][0..set.words]);
            return .{ .set = .{ .start = start, .words = set.words } };
        },
        else => return value,
    }
}

/// A set's part, read from the heap.
pub const Part = struct {
    enum_index: u32,
    bitmap: []const u64,
};

/// The parts of a set, in order.
pub const Parts = struct {
    words: []const u64,
    at: u32 = 0,

    pub fn of(heap: *const Heap, set: Set) Parts {
        return .{ .words = heap.words[set.start..][0..set.words] };
    }

    pub fn next(parts: *Parts) ?Part {
        if (parts.at == parts.words.len) return null;
        assert(parts.at < parts.words.len);
        const header = parts.words[parts.at];
        const count: u32 = @truncate(header >> 32);
        assert(count >= 1 and parts.at + 1 + count <= parts.words.len);
        const part: Part = .{
            .enum_index = @truncate(header),
            .bitmap = parts.words[parts.at + 1 ..][0..count],
        };
        parts.at += 1 + count;
        return part;
    }
};

/// Builds a set at the heap's top, part by part, in enum order.
pub const SetBuilder = struct {
    heap: *Heap,
    start: u32,

    pub fn init(heap: *Heap) SetBuilder {
        return .{ .heap = heap, .start = heap.top };
    }

    /// Adds `enum_index`'s part, `words` long, cleared, and gives its bitmap to fill.
    pub fn part(builder: *SetBuilder, enum_index: u32, words: u32) Error![]u64 {
        assert(words >= 1);
        const header = try builder.heap.take(1 + words);
        builder.heap.words[header] = (@as(u64, words) << 32) | enum_index;
        return builder.heap.words[header + 1 ..][0..words];
    }

    /// Drops the last part again if its bitmap is empty.
    pub fn keep_if_any(builder: *SetBuilder, bitmap: []const u64) void {
        for (bitmap) |word| if (word != 0) return;
        builder.heap.top -= @intCast(1 + bitmap.len);
        assert(builder.heap.top >= builder.start);
    }

    pub fn finish(builder: *const SetBuilder) Value {
        return .{ .set = .{ .start = builder.start, .words = builder.heap.top - builder.start } };
    }
};

/// A one-item set of the item at `place` of `enum_index`.
pub fn item(heap: *Heap, enums: *const Enums, enum_index: u32, place: u32) Error!Value {
    var builder: SetBuilder = .init(heap);
    const bitmap = try builder.part(enum_index, enums.words(enum_index));
    bitmap[place / 64] |= @as(u64, 1) << @intCast(place % 64);
    return builder.finish();
}

/// The place of the one item `set` holds, if that is all it holds and `enum_index` its enum.
pub fn place_of_item(heap: *const Heap, set: Set, enum_index: u32) ?u32 {
    if (set.words < 2) return null;
    const words = heap.words[set.start..][0..set.words];
    const part_words: u32 = @intCast(words[0] >> 32);
    // Another part follows: an item of another enum.
    if (1 + part_words != words.len) return null;
    if (@as(u32, @truncate(words[0])) != enum_index) return null;
    var place: ?u32 = null;
    for (words[1..], 0..) |word, index| {
        if (word == 0) continue;
        if (place != null or @popCount(word) != 1) return null;
        place = @intCast(64 * index + @ctz(word));
    }
    // A part holds at least one item.
    assert(place != null);
    return place;
}

/// Every item of `enum_index`: `.Enum`.
pub fn all_items(heap: *Heap, enums: *const Enums, enum_index: u32) Error!Value {
    var builder: SetBuilder = .init(heap);
    const items = enums.items(enum_index);
    if (items == 0) return builder.finish();
    const bitmap = try builder.part(enum_index, enums.words(enum_index));
    for (0..items) |place| bitmap[place / 64] |= @as(u64, 1) << @intCast(place % 64);
    return builder.finish();
}

pub fn empty_set(heap: *Heap) Value {
    return .{ .set = .{ .start = heap.top, .words = 0 } };
}
