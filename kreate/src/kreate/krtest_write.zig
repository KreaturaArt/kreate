//! Writes values and texts as a story test reads them (krtest_read.zig, spec §11.2.4): the
//! console shows them so, and a saved session holds them.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const runtime = @import("runtime");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Path = compiler.story_state_keys.Path;
const Writer = std.Io.Writer;

/// A value as the literal it reads back from: a decimal keeps its point, `3.0`, and a set is
/// its items, `.hare + .moth`, or `[]`.
pub fn write_value(
    story: *const Story,
    out: *Writer,
    value: Value,
    heap: *const Heap,
) Writer.Error!void {
    switch (value) {
        .whole => |whole| try out.print("{d}", .{whole}),
        .decimal => |decimal| {
            var buffer: [64]u8 = undefined;
            const text = std.fmt.bufPrint(&buffer, "{d}", .{decimal}) catch unreachable;
            try out.writeAll(text);
            const point = std.mem.indexOfScalar(u8, text, '.') != null;
            if (!point and std.math.isFinite(decimal)) try out.writeAll(".0");
        },
        .truth => |truth| try out.writeAll(if (truth) "true" else "false"),
        .text => |text| try write_text(out, heap.text_bytes(text)),
        .set => |set| try write_set(story, out, set, heap),
        // No variable, argument or result holds one.
        .data, .plural, .reference => unreachable,
    }
}

/// The set's items by enum, and in their enum's order.
fn write_set(
    story: *const Story,
    out: *Writer,
    set: runtime.values.Set,
    heap: *const Heap,
) Writer.Error!void {
    if (set.words == 0) return out.writeAll("[]");
    const enums = &story.starting.enums_table;
    var parts: runtime.values.Parts = .of(heap, set);
    var written: u32 = 0;
    while (parts.next()) |part| {
        var bits: runtime.operators.Bits = .of(part.bitmap);
        while (bits.next()) |place| {
            const name = enums.item_names[enums.item_starts[part.enum_index] + place];
            try out.print("{s}.{s}", .{ if (written == 0) "" else " + ", name });
            written += 1;
        }
    }
    assert(written > 0);
}

/// `text` in quotes, escaped as a story test reads it. A line break has no escape there: a
/// text with one shows, and doesn't read back.
pub fn write_text(out: *Writer, text: []const u8) Writer.Error!void {
    try out.writeAll("\"");
    for (text) |byte| {
        if (byte == '"' or byte == '\\') try out.writeAll("\\");
        try out.writeByte(byte);
    }
    try out.writeAll("\"");
}

/// The path of a declaration, as a story test names it.
pub fn write_path(story: *const Story, out: *Writer, declaration: u32) Writer.Error!void {
    const path: Path = .of(&story.linked.tree, declaration);
    try path.write(&story.linked.tree, out);
}

/// `call pay(3, .hare, "Hollis")`, or `wait` for `call`.
pub fn write_call(
    story: *const Story,
    out: *Writer,
    verb: []const u8,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) Writer.Error!void {
    try out.print("{s} ", .{verb});
    try write_call_bare(story, out, routine, arguments, heap);
}

/// `pay(3, .hare, "Hollis")`.
pub fn write_call_bare(
    story: *const Story,
    out: *Writer,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) Writer.Error!void {
    try write_path(story, out, story.linked.tables.routines[routine].declaration.to_int());
    try out.writeAll("(");
    for (arguments, 0..) |argument, place| {
        if (place > 0) try out.writeAll(", ");
        try write_value(story, out, argument, heap);
    }
    try out.writeAll(")");
}
