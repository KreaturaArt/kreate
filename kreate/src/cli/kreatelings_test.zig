//! The tutorial kreatelings as this kreate embeds it (kreatelings-tutorial/, spec §11.4.9): each
//! lesson fails as it ships and passes with its solution, by the check `kreate learn` makes;
//! every file is one lesson's; the lessons are numbered from 01 without a gap and are short, and
//! their solutions use no keyword before a lesson introduces it and are laid out as `kreate fmt`
//! lays them out; and the schema beside the manifest is kreate's own.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;
const learn_init = @import("learn_init.zig");
const lessons_module = @import("lessons.zig");
const tutorial_module = @import("tutorial.zig");

const Tutorial = tutorial_module.Tutorial;
const tokenizer = compiler.tokenizer;

/// The longest a lesson may be, in lines: what fits on one screen.
const lesson_lines_max = 60;
/// Where the tests write the tutorial.
const root = "tutorial";

/// The embedded tutorial, written into a temporary folder, and opened.
const Desk = struct {
    folder: Folder,
    report: std.Io.Writer.Allocating,
    context: cli.Context,
    tutorial: Tutorial,

    /// It must stay where it is.
    fn init(desk: *Desk) !void {
        desk.folder = .init();
        errdefer desk.folder.deinit();
        _ = try desk.folder.run(&.{ "learn", "--init", root });
        const arena = desk.folder.arena_state.allocator();
        desk.report = .init(arena);
        desk.context = .{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = desk.folder.temporary.dir,
            .out = &desk.report.writer,
            .err = &desk.report.writer,
        };
        desk.tutorial = Tutorial.open(&desk.context, root) orelse {
            std.debug.print("{s}", .{desk.report.written()});
            return error.TestNoTutorial;
        };
    }

    fn deinit(desk: *Desk) void {
        desk.folder.deinit();
    }

    /// Whether lesson `index` is solved; what the check says, if it isn't, is kept.
    fn is_solved(desk: *Desk, index: u32) bool {
        desk.report.clearRetainingCapacity();
        return desk.tutorial.check(&desk.context, index, &desk.report.writer);
    }

    /// Writes lesson `index`'s solution over the lesson: each of its files.
    fn mend(desk: *Desk, index: u32) !void {
        const lesson = desk.tutorial.lesson(index);
        const arena = desk.folder.arena_state.allocator();
        const solution = try lesson.solution_path(arena);
        var count: u32 = 0;
        for (learn_init.files) |file| {
            if (!is_in(file.path, solution)) continue;
            const rest = file.path[solution.len..];
            const target = try std.mem.concat(arena, u8, &.{ root, "/", lesson.path, rest });
            try desk.folder.write(target, file.bytes);
            count += 1;
        }
        try testing.expect(count > 0);
    }
};

/// Whether the file at `path` is the one at `part`, or in the folder at `part`.
fn is_in(path: []const u8, part: []const u8) bool {
    if (std.mem.eql(u8, path, part)) return true;
    return std.mem.startsWith(u8, path, part) and path.len > part.len and path[part.len] == '/';
}

test "each lesson fails as it ships, and passes with its solution" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    for (0..desk.tutorial.count()) |index| {
        const at: u32 = @intCast(index);
        const lesson = desk.tutorial.lesson(at);
        if (desk.is_solved(at)) {
            std.debug.print("'{s}' is solved as it ships\n", .{lesson.path});
            return error.TestLessonSolved;
        }
        try desk.mend(at);
        if (!desk.is_solved(at)) {
            std.debug.print("'{s}' fails with its solution:\n{s}", .{
                lesson.path,
                desk.report.written(),
            });
            return error.TestSolutionFails;
        }
    }
}

test "the lessons are numbered from 01 without a gap, and each file is one lesson's" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const tutorial = &desk.tutorial;
    const arena = desk.folder.arena_state.allocator();
    var buffer: [8]u8 = undefined;
    for (0..tutorial.count()) |index| {
        const name = tutorial.lesson(@intCast(index)).path[lessons_module.lessons_folder.len..];
        const number = try std.fmt.bufPrint(&buffer, "{d:0>2}_", .{index + 1});
        if (!std.mem.startsWith(u8, name, number)) {
            std.debug.print("lesson {d} is '{s}'\n", .{ index + 1, name });
            return error.TestLessonNumber;
        }
    }
    var tests_count: [tutorial_module.lessons_max]u32 = @splat(0);
    for (learn_init.files) |file| {
        const owner = try owner_of(tutorial, arena, file.path) orelse continue;
        if (is_test(file.path)) tests_count[owner] += 1;
    }
    for (tests_count[0..tutorial.count()], 0..) |count, index| {
        if (count > 0) continue;
        std.debug.print("'{s}' has no tests\n", .{tutorial.lesson(@intCast(index)).path});
        return error.TestNoTests;
    }
}

