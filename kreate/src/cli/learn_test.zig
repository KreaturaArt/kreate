//! `kreate learn` (learn.zig, tutorial.zig) on a tutorial of two lessons in a temporary folder:
//! where it stops, what it says, when the hint comes, and a save that mends a lesson. The tests
//! take the time themselves, without file events, so none of them waits.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;
const learn = @import("learn.zig");
const Learning = learn.Learning;
const Tutorial = @import("tutorial.zig").Tutorial;

const manifest =
    \\.lessons = [
    \\    .{
    \\        .path = "lessons/01_first_light.krt",
    \\        .title = "First light",
    \\        .hint = "Put '| ' before the sentence.",
    \\    },
    \\    .{
    \\        .path = "lessons/02_the_quay.krt",
    \\        .title = "The quay",
    \\        .hint = "The test says what the quay is.",
    \\    },
    \\],
    \\
;

const first_broken =
    \\area quay
    \\    cue dusk
    \\        The lamp on the quay is lit.
    \\    end cue
    \\end area
    \\
;
const first_mended =
    \\area quay
    \\    cue dusk
    \\        | The lamp on the quay is lit.
    \\    end cue
    \\end area
    \\
;
const first_test =
    \\start quay
    \\expect | The lamp on the quay is lit.
    \\expect ended
    \\
;
const second_broken =
    \\area quay
    \\    cue dusk
    \\        | The quay is loud.
    \\    end cue
    \\end area
    \\
;
const second_mended =
    \\area quay
    \\    cue dusk
    \\        | The quay is quiet.
    \\    end cue
    \\end area
    \\
;
const second_test =
    \\start quay
    \\expect | The quay is quiet.
    \\expect ended
    \\
;

fn write_tutorial(folder: *Folder) !void {
    try folder.write("lessons.ziggy", manifest);
    try folder.write("lessons/01_first_light.krt", first_broken);
    try folder.write("lessons/02_the_quay.krt", second_broken);
    try folder.write("lessons/tests/01_first_light.krtest", first_test);
    try folder.write("lessons/tests/02_the_quay.krtest", second_test);
    try folder.write("solutions/01_first_light.krt", first_mended);
    try folder.write("solutions/02_the_quay.krt", second_mended);
}

/// A tutorial in a temporary folder, and a writer's session of `kreate learn` with it.
const Desk = struct {
    folder: Folder,
    out: std.Io.Writer.Allocating,
    err: std.Io.Writer.Allocating,
    context: cli.Context,
    tutorial: Tutorial,
    learning: Learning,
    now: std.Io.Timestamp,

    /// It must stay where it is.
    fn init(desk: *Desk) !void {
        desk.folder = .init();
        errdefer desk.folder.deinit();
        try write_tutorial(&desk.folder);
        const arena = desk.folder.arena_state.allocator();
        desk.out = .init(arena);
        desk.err = .init(arena);
        desk.context = .{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = desk.folder.temporary.dir,
            .out = &desk.out.writer,
            .err = &desk.err.writer,
        };
        desk.tutorial = Tutorial.open(&desk.context, ".") orelse return error.TestNoTutorial;
        desk.learning = .init(&desk.context, &desk.tutorial);
        desk.now = .now(testing.io, .awake);
    }

    fn deinit(desk: *Desk) void {
        desk.learning.deinit();
        desk.folder.deinit();
    }

    /// What a report says, and whether the tutorial is done.
    fn report(desk: *Desk) !struct { []const u8, bool } {
        desk.out.clearRetainingCapacity();
        const done = try desk.learning.report(.{ .events = false });
        try testing.expectEqualStrings("", desk.err.written());
        return .{ desk.out.written(), done };
    }

    /// Polls, the test's time going on by 50 ms each, until a save is quiet: at most a second.
    fn settle(desk: *Desk) !void {
        for (0..20) |_| {
            desk.now = desk.now.addDuration(.fromMilliseconds(50));
            if (try desk.learning.poll_at(desk.now)) return;
        }
        return error.TestNoChange;
    }
};

const first_header = "kreate: lesson 01 of 2, First light: lessons/01_first_light.krt\n";
const first_error = "01_first_light.krt:3:13: a text line starts with '|', a spoken one " ++
    "with a name and ':'\n";
const second_header = "kreate: lesson 02 of 2, The quay: lessons/02_the_quay.krt\n";

test "fresh lessons stop at the first, and its hint comes with the second failure" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const said, const done = try desk.report();
    try testing.expect(!done);
    try testing.expectEqualStrings(first_header ++ first_error, said);
    const again, _ = try desk.report();
    try testing.expectEqualStrings(
        first_header ++ first_error ++ "hint: Put '| ' before the sentence.\n",
        again,
    );
}

