//! `kreate learn [DIR] [--list]` (spec §11.4.1, §11.4.9): runs the tutorial kreatelings in the
//! folder DIR, the current one by default. It checks the lessons in order, prints what the first
//! that isn't solved needs, under a header that names it, and checks again whenever that lesson
//! or one of its tests is saved, as `kreate watch` does. From a lesson's second failure on, its
//! hint follows. A lesson that passes is named solved with the path of its solution, and the
//! next is checked; once the last is, the tutorial is done and the command ends. `--list` names
//! each lesson and whether it is solved, and ends. `--init` writes the lessons (learn_init.zig).

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const Status = @import("root.zig").Status;
const tutorial_module = @import("tutorial.zig");
const learn_init = @import("learn_init.zig");

const Tutorial = tutorial_module.Tutorial;
const Session = tutorial_module.Session;
const Step = tutorial_module.Step;
const Watcher = kreate.Watcher;

/// After the last lesson: where a writer goes on.
pub const last_words =
    \\
    \\Saltmarrow's book of evenings is yours now. Where to go on:
    \\  - a story of your own: a folder with a story.krt, then 'kreate init' in it, and
    \\    'kreate watch' while you write;
    \\  - the writer's guide, section 19 of kreate's spec:
    \\    https://github.com/KreaturaArt/kreate/blob/main/design/spec.md#19-writers-guide
    \\  - stories to read, the samples: https://github.com/KreaturaArt/kreate/tree/main/samples
    \\
;

/// How often the files are looked at, as `kreate watch` does.
const poll_interval_ms = 50;

const usage = "usage: kreate learn [DIR] [--list], or kreate learn --init [DIR]\n";

pub fn learn(context: *const Context, arguments: []const []const u8) Status {
    var path: ?[]const u8 = null;
    var lists = false;
    var inits = false;
    for (arguments) |argument| {
        if (std.mem.eql(u8, argument, "--list") and !lists and !inits) {
            lists = true;
        } else if (std.mem.eql(u8, argument, "--init") and !inits and !lists) {
            inits = true;
        } else if (argument.len == 0 or argument[0] == '-' or path != null) {
            context.err.writeAll(usage) catch {};
            return .usage;
        } else {
            path = argument;
        }
    }
    if (inits) return learn_init.init(context, path);
    return run(context, path orelse ".", lists);
}

fn run(context: *const Context, path: []const u8, lists: bool) Status {
    assert(path.len > 0);
    const tutorial = Tutorial.open(context, path) orelse return .failed;
    if (lists) return write_list(context, &tutorial);
    var learning: Learning = .init(context, &tutorial);
    defer learning.deinit();
    // Until the tutorial is done, or it is stopped: by the terminal, or because what it writes
    // is read no more.
    while (!(learning.report(.{}) catch return .failed)) {
        while (!(learning.poll_at(.now(context.io, .awake)) catch return .failed)) {
            std.Io.sleep(context.io, .fromMilliseconds(poll_interval_ms), .awake) catch
                return .ok;
        }
    }
    return .ok;
}

/// Each lesson by its number and title, and whether it is solved.
fn write_list(context: *const Context, tutorial: *const Tutorial) Status {
    var solved: [tutorial_module.lessons_max]bool = undefined;
    const count = tutorial.count();
    tutorial_module.list_solved(tutorial, context, solved[0..count]);
    const out = context.out;
    for (solved[0..count], 0..) |is_solved, index| {
        const lesson = tutorial.lesson(@intCast(index));
        const state = if (is_solved) "solved" else "to do ";
        out.print("{d:0>2}  {s}  {s}\n", .{ index + 1, state, lesson.title }) catch {};
    }
    const solved_count = std.mem.countScalar(bool, solved[0..count], true);
    assert(solved_count <= count);
    out.print("kreate: {d} of {d} lessons solved\n", .{ solved_count, count }) catch {};
    return .ok;
}

/// What ends the run: an output that is closed, the process itself, or a lesson that can't be
/// watched, which is said.
const Stopped = std.Io.Writer.Error || std.mem.Allocator.Error || std.Io.Cancelable ||
    error{Unwatched};

