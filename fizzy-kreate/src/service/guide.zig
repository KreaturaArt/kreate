//! The tour's lesson (spec §11.6.11): the tutorial that fizzy follows, checked as `kreate learn`
//! checks it (cli's `tutorial`), but with the texts that the writer has open in place of the
//! disk's, so that a lesson is solved as it is typed. What a lesson was found to be is kept until
//! something changes on the disk, and a lesson with a file that is open is checked again at each
//! link: the writer types in one lesson at a time, and the others are checked once.

const std = @import("std");
const assert = std.debug.assert;
const cli = @import("kreate_cli");
const boundary = @import("../boundary.zig");
const Sheet = @import("tray.zig").Sheet;
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Arena = std.heap.ArenaAllocator;
const Tutorial = cli.tutorial.Tutorial;
const lessons_max = cli.tutorial.lessons_max;

/// What a folder lesson's writer edits first.
const root_script = "story.krt";
/// A script is at most 1 MiB (spec §13.1).
const script_bytes_max = 1024 * 1024;

const Known = enum { unknown, solved, unsolved };

/// It must stay where it is.
pub const Guide = struct {
    io: std.Io,
    /// The tutorial's folder, or empty while none is followed.
    root_memory: [path_bytes_max]u8,
    root_len: u32,
    /// The lesson that fizzy shows, from 1; 0 for the first that isn't solved.
    asked: u32,
    /// Something changed since it checked.
    is_stale: bool,
    /// Of the server's links, when it checked.
    links_count: u64,
    known: [lessons_max]Known,

    /// The memory isn't filled.
    pub fn init(guide: *Guide, io: std.Io) void {
        guide.io = io;
        guide.root_len = 0;
        guide.asked = 0;
        guide.is_stale = false;
        guide.links_count = 0;
        guide.known = @splat(.unknown);
    }

    pub fn root(guide: *const Guide) []const u8 {
        return guide.root_memory[0..guide.root_len];
    }

    pub fn obey(guide: *Guide, play: *const boundary.Play) void {
        assert(play.order == .guide);
        const folder = play.words.slice();
        if (folder.len > guide.root_memory.len) return;
        if (!std.mem.eql(u8, folder, guide.root())) guide.known = @splat(.unknown);
        @memcpy(guide.root_memory[0..folder.len], folder);
        guide.root_len = @intCast(folder.len);
        guide.asked = play.number;
        // Following none says so once.
        guide.is_stale = true;
    }

    /// Something may have changed on the disk.
    pub fn hear(guide: *Guide) void {
        if (guide.root_len == 0) return;
        guide.known = @splat(.unknown);
        guide.is_stale = true;
    }

    /// Whether there is something to check: `links_count` is the server's.
    pub fn is_due(guide: *const Guide, links_count: u64) bool {
        if (guide.is_stale) return true;
        return guide.root_len > 0 and links_count != guide.links_count;
    }

    /// Checks the lessons up to the first that isn't solved, and the one shown, with `open`, and
    /// puts what it finds in `memory`.
    // lint: allow recursion: `tutorial.check` is the Tutorial's, not this `check`.
    pub fn check(
        guide: *Guide,
        open: []const cli.OpenFile,
        links_count: u64,
        memory: []align(8) u8,
    ) boundary.Lesson {
        assert(guide.is_due(links_count));
        const has_linked = links_count != guide.links_count;
        guide.is_stale = false;
        guide.links_count = links_count;
        if (guide.root_len == 0) return .empty;
        var arena_state: Arena = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        var sheet: Sheet(u8) = .init(memory);
        return guide.check_into(arena_state.allocator(), open, has_linked, &sheet) catch .{
            .root = sheet.copy(guide.root()) catch .empty,
            .report = .of("There is no memory to check the lesson."),
            .state = .broken,
        };
    }

    fn check_into(
        guide: *Guide,
        arena: std.mem.Allocator,
        open: []const cli.OpenFile,
        has_linked: bool,
        sheet: *Sheet(u8),
    ) !boundary.Lesson {
        assert(guide.root_len > 0);
        var said: std.Io.Writer.Allocating = .init(arena);
        const context: cli.Context = .{
            .io = guide.io,
            .arena = arena,
            .gpa = std.heap.smp_allocator,
            .cwd = .cwd(),
            .out = &said.writer,
            .err = &said.writer,
            .open_files = open,
        };
        const tutorial = Tutorial.open(&context, guide.root()) orelse return .{
            .root = try sheet.copy(guide.root()),
            .report = try sheet.copy(said.written()),
            .state = .broken,
        };
        if (has_linked) try guide.forget_open(&tutorial, arena, open);
        var reports: [2]std.Io.Writer.Allocating = .{ .init(arena), .init(arena) };
        const unsolved = guide.first_unsolved(&tutorial, &context, &reports[0]);
        const count = tutorial.count();
        const shown = if (guide.asked == 0)
            @min(unsolved, count - 1)
        else
            @min(guide.asked, count) - 1;
        const report = if (shown == unsolved) &reports[0] else report: {
            _ = guide.know(&tutorial, &context, shown, &reports[1]);
            break :report &reports[1];
        };
        const state: boundary.LessonState = if (guide.known[shown] == .unsolved)
            .unsolved
        else if (guide.asked == 0 and unsolved == count) .done else .solved;
        var lesson = try fill(&tutorial, arena, shown, &context, sheet);
        lesson.report = if (state == .unsolved) try sheet.copy(report.written()) else .empty;
        lesson.unsolved = unsolved;
        lesson.state = state;
        assert(lesson.index < lesson.count);
        return lesson;
    }

    /// The lessons that the writer may have changed, with a file of theirs open, are checked
    /// again.
    fn forget_open(
        guide: *Guide,
        tutorial: *const Tutorial,
        arena: std.mem.Allocator,
        open: []const cli.OpenFile,
    ) !void {
        for (0..tutorial.count()) |index| {
            const path = try tutorial.lesson_path(arena, @intCast(index));
            for (open) |file| {
                if (!std.mem.startsWith(u8, file.path, path)) continue;
                guide.known[index] = .unknown;
                break;
            }
        }
    }

    /// The first lesson that isn't solved, whose report goes to `report`, or `count` once all
    /// are.
    fn first_unsolved(
        guide: *Guide,
        tutorial: *const Tutorial,
        context: *const cli.Context,
        report: *std.Io.Writer.Allocating,
    ) u32 {
        const count = tutorial.count();
        var index: u32 = 0;
        while (index < count) : (index += 1) {
            // Only the one that isn't solved says something.
            report.clearRetainingCapacity();
            if (!guide.know(tutorial, context, index, report)) return index;
        }
        assert(index == count);
        return count;
    }

    /// Whether lesson `index` is solved, checked if it isn't known: then what it says goes to
    /// `report`. One that is known unsolved is checked again, for what it says.
    fn know(
        guide: *Guide,
        tutorial: *const Tutorial,
        context: *const cli.Context,
        index: u32,
        report: *std.Io.Writer.Allocating,
    ) bool {
        assert(index < tutorial.count());
        if (guide.known[index] == .solved) return true;
        const solved = tutorial.check(context, index, &report.writer);
        guide.known[index] = if (solved) .solved else .unsolved;
        return solved;
    }
};

