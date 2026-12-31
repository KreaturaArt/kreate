//! The story's text templates, for the game's own cards and menus (spec §11.1.11, §12.4).

const std = @import("std");
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;
const KreateLine = @import("kreate_line.zig").KreateLine;

const Dictionary = godot.builtin.Dictionary;
const String = godot.builtin.String;
const Variant = godot.builtin.Variant;

/// The slots of a call, at most.
const slots_max = 64;

/// The text template at `path`, `cards.owl.rules`, with `slots` by their names, in the story's
/// language: a line with its text, its spans and its language, or null where it can't be
/// rendered. It changes nothing, and is possible at any time.
// lint: allow recursion: it calls the texts'.
pub fn render(director: *KreateDirector, path: String, slots: Dictionary) ?*KreateLine {
    const story = director.story_to_read("render") orelse return null;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var arena_state: std.heap.ArenaAllocator = .init(director.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const given = slots_of(arena, slots) orelse return null;
    const rendered = arena.create(kreate.Rendered) catch @panic("out of memory");
    const texts = story.texts();
    texts.render(name, given, rendered) catch |failure| {
        if (rendered.slot.len > 0) {
            reports.failed("render: {s}: {t}: {s}", .{ name, failure, rendered.slot });
        } else reports.failed("render: {s}: {t}", .{ name, failure });
        return null;
    };
    const language = story.language() orelse kreate.languages.source_code(story.linked);
    return .of_rendered(&director.allocator, rendered, language);
}

fn slots_of(arena: Allocator, given: Dictionary) ?[]const kreate.TextSlot {
    var keys = given.keys();
    defer keys.deinit();
    const count: usize = @intCast(keys.size());
    if (count > slots_max) {
        reports.failed("render: {d} slots, of {d} at most", .{ count, slots_max });
        return null;
    }
    const slots = arena.alloc(kreate.TextSlot, count) catch @panic("out of memory");
    for (slots, 0..) |*slot, index| {
        const key = keys.get(@intCast(index));
        defer key.deinit();
        const value = given.get(key, .{});
        defer value.deinit();
        const name = words_of(arena, key) orelse "";
        slot.* = .{ .name = name, .value = slot_value(arena, value) orelse {
            reports.failed("render: the slot '{s}' takes a number, a truth, a text, an item's " ++
                "name or null", .{name});
            return null;
        } };
    }
    return slots;
}

fn slot_value(arena: Allocator, value: Variant) ?kreate.TextSlot.Value {
    return switch (value.tag) {
        .nil => .null,
        .bool => .{ .truth = value.as(bool).? },
        .int => .{ .whole = std.math.cast(i32, value.as(i64).?) orelse return null },
        .float => .{ .decimal = @floatCast(value.as(f64).?) },
        .string => .{ .text = words_of(arena, value) orelse return null },
        .string_name => .{ .item = words_of(arena, value) orelse return null },
        else => null,
    };
}

/// The bytes of a text or a name, in `arena`.
fn words_of(arena: Allocator, value: Variant) ?[]const u8 {
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const text = variants.text_of(value, &buffer) orelse return null;
    return arena.dupe(u8, text) catch @panic("out of memory");
}
