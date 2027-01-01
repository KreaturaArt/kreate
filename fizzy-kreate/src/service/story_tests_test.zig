//! Story tests in the editor (spec §11.6.3): a session that is saved as one.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Stall = @import("player_test.zig").Stall;

/// Plays a copy of a sample of several files, which the test may write in.
fn open_copy(play: *Stall, sample: []const u8) !void {
    try play.init("var gold = 1\n");
    errdefer play.deinit();
    const arena = play.bench.arena.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    var folder = try samples.openDir(testing.io, sample, .{ .iterate = true });
    defer folder.close(testing.io);
    var walker = try folder.walk(arena);
    defer walker.deinit();
    const into = play.temporary.dir;
    while (try walker.next(testing.io)) |entry| {
        if (entry.kind != .file) continue;
        const path = try std.fs.path.join(arena, &.{ sample, entry.path });
        try into.createDirPath(testing.io, std.fs.path.dirname(path).?);
        const bytes = try folder.readFileAlloc(testing.io, entry.path, arena, .unlimited);
        try into.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }
    const script = try std.fs.path.join(arena, &.{ sample, "story.krt" });
    const text = try into.readFileAlloc(testing.io, script, arena, .unlimited);
    play.path = try into.realPathFileAlloc(testing.io, script, arena);
    play.bench.service.desk.put(play.path, text);
    try play.do(.{ .order = .open, .words = .of(play.path) });
    try play.bench.rest();
    try play.look();
}

fn read(play: *Stall, path: []const u8) ![]const u8 {
    const arena = play.bench.arena.allocator();
    return play.temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
}

/// The last row, as `kind text`.
fn last_row(play: *Stall) ![]const u8 {
    const rows = play.scene.rows.slice();
    const row = &rows[rows.len - 1];
    const arena = play.bench.arena.allocator();
    return std.fmt.allocPrint(arena, "{t} {s}", .{ row.kind, row.text.slice() });
}

test "a session is saved as a test, with the seed and the language it has" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try play.do(.{ .order = .begin, .words = .of("start wick_talks") });
    try play.do(.{ .order = .seed, .number = 7 });
    try play.do(.{ .order = .speak, .words = .of("de") });
    try play.pick(1);
    try play.type_line("save-test promise");
    try testing.expectEqualStrings("answer saved tests/promise.krtest", try last_row(&play));
    const saved = try read(&play, "cabin/tests/promise.krtest");
    for ([_][]const u8{
        "\nseed 7\n", "\nlanguage de\n", "\nstart wick_talks\n", "\npick \"",
    }) |line| try testing.expect(std.mem.indexOf(u8, saved, line) != null);

    try play.pick(1);
    try play.type_line("save-test promise");
    const there = "remark not saved: 'tests/promise.krtest' is there already";
    try testing.expectEqualStrings(there, try last_row(&play));
    try testing.expectEqualStrings(saved, try read(&play, "cabin/tests/promise.krtest"));
}

test "what isn't saved as a test says why" {
    var play: Stall = undefined;
    try play.init("var gold = 1\n");
    defer play.deinit();
    try play.look();
    try play.type_line("save-test empty");
    try testing.expectEqualStrings("remark not saved: nothing was done yet", try last_row(&play));
    try play.type_line("set gold = 2");
    try play.type_line("save-test ../out");
    const takes = "remark 'save-test NAME' takes";
    try testing.expect(std.mem.startsWith(u8, try last_row(&play), takes));
    // The story is the text in the editor, which isn't on the disk.
    try play.change("var gold = 1\nvar silver = 1\n");
    try play.type_line("set silver = 2");
    try play.type_line("save-test silver");
    try testing.expectEqualStrings("answer saved tests/silver.krtest", try last_row(&play));
    try testing.expectError(error.FileNotFound, read(&play, "out.krtest"));
}
