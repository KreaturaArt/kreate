//! The story's numbers in the editor (census.zig). What counts is the compiler's.

const std = @import("std");
const testing = std.testing;
const open_copy = @import("story_tests_test.zig").open_copy;
const Stall = @import("player_test.zig").Stall;

/// What was counted since the last time: a line for each row, and what is said below them.
fn numbers_of(play: *Stall) ![]const u8 {
    try play.bench.rest();
    const found = play.bench.service.stand.receive_numbers() orelse return "nothing new\n";
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    const writer = &text.writer;
    for (found.slice()) |*row| {
        try writer.print("{t} {s} {d} {d}", .{ row.kind, row.name.slice(), row.texts, row.words });
        if (found.language.len > 0) try writer.print(" {d}%", .{row.percent_translated});
        try writer.writeByte('\n');
    }
    try writer.print("{s}\n", .{found.declared.slice()});
    if (found.message.len > 0) try writer.print("! {s}\n", .{found.message.slice()});
    return text.written();
}

test "the numbers are counted while they are looked at" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try testing.expectEqualStrings("nothing new\n", try numbers_of(&play));
    try play.do(.{ .order = .count, .number = 1 });
    const all =
        \\group lines 29 179
        \\group options' titles 4 22
        \\group texts of data 12 35
        \\group characters' names 2 3
        \\group tags 1 3
        \\total in all 48 242
        \\speaker nobody 8 36
        \\speaker keeper 14 88
        \\speaker wick 7 55
        \\folder  48 242
        \\folder table/ 13 67
        \\6 areas, 9 cues, 4 options, 5 functions, 6 routines, 6 variables
        \\
    ;
    try testing.expectEqualStrings(all, try numbers_of(&play));
    try testing.expectEqualStrings("nothing new\n", try numbers_of(&play));

    try play.do(.{ .order = .count, .number = 1, .words = .of("table") });
    const table = try numbers_of(&play);
    try testing.expect(std.mem.indexOf(u8, table, "total in all 13 67\n") != null);
    try testing.expect(std.mem.indexOf(u8, table, "folder  48 242\n") != null);

    try play.do(.{ .order = .speak, .words = .of("de") });
    const german = try numbers_of(&play);
    try testing.expect(std.mem.indexOf(u8, german, "total in all 13 67 100%\n") != null);

    // A text without its line ID can't be found in the catalog.
    const arena = play.bench.arena.allocator();
    const before = try play.temporary.dir.readFileAlloc(
        testing.io,
        "cabin/story.krt",
        arena,
        .unlimited,
    );
    const more = "\narea more\n    cue one\n        | One more.\n    end cue\nend area\n";
    play.bench.service.desk.put(play.path, try std.mem.concat(arena, u8, &.{ before, more }));
    try play.do(.{ .order = .count, .number = 1 });
    const changed = try numbers_of(&play);
    try testing.expect(std.mem.indexOf(u8, changed, "total in all 49 244\n") != null);
    try testing.expect(std.mem.endsWith(u8, changed, "run 'kreate lines'\n"));

    try play.do(.{ .order = .count });
    play.bench.service.desk.put(play.path, before);
    try testing.expectEqualStrings("nothing new\n", try numbers_of(&play));
}