/// What the manifest and the script say of lesson `index`, copied.
fn fill(
    tutorial: *const Tutorial,
    arena: std.mem.Allocator,
    index: u32,
    context: *const cli.Context,
    sheet: *Sheet(u8),
) !boundary.Lesson {
    const lesson = tutorial.lesson(index);
    const path = try tutorial.lesson_path(arena, index);
    const is_folder = !std.mem.endsWith(u8, path, ".krt");
    const script = if (is_folder) try std.fs.path.join(arena, &.{ path, root_script }) else path;
    const limit: std.Io.Limit = .limited(script_bytes_max);
    const text = context.open_text(script) orelse
        context.cwd.readFileAlloc(context.io, script, arena, limit) catch "";
    const pointer = lesson.pointer orelse cli.lessons.Lesson.Pointer{ .text = "", .view = null };
    return .{
        .root = try sheet.copy(tutorial.root),
        .path = try sheet.copy(path),
        .solution = try sheet.copy(try tutorial.solution_path(arena, index)),
        .script = try sheet.copy(script),
        .title = try sheet.copy(lesson.title),
        .task = try sheet.copy(try task_of(arena, text)),
        .hint = try sheet.copy(lesson.hint),
        .pointer_text = try sheet.copy(pointer.text),
        .pointer_view = try sheet.copy(pointer.view orelse ""),
        .index = index,
        .count = tutorial.count(),
    };
}

/// The comments that a script begins with, without their `//` and the first, which has the
/// lesson's number and title.
pub fn task_of(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var task: std.Io.Writer.Allocating = .init(arena);
    var lines = std.mem.splitScalar(u8, text, '\n');
    var number: u32 = 0;
    while (lines.next()) |line| : (number += 1) {
        const comment = std.mem.cutPrefix(u8, std.mem.trimEnd(u8, line, "\r"), "//") orelse break;
        if (number == 0) continue;
        const words = std.mem.cutPrefix(u8, comment, " ") orelse comment;
        // The empty line after the title says nothing.
        if (number == 1 and words.len == 0) continue;
        try task.writer.print("{s}\n", .{words});
    }
    return task.toOwnedSlice();
}

const testing = std.testing;

test "a lesson's task is the comments it begins with, after its title" {
    const text =
        \\// 01 · First light
        \\//
        \\// A story is made of lines.
        \\//
        \\//     | The lamp on the quay is lit.
        \\area quay
        \\// not this
        \\
    ;
    const task = try task_of(testing.allocator, text);
    defer testing.allocator.free(task);
    const expected = "A story is made of lines.\n\n    | The lamp on the quay is lit.\n";
    try testing.expectEqualStrings(expected, task);
}
