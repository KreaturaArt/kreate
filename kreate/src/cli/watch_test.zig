//! `kreate watch` (watch.zig): the first report is what `kreate check` prints, and each save
//! gives one more. The tests take the time themselves, so none of them waits.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");
const Watching = @import("watch.zig").Watching;
const WatcherOptions = @import("kreate").WatcherOptions;

const good =
    \\character hollis
    \\    | Hollis
    \\end character
    \\area shop
    \\    cue stall
    \\        hollis: | Welcome.
    \\    end cue
    \\end area
    \\
;
const broken = "area shop\n    cue stall\n        go nowhere\n    end cue\nend area\n";

/// The tests make up their own time, so the watcher lists the files at each poll: a file
/// event comes from another thread, in real time, and may come after the polls are over.
const no_events: WatcherOptions = .{ .events = false };

/// A story in a temporary folder, a watch on it, and the time.
const Desk = struct {
    temporary: testing.TmpDir,
    out_buffer: [8 * 1024]u8,
    err_buffer: [8 * 1024]u8,
    out: std.Io.Writer,
    err: std.Io.Writer,
    context: cli.Context,
    now: std.Io.Timestamp,

    fn init(desk: *Desk, arena: std.mem.Allocator) !void {
        desk.temporary = testing.tmpDir(.{});
        errdefer desk.temporary.cleanup();
        try desk.save("story.krt", good);
        desk.out = .fixed(&desk.out_buffer);
        desk.err = .fixed(&desk.err_buffer);
        desk.context = .{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = desk.temporary.dir,
            .out = &desk.out,
            .err = &desk.err,
        };
        desk.now = .now(testing.io, .awake);
    }

    fn save(desk: *Desk, comptime name: []const u8, bytes: []const u8) !void {
        const io = testing.io;
        try desk.temporary.dir.createDirPath(io, "story");
        try desk.temporary.dir.writeFile(io, .{ .sub_path = "story/" ++ name, .data = bytes });
    }

    /// Polls for 400 ms, long enough for a save to be seen and quiet.
    fn settle(desk: *Desk, watching: *Watching) !void {
        for (0..8) |_| {
            desk.now = desk.now.addDuration(.fromMilliseconds(50));
            try watching.poll_at(desk.now);
        }
    }

    /// What `kreate check` prints for the story now, in `arena`.
    fn checked(desk: *Desk, arena: std.mem.Allocator) ![2][]const u8 {
        desk.clear();
        _ = cli.run(&desk.context, &.{ "check", "story" });
        const said: [2][]const u8 = .{
            try arena.dupe(u8, desk.out.buffered()),
            try arena.dupe(u8, desk.err.buffered()),
        };
        desk.clear();
        return said;
    }

    fn clear(desk: *Desk) void {
        _ = desk.out.consumeAll();
        _ = desk.err.consumeAll();
    }
};

test "kreate watch: the first report is a check's, and each save gives its own" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var desk: Desk = undefined;
    try desk.init(arena);
    defer desk.temporary.cleanup();
    var watching: Watching = try .init(&desk.context, "story", no_events);
    defer watching.deinit();

    const first_out, const first_err = try desk.checked(arena);
    try testing.expect(first_out.len > 0);
    try testing.expectEqualStrings("", first_err);
    watching.report();
    try testing.expectEqualStrings(first_out, desk.out.buffered());
    desk.clear();
    try desk.settle(&watching);
    try testing.expectEqualStrings("", desk.out.buffered());
    watching.are_notes_listed = true;
    watching.report();
    try testing.expect(std.mem.count(u8, desk.out.buffered(), "\n") > 1);
    watching.are_notes_listed = false;
    desk.clear();

    // A broken script, saved with a new file beside it: one report.
    try desk.save("story.krt", broken);
    try desk.save("more.krt", "var coins = 1\n");
    const broken_out, const broken_err = try desk.checked(arena);
    try testing.expectEqualStrings("", broken_out);
    try testing.expect(broken_err.len > 0);
    try desk.settle(&watching);
    try testing.expectEqualStrings(
        "kreate: story.krt changed\nkreate: more.krt added\n",
        desk.out.buffered(),
    );
    try testing.expectEqualStrings(broken_err, desk.err.buffered());

    // The first script again, and the other file gone: the first report again.
    desk.clear();
    try desk.save("story.krt", good);
    try desk.temporary.dir.deleteFile(testing.io, "story/more.krt");
    try desk.settle(&watching);
    const expected = try std.mem.concat(arena, u8, &.{
        "kreate: story.krt changed\nkreate: more.krt removed\n", first_out,
    });
    try testing.expectEqualStrings(expected, desk.out.buffered());
    try testing.expectEqualStrings("", desk.err.buffered());
}

test "kreate watch: a folder that is gone is said once, and watched on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var desk: Desk = undefined;
    try desk.init(arena_state.allocator());
    defer desk.temporary.cleanup();
    var watching: Watching = try .init(&desk.context, "story", no_events);
    defer watching.deinit();
    try desk.temporary.dir.deleteTree(testing.io, "story");
    try desk.settle(&watching);
    try desk.settle(&watching);
    try testing.expectEqualStrings("kreate: no story at 'story'\n", desk.err.buffered());
    try testing.expectEqualStrings("", desk.out.buffered());
    desk.clear();
    try desk.save("story.krt", broken);
    try desk.settle(&watching);
    try testing.expectEqualStrings("kreate: story.krt changed\n", desk.out.buffered());
    try testing.expect(desk.err.buffered().len > 0);
}

test "kreate watch: reports are made in the memory of those before" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var desk: Desk = undefined;
    try desk.init(arena_state.allocator());
    defer desk.temporary.cleanup();
    var watching: Watching = try .init(&desk.context, "story", no_events);
    defer watching.deinit();
    for (0..2) |_| watching.report();
    const held_bytes = watching.report_arena.queryCapacity();
    try testing.expect(held_bytes > 0);
    for (0..16) |_| {
        desk.clear();
        watching.report();
    }
    try testing.expectEqual(held_bytes, watching.report_arena.queryCapacity());
}

test "kreate watch: no story, and a command line it doesn't take" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var desk: Desk = undefined;
    try desk.init(arena_state.allocator());
    defer desk.temporary.cleanup();
    const missing = cli.run(&desk.context, &.{ "watch", "absent" });
    try testing.expectEqual(cli.Status.failed, missing);
    try testing.expectEqualStrings("kreate: no story at 'absent'\n", desk.err.buffered());
    desk.clear();
    try testing.expectEqual(cli.Status.usage, cli.run(&desk.context, &.{ "watch", "a", "b" }));
    try testing.expectEqualStrings("usage: kreate watch [DIR] [--notes]\n", desk.err.buffered());
}