/// A writer's session, and the watcher on the lesson to do.
pub const Learning = struct {
    context: *const Context,
    session: Session,
    /// On the lesson to do and its tests; null before the first report, and once all is done.
    watcher: ?Watcher = null,
    /// The lesson it watches.
    watched: ?u32 = null,
    /// Where a report is made, freed by the next.
    report_arena: std.heap.ArenaAllocator,

    pub fn init(context: *const Context, tutorial: *const Tutorial) Learning {
        return .{
            .context = context,
            .session = .{ .tutorial = tutorial },
            .report_arena = .init(context.gpa),
        };
    }

    // lint: allow recursion: `watcher.deinit` is the Watcher's, not this `deinit`.
    pub fn deinit(learning: *Learning) void {
        if (learning.watcher) |*watcher| watcher.deinit();
        learning.report_arena.deinit();
        learning.* = undefined;
    }

    /// Checks the tutorial and says what it found; whether it is done. `options` go to the
    /// watcher of the lesson to do: a test that makes up its own time turns its events off.
    pub fn report(learning: *Learning, options: kreate.WatcherOptions) Stopped!bool {
        _ = learning.report_arena.reset(.retain_capacity);
        var own = learning.context.*;
        own.arena = learning.report_arena.allocator();
        const context = &own;
        const tutorial = learning.session.tutorial;
        var said: std.Io.Writer.Allocating = .init(context.gpa);
        defer said.deinit();
        const step = learning.session.check(context, &said.writer);
        try write_solved(context, tutorial, &step);
        const unsolved = step.unsolved orelse {
            const format = "kreate: all {d} lessons are solved: the tutorial is done\n";
            try context.out.print(format, .{tutorial.count()});
            try context.out.writeAll(last_words);
            try context.out.flush();
            return true;
        };
        const lesson = tutorial.lesson(unsolved);
        try context.out.print("kreate: lesson {d:0>2} of {d}, {s}: {s}\n", .{
            unsolved + 1,
            tutorial.count(),
            lesson.title,
            try tutorial.lesson_path(context.arena, unsolved),
        });
        try context.out.writeAll(said.written());
        if (step.shows_hint) try context.out.print("hint: {s}\n", .{lesson.hint});
        try context.out.flush();
        try learning.watch(context, unsolved, options);
        return false;
    }

    /// Looks at the lesson's files at the time `now` of the `awake` clock, and checks again
    /// once a save is quiet; whether it checked. A folder that can't be read is said, and
    /// watched on.
    // lint: allow recursion: `watcher.poll_at` is the Watcher's, not this `poll_at`.
    pub fn poll_at(learning: *Learning, now: std.Io.Timestamp) Stopped!bool {
        const context = learning.context;
        const watcher = &learning.watcher.?;
        const saved = watcher.poll_at(now) catch |failure| {
            story.report_walk(context, watcher.path, failure);
            try context.err.flush();
            return switch (failure) {
                error.OutOfMemory, error.Canceled => |stopping| stopping,
                else => false,
            };
        };
        if (saved == null) return false;
        try context.out.writeAll("\n");
        return true;
    }

    /// Watches lesson `index`, unless it does already.
    fn watch(
        learning: *Learning,
        context: *const Context,
        index: u32,
        options: kreate.WatcherOptions,
    ) Stopped!void {
        if (learning.watched == index) return;
        if (learning.watcher) |*watcher| watcher.deinit();
        learning.watcher = null;
        learning.watched = null;
        const lesson_path = try learning.session.tutorial.lesson_path(context.arena, index);
        var with_tests = options;
        with_tests.tests = true;
        const io = context.io;
        const made = Watcher.init(context.gpa, io, context.cwd, lesson_path, with_tests);
        learning.watcher = made catch |failure| {
            story.report_walk(context, lesson_path, failure);
            return switch (failure) {
                error.OutOfMemory, error.Canceled => |stopping| stopping,
                else => error.Unwatched,
            };
        };
        learning.watched = index;
        assert(learning.watcher != null);
    }
};

/// The lessons solved since the check before, each with its solution.
fn write_solved(
    context: *const Context,
    tutorial: *const Tutorial,
    step: *const Step,
) Stopped!void {
    assert(step.solved_from <= step.solved_to);
    var index = step.solved_from;
    while (index < step.solved_to) : (index += 1) {
        const format = "kreate: lesson {d:0>2}, {s}, is solved: compare yours with {s}\n";
        try context.out.print(format, .{
            index + 1,
            tutorial.lesson(index).title,
            try tutorial.solution_path(context.arena, index),
        });
    }
}