fn is_test(path: []const u8) bool {
    return std.mem.endsWith(u8, path, compiler.story_files.test_extension);
}

/// The lesson whose file, test or solution the embedded file at `path` is; null for one that
/// is no lesson's, the manifest and the README; an error for another.
fn owner_of(tutorial: *const Tutorial, arena: std.mem.Allocator, path: []const u8) !?u32 {
    const lessons = lessons_module.lessons_folder;
    const solutions = lessons_module.solutions_folder;
    if (!std.mem.startsWith(u8, path, lessons) and !std.mem.startsWith(u8, path, solutions)) {
        return null;
    }
    for (0..tutorial.count()) |index| {
        const lesson = tutorial.lesson(@intCast(index));
        if (is_in(path, lesson.path)) return @intCast(index);
        if (is_in(path, try lesson.solution_path(arena))) return @intCast(index);
        // A one-file lesson's tests are beside it, named after its script.
        const stem = std.fs.path.stem(lesson.path);
        const folder = std.fs.path.dirname(lesson.path).?;
        const tests = try std.fs.path.join(arena, &.{ folder, "tests" });
        const in_tests = std.mem.startsWith(u8, path, tests) and path.len > tests.len;
        if (in_tests and std.mem.startsWith(u8, path[tests.len + 1 ..], stem)) {
            return @intCast(index);
        }
    }
    std.debug.print("'{s}' is no lesson's\n", .{path});
    return error.TestStrayFile;
}

test "each lesson is short, and uses no keyword before a lesson introduces it" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const tutorial = &desk.tutorial;
    const arena = desk.folder.arena_state.allocator();
    for (learn_init.files) |file| {
        if (!std.mem.endsWith(u8, file.path, ".krt")) continue;
        const owner = try owner_of(tutorial, arena, file.path) orelse continue;
        const is_lesson = std.mem.startsWith(u8, file.path, lessons_module.lessons_folder);
        if (is_lesson and std.mem.count(u8, file.bytes, "\n") > lesson_lines_max) {
            std.debug.print("'{s}' is longer than {d} lines\n", .{ file.path, lesson_lines_max });
            return error.TestLessonLong;
        }
        // A lesson as it ships may read as other words than it means: its solution says.
        if (!is_lesson) try expect_keywords_introduced(tutorial, owner, file);
    }
}

/// That the script `file` of lesson `owner` uses only keywords the lessons up to it introduce.
fn expect_keywords_introduced(
    tutorial: *const Tutorial,
    owner: u32,
    file: @TypeOf(learn_init.files[0]),
) !void {
    const known = tutorial.manifest.lessons[0 .. owner + 1];
    var scanner: tokenizer.Tokenizer = .init(file.bytes);
    var tokens_count: u32 = 0;
    while (tokens_count < file.bytes.len + 1) : (tokens_count += 1) {
        const token = scanner.next();
        if (token.tag == .end_of_file) break;
        const word = token.tag.keyword() orelse continue;
        if (lessons_module.introducer(known, word) != null) continue;
        std.debug.print("'{s}' uses '{s}', which no lesson up to it introduces\n", .{
            file.path,
            word,
        });
        return error.TestKeywordEarly;
    } else unreachable;
}

test "the solutions are laid out as kreate fmt lays them out, and the schema is kreate's" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var folder: Folder = .init();
    defer folder.deinit();
    _ = try folder.run(&.{ "learn", "--init", root });
    _ = try folder.run(&.{ "fmt", "--check", root ++ "/" ++ lessons_module.solutions_folder });
    const schema = try folder.read(root ++ "/" ++ lessons_module.schema_path);
    try testing.expectEqualStrings(lessons_module.schema, schema);
    assert(schema.len > 0);
}
