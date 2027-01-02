//! The tour's lesson in the editor (guide.zig): the tutorial that the maker wrote, followed,
//! with a lesson solved by the text that is open before it is saved.

const std = @import("std");
const testing = std.testing;
const cli = @import("kreate_cli");
const boundary = @import("../boundary.zig");
const Bench = @import("service_test.zig").Bench;
const Maker = @import("maker.zig").Maker;

const Lesson = boundary.Lesson;

/// A tutorial written into a temporary folder, and the service that follows it.
const Tour = struct {
    bench: Bench,
    temporary: testing.TmpDir,
    root: []const u8,
    lesson: Lesson,

    fn init(tour: *Tour) !void {
        try tour.bench.init();
        errdefer tour.bench.deinit();
        tour.temporary = testing.tmpDir(.{});
        const arena = tour.bench.arena.allocator();
        const chosen = try tour.temporary.dir.realPathFileAlloc(testing.io, ".", arena);
        var maker: Maker = undefined;
        try testing.expect(maker.learn(testing.io, chosen));
        tour.root = try arena.dupe(u8, maker.said());
        try testing.expectEqualStrings(chosen, tour.root);
        tour.lesson = .empty;
    }

    fn deinit(tour: *Tour) void {
        tour.bench.deinit();
        tour.temporary.cleanup();
    }

    /// Follows the tutorial with lesson `number` shown, from 1, or the first unsolved for 0.
    fn follow(tour: *Tour, number: u32) !void {
        const words: boundary.Bytes = .of(tour.root);
        const order: boundary.Play = .{ .order = .guide, .words = words, .number = number };
        tour.bench.service.stand.send(&order);
        try tour.look();
    }

    /// Takes the newest lesson.
    fn look(tour: *Tour) !void {
        try tour.bench.rest();
        tour.lesson = tour.bench.service.stand.receive_lesson() orelse return error.TestNoLesson;
    }

    fn read(tour: *Tour, path: []const u8) ![]const u8 {
        const limit: std.Io.Limit = .limited(1024 * 1024);
        const arena = tour.bench.arena.allocator();
        return std.Io.Dir.cwd().readFileAlloc(testing.io, path, arena, limit);
    }
};

fn contains(haystack: boundary.Bytes, needle: []const u8) bool {
    return std.mem.indexOf(u8, haystack.slice(), needle) != null;
}

test "a fresh tutorial shows its first lesson, which its open text solves before a save" {
    if (cli.tutorial_files.len == 0) return error.SkipZigTest;
    var tour: Tour = undefined;
    try tour.init();
    defer tour.deinit();
    try tour.follow(0);
    const first = tour.lesson;
    try testing.expectEqual(.unsolved, first.state);
    try testing.expectEqual(0, first.index);
    try testing.expectEqual(0, first.unsolved);
    try testing.expect(first.count > 1);
    try testing.expectEqualStrings("First light", first.title.slice());
    try testing.expectEqualStrings(tour.root, first.root.slice());
    try testing.expect(contains(first.task, "A story is made of lines."));
    try testing.expect(!contains(first.task, "01 ·"));
    try testing.expect(contains(first.report, "01_first_light.krt:"));
    try testing.expect(std.mem.endsWith(u8, first.script.slice(), "lessons/01_first_light.krt"));

    const script = try tour.bench.arena.allocator().dupe(u8, first.script.slice());
    const before = try tour.read(script);
    tour.bench.service.desk.put(script, try tour.read(first.solution.slice()));
    try tour.look();
    try testing.expectEqual(.unsolved, tour.lesson.state);
    try testing.expectEqual(1, tour.lesson.index);
    try testing.expectEqual(1, tour.lesson.unsolved);
    // The disk has what it had.
    try testing.expectEqualStrings(before, try tour.read(script));

    try tour.follow(1);
    try testing.expectEqual(.solved, tour.lesson.state);
    try testing.expectEqual(0, tour.lesson.index);
    try testing.expectEqual(0, tour.lesson.report.len);
}

test "a folder that is no tutorial says why, and following none says nothing" {
    var tour: Tour = undefined;
    try tour.bench.init();
    tour.temporary = testing.tmpDir(.{});
    defer tour.deinit();
    const arena = tour.bench.arena.allocator();
    tour.root = try tour.temporary.dir.realPathFileAlloc(testing.io, ".", arena);
    try tour.follow(0);
    try testing.expectEqual(.broken, tour.lesson.state);
    try testing.expect(contains(tour.lesson.report, "it has no lessons.ziggy"));
    tour.root = "";
    try tour.follow(0);
    try testing.expectEqual(.none, tour.lesson.state);
}
