//! Over every name in the files of the samples: what names one thing is found from it, and it
//! is every place that has the name, no more and no less.

const std = @import("std");
const testing = std.testing;
const names = @import("names.zig");
const ranges = @import("ranges.zig");
const references = @import("references.zig");
const Session = @import("test_session.zig").Session;

const Allocator = std.mem.Allocator;
const Reference = references.Reference;
const Server = @import("server.zig").Server;
const Target = references.Target;

const samples = "../samples";
const file_bytes_max = 64 * 1024;

/// A place that names a target, which a look at every word found.
const Place = struct { target: Target, reference: Reference };

test "the references of a name are the places that have it" {
    const stories = [_][]const u8{ "story", "cabin", "road", "stair", "cardgame-workflow" };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var count: u32 = 0;
    for (stories) |name| {
        const path = try std.fs.path.join(arena, &.{ samples, name, "story.krt" });
        const absolute = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, path, arena);
        const limit: std.Io.Limit = .limited(file_bytes_max);
        const text = try std.Io.Dir.cwd().readFileAlloc(testing.io, path, arena, limit);
        var session: Session = undefined;
        try session.init();
        defer session.deinit();
        try session.start();
        try session.receive(try std.json.Stringify.valueAlloc(arena, .{
            .jsonrpc = "2.0",
            .method = "textDocument/didOpen",
            .params = .{ .textDocument = .{
                .uri = try std.fmt.allocPrint(arena, "file://{s}", .{absolute}),
                .languageId = "kreate",
                .version = 1,
                .text = text,
            } },
        }, .{}));
        try session.wait(200);
        count += try check_story(&session.server, arena);
    }
    try testing.expect(count > 1000);
}

/// How many names the story has.
fn check_story(server: *Server, arena: Allocator) !u32 {
    server.request.reset();
    server.sink = .init(server.stories.scratch.diagnostics);
    const link = server.stories.stories[0].linked.?;
    const story: names.Story = .of(link, server.request.allocator(), &server.sink);
    const places = try places_of(server, &story, arena);
    var expected: std.ArrayList(Reference) = .empty;
    for (places, 0..) |place, index| {
        const is_seen = for (places[0..index]) |before| {
            if (std.meta.eql(before.target, place.target)) break true;
        } else false;
        if (is_seen) continue;
        expected.clearRetainingCapacity();
        for (places[index..]) |other| {
            if (!std.meta.eql(other.target, place.target)) continue;
            try expected.append(arena, other.reference);
        }
        server.request.reset();
        const found = try references.list(&story, &server.request, place.target);
        try testing.expectEqualSlices(Reference, expected.items, found);
        const spelling = references.spelling_of(&story, place.target);
        for (found) |reference| {
            const text = story.files()[reference.file].bytes;
            const span = reference.span;
            try testing.expectEqualStrings(spelling, text[span.start..span.end]);
        }
    }
    return @intCast(places.len);
}

/// Every word of the story's files that names something.
fn places_of(server: *Server, story: *const names.Story, arena: Allocator) ![]const Place {
    var places: std.ArrayList(Place) = .empty;
    for (story.files(), 0..) |file, position| {
        const index: u32 = @intCast(position);
        server.request.reset();
        const contents = names.contents_of(story, index) orelse continue;
        const file_start = server.request.end_index;
        var end: u32 = 0;
        while (end < file.bytes.len) {
            const start = end;
            while (end < file.bytes.len and ranges.is_word_byte(file.bytes[end])) end += 1;
            if (end == start) {
                end += 1;
                continue;
            }
            server.request.end_index = file_start;
            const name = names.name_in(story, index, &contents, start) orelse continue;
            if (name.span.start > start or name.span.end < end) continue;
            const target = references.target_of(story, name.meaning) orelse continue;
            const span: ranges.Span = .{ .start = start, .end = end };
            const reference: Reference = .{ .file = index, .span = span };
            try places.append(arena, .{ .target = target, .reference = reference });
        }
    }
    return places.items;
}
