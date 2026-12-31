//! A session's limits (session.zig, spec §11.4.5): the most commands it holds, and one more.

const std = @import("std");
const testing = std.testing;
const kreate_testing = @import("testing.zig");
const session_module = @import("session.zig");

const Session = session_module.Session;
const commands_max = session_module.commands_max;

test "a session holds as many commands as it may, and with one more it can't be played again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, "var gold = 1\n", .unbound);
    const session = try arena.create(Session);
    session.init();
    for (0..commands_max) |_| session.note(story, .@"resume", "resume", null);
    try testing.expect(!session.full);
    try testing.expectEqual(commands_max, session.turns_count());

    // Half of them again: the other half is left out.
    session.rewind(commands_max / 2);
    try testing.expectEqual(commands_max / 2 - 1, session.last_turn());
    while (session.next_command(story)) |next| {
        try testing.expectEqualStrings("resume", next.text);
        session.note(story, .@"resume", next.text, null);
        session.pass();
    }
    try testing.expectEqual(commands_max / 2, session.played);

    // All that is stopped at waits, and a new command takes its place.
    session.rewind(0);
    session.stop();
    try testing.expectEqual(0, session.played);
    try testing.expectEqual(commands_max / 2, session.waiting_count());
    session.note(story, .{ .seed = 1 }, "seed 1", null);
    try testing.expectEqual(1, session.played);
    try testing.expectEqual(0, session.waiting_count());
    try testing.expectEqual(0, session.turns_count());

    for (0..commands_max) |_| session.note(story, .@"resume", "resume", null);
    try testing.expect(session.full);
    try testing.expectEqual(commands_max, session.played);
}