test "a mended lesson, once saved, is solved with its solution, and the next one follows" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    _ = try desk.report();
    try desk.folder.write("lessons/01_first_light.krt", first_mended);
    try desk.settle();
    const said, const done = try desk.report();
    try testing.expect(!done);
    const solved = "kreate: lesson 01, First light, is solved: compare yours with " ++
        "solutions/01_first_light.krt\n";
    try testing.expect(std.mem.startsWith(u8, said, solved ++ second_header));
    try testing.expect(std.mem.indexOf(u8, said, "The quay is quiet.") != null);
    try testing.expect(std.mem.endsWith(u8, said, "kreate: 1 of 1 tests failed\n"));
    // Its first failure: no hint yet.
    try testing.expect(std.mem.indexOf(u8, said, "hint:") == null);

    // A saved test is watched too; the last lesson mended ends the tutorial.
    try desk.folder.write("lessons/02_the_quay.krt", second_mended);
    try desk.folder.write("lessons/tests/02_the_quay.krtest", second_test ++ "\n");
    try desk.settle();
    const last, const ended = try desk.report();
    try testing.expect(ended);
    try testing.expectEqualStrings("kreate: lesson 02, The quay, is solved: compare yours " ++
        "with solutions/02_the_quay.krt\n" ++
        "kreate: all 2 lessons are solved: the tutorial is done\n" ++ learn.last_words, last);
}

test "a lesson that comes undone is the one to do again" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    try desk.folder.write("lessons/01_first_light.krt", first_mended);
    const said, _ = try desk.report();
    // What was solved before the session isn't said.
    try testing.expect(std.mem.startsWith(u8, said, second_header));
    try desk.folder.write("lessons/01_first_light.krt", first_broken);
    const undone, _ = try desk.report();
    try testing.expectEqualStrings(first_header ++ first_error, undone);
}

test "--list names each lesson and whether it is solved" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_tutorial(&folder);
    try folder.write("lessons/01_first_light.krt", first_mended);
    try folder.expect_run(&.{ "learn", "--list" }, .ok,
        \\01  solved  First light
        \\02  to do   The quay
        \\kreate: 1 of 2 lessons solved
        \\
    , "");
}

test "a tutorial whose lessons are all solved is done at once" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_tutorial(&folder);
    try folder.write("lessons/01_first_light.krt", first_mended);
    try folder.write("lessons/02_the_quay.krt", second_mended);
    const done = "kreate: all 2 lessons are solved: the tutorial is done\n";
    try folder.expect_run(&.{ "learn", "." }, .ok, done ++ learn.last_words, "");
}

test "a manifest that names a missing lesson is an error at its place" {
    var folder: Folder = .init();
    defer folder.deinit();
    try write_tutorial(&folder);
    try folder.write("lessons.ziggy", manifest[0 .. manifest.len - "],\n".len] ++
        \\    .{
        \\        .path = "lessons/03_the_tide_turns.krt",
        \\        .title = "The tide turns",
        \\        .hint = "Cues play from the top down.",
        \\    },
        \\],
        \\
    );
    try folder.expect_run(&.{ "learn", "--list" }, .failed, "",
        \\lessons.ziggy:13:17: no lesson at 'lessons/03_the_tide_turns.krt'
        \\
    );
    try folder.expect_run(&.{ "learn", "nowhere" }, .failed, "", "kreate: no kreatelings at " ++
        "'nowhere': it has no lessons.ziggy; 'kreate learn --init' writes the lessons\n");
    const usage = "usage: kreate learn [DIR] [--list], or kreate learn --init [DIR]\n";
    try folder.expect_run(&.{ "learn", "a", "b" }, .usage, "", usage);
}

test "a lesson is checked with the texts an editor has open, in place of the disk's" {
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const tutorial = &desk.tutorial;
    var report: std.Io.Writer.Allocating = .init(testing.allocator);
    defer report.deinit();
    try testing.expect(!tutorial.check(&desk.context, 0, &report.writer));
    var editing = desk.context;
    const mended: cli.OpenFile = .{ .path = "lessons/01_first_light.krt", .bytes = first_mended };
    editing.open_files = &.{mended};
    report.clearRetainingCapacity();
    try testing.expect(tutorial.check(&editing, 0, &report.writer));
    try testing.expectEqualStrings("kreate: 1 test passed\n", report.written());
    // A test that is open is read as it is too.
    const other: cli.OpenFile = .{
        .path = "lessons/tests/01_first_light.krtest",
        .bytes = "start quay\nexpect | The lamp is out.\n",
    };
    editing.open_files = &.{ mended, other };
    report.clearRetainingCapacity();
    try testing.expect(!tutorial.check(&editing, 0, &report.writer));
    // The disk has what it had.
    try testing.expect(!tutorial.check(&desk.context, 0, &report.writer));
}
