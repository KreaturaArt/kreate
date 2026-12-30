//! Every name of a sample's script can be renamed, and a rename that misses a place can't.

const std = @import("std");
const testing = std.testing;
const ranges = @import("ranges.zig");
const references = @import("references.zig");
const renames = @import("renames.zig");
const Session = @import("test_session.zig").Session;

const Place = renames.Place;

test "a name that no other has fits every name of a script" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    const uri = try session.open_sample(arena_state.allocator(), "road");
    const server = &session.server;
    const slot = server.documents.find(uri).?;
    const text = server.documents.text_of(slot).?;
    var count: u32 = 0;
    for (text, 0..) |byte, offset| {
        const is_start = offset == 0 or !ranges.is_word_byte(text[offset - 1]);
        if (!is_start or !ranges.is_word_byte(byte)) continue;
        server.request.reset();
        const position = ranges.position_of(text, @intCast(offset), server.encoding);
        const place: Place = .{ .story = 0, .slot = slot, .position = position };
        const name = switch (try renames.prepare(server, place)) {
            .refusal => continue,
            .name => |name| name,
        };
        try testing.expectEqual(position, name.range.start);
        switch (try renames.rename(server, place, "zebra_stripes")) {
            .refusal => |refusal| {
                std.debug.print("{s}: {s}\n", .{ name.spelling, refusal });
                return error.Refused;
            },
            .edit => |edit| try testing.expect(edit.changes.changes.?.map.count() > 0),
        }
        count += 1;
    }
    try testing.expect(count > 50);
}

test "a rename is refused when a place it leaves out names the thing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    const uri = try session.open_sample(arena_state.allocator(), "road");
    const server = &session.server;
    const slot = server.documents.find(uri).?;
    const text = server.documents.text_of(slot).?;
    const offset: u32 = @intCast(std.mem.find(u8, text, "runs = 0").?);
    const position = ranges.position_of(text, offset, server.encoding);
    server.request.reset();
    const place: Place = .{ .story = 0, .slot = slot, .position = position };
    const name = (try renames.prepare(server, place)).name;
    const list = try references.list(&name.story, &server.request, name.target);
    try testing.expect(list.len > 2);
    const refusal_of = renames.refusal_of;
    // Its own name again, so that the story links whatever is left out.
    try testing.expectEqual(null, try refusal_of(server, 0, &name.story, list, "runs"));
    const cases = [_]struct { []const references.Reference, references.Reference }{
        .{ list[1..], list[0] },
        .{ list[0 .. list.len - 1], list[list.len - 1] },
    };
    for (cases) |case| {
        const refusal = (try refusal_of(server, 0, &name.story, case[0], "runs")).?;
        const path = name.story.files()[case[1].file].path;
        const at = ranges.position_of(
            name.story.files()[case[1].file].bytes,
            case[1].span.start,
            .@"utf-8",
        );
        const expected = "with the name 'runs', {s}:{d}:{d} means something else";
        var buffer: [256]u8 = undefined;
        try testing.expectEqualStrings(
            try std.fmt.bufPrint(&buffer, expected, .{ path, at.line + 1, at.character + 1 }),
            refusal,
        );
    }
}
