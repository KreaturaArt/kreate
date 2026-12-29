//! The cue table as a host reads it from the `kreate` module (spec §11.1.6): a board of an
//! area's cues, options and answers, with each condition's text from the host's own sources.

const std = @import("std");
const testing = std.testing;
const root = @import("root.zig");
const kreate_testing = @import("testing.zig");

const Table = root.cue_table.Table;
const Place = root.cue_table.Place;
const Writer = std.Io.Writer;

const source =
    \\var coins = 0
    \\character mara
    \\    | Mara
    \\    actor "Mara"
    \\    on talk: dock or pier
    \\    on near: calls
    \\end character
    \\area dock
    \\    cue hello once
    \\        needs coins > 3
    \\        needs not pier
    \\        mara: | You again.
    \\    end cue
    \\    cue chat
    \\        with aside
    \\        do pay again ? Pay
    \\            needs coins > 0
    \\            wants coins >= 5
    \\            coins - 5
    \\        do ? Leave
    \\            finish
    \\    end cue
    \\    cue aside side again
    \\        do ? Wave
    \\            | You wave.
    \\    end cue
    \\end area
    \\area pier
    \\    cue gulls
    \\        | Gulls.
    \\    end cue
    \\end area
    \\area calls bark
    \\    cue call
    \\        mara: | You there!
    \\    end cue
    \\end area
    \\
;

/// The rest of the source's line at `place`, as an editor shows it.
fn text_at(place: Place) []const u8 {
    var lines = std.mem.splitScalar(u8, source, '\n');
    for (1..place.line) |_| _ = lines.next();
    return lines.next().?[place.column - 1 ..];
}

fn write_conditions(table: Table, start: u32, count: u32, out: *Writer) !void {
    for (start..start + count) |record| {
        const condition = table.condition(@intCast(record));
        const text = text_at(condition.place);
        try testing.expect(std.mem.startsWith(u8, text, @tagName(condition.kind)));
        try out.print(" [{s}]", .{text});
    }
    try out.writeAll("\n");
}

fn write_board(table: Table, out: *Writer) !void {
    for (0..table.areas_count()) |area_record| {
        const area = table.area(@intCast(area_record));
        try out.print("{s}{s}\n", .{ text_at(area.place), if (area.bark) " (barks)" else "" });
        for (area.cues.start..area.cues.start + area.cues.count) |cue_record| {
            const cue = table.cue(@intCast(cue_record));
            try out.print("  {s}, {t}:", .{ text_at(cue.place), cue.word });
            try write_conditions(table, cue.conditions.start, cue.conditions.count, out);
            for (cue.offers.start..cue.offers.start + cue.offers.count) |offer_record| {
                switch (table.offer(@intCast(offer_record))) {
                    .join => |joined| try out.print("    joins {s}\n", .{
                        text_at(table.cue(joined).place),
                    }),
                    .option => |option| {
                        try out.print("    {s}:", .{text_at(option.place)});
                        const conditions = option.conditions;
                        try write_conditions(table, conditions.start, conditions.count, out);
                    },
                }
            }
        }
    }
    for (0..table.answers_count()) |record| {
        const answer = table.answer(@intCast(record));
        try out.print("on {t}:", .{answer.event});
        for (answer.areas.start..answer.areas.start + answer.areas.count) |reference| {
            const area = table.area(table.answer_area(@intCast(reference)));
            try out.print(" {s}", .{text_at(area.place)});
        }
        try out.writeAll("\n");
    }
}

test "§11.1.6: a host reads the cue table, and each condition's text by its place" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, .unbound);
    var out: Writer.Allocating = .init(arena);
    try write_board(.{ .linked = story.linked }, &out.writer);
    try testing.expectEqualStrings(
        \\dock
        \\  hello once, once: [needs coins > 3] [needs not pier]
        \\  chat, none:
        \\    joins aside side again
        \\    do pay again ? Pay: [needs coins > 0] [wants coins >= 5]
        \\    do ? Leave:
        \\  aside side again, side_again:
        \\    do ? Wave:
        \\pier
        \\  gulls, none:
        \\calls bark (barks)
        \\  call, none:
        \\on talk: dock pier
        \\on near: calls bark
        \\
    , out.written());
}
