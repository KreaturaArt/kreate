//! What an editor lists of a story's answer lines (answer_calls.zig), each with the command
//! that plays it.

const std = @import("std");
const testing = std.testing;
const answer_calls = @import("answer_calls.zig");
const kreate_testing = @import("testing.zig");
const Linked = @import("compiler").story_linked.Linked;
const Table = @import("compiler").story_cue_table.Table;
const Writer = std.Io.Writer;

fn write_calls(linked: *const Linked, out: *Writer) !void {
    const table: Table = .{ .linked = linked };
    for (0..table.answers_count()) |record| {
        const answer = table.answer(@intCast(record));
        const call: answer_calls.Call = .of(linked, &answer);
        try call.write_call(linked, out);
        try out.print(" {s} {s}: ", .{
            answer_calls.level_of(linked, answer.place.file) orelse "-",
            if (call.handle.len > 0) call.handle else "-",
        });
        var buffer: [answer_calls.command_bytes_max]u8 = undefined;
        try out.print("{s}\n", .{call.command(linked, &buffer) orelse "nothing to send"});
    }
}

test "the answer lines of a story with levels, and what plays them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link_sample(arena, "story");
    var out: Writer.Allocating = .init(arena);
    try write_calls(linked, &out.writer);
    try testing.expectEqualStrings(
        \\enter(fair.gate) fair FairGate: send enter(fair.gate)
        \\use(fair.board, .lantern) fair NoticeBoard: send use(fair.board, .lantern)
        \\happen(.fireworks) fair -: send happen(.fireworks)
        \\talk(fair.fenn) fair Fenn: send talk(fair.fenn)
        \\talk(fair.ada) fair Ada: send talk(fair.ada)
        \\talk(fair.tam) fair Tam: send talk(fair.tam)
        \\near(fair.tam) fair Tam: send near(fair.tam)
        \\talk(fair.coll) fair Coll: send talk(fair.coll)
        \\talk(harbour.pip) fair Pip: send talk(harbour.pip)
        \\talk(market.wren) fair Wren: send talk(market.wren)
        \\talk(harbour.mara) harbour Mara: send talk(harbour.mara)
        \\enter(market.gate) market MarketGate: send enter(market.gate)
        \\talk(market.wren) market Wren: send talk(market.wren)
        \\use(market.wren, .herring) market Wren: send use(market.wren, .herring)
        \\talk(market.oskar) market Oskar: send talk(market.oskar)
        \\near(market.oskar) market Oskar: send near(market.oskar)
        \\talk(market.hilde) market Hilde: send talk(market.hilde)
        \\
    , out.written());
}

test "an answer line for an enum is played with its first item" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\enum Fruit: .pear, .plum
        \\character mara
        \\    | Mara
        \\    on use(.Fruit): dock
        \\    on use: dock
        \\end character
        \\on happen(.plum): dock
        \\on happen(.Fruit): dock
        \\area dock
        \\    cue hello
        \\        | Hello.
        \\    end cue
        \\end area
        \\
    ;
    const story = try kreate_testing.story_from(arena, source, .unbound);
    var out: Writer.Allocating = .init(arena);
    try write_calls(story.linked, &out.writer);
    try testing.expectEqualStrings(
        \\use(mara, .Fruit) - -: send use(mara, .pear)
        \\use(mara) - -: send use(mara, .pear)
        \\happen(.plum) - -: send happen(.plum)
        \\happen(.Fruit) - -: send happen(.pear)
        \\
    , out.written());
}
