//! kreatelings checked (spec §11.4.9): a tutorial's lessons in the order of its manifest,
//! each solved when it links without an error and its story tests pass, with `--cover` where
//! the manifest asks for it. Nothing records progress: the first lesson that isn't solved is
//! the one to do. `kreate learn` runs it, and an editor's tour does (M13.11) with the same
//! calls, so nothing here prints but into the writer it is given.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const compiler = @import("compiler");
const Context = @import("context.zig").Context;
const lessons_module = @import("lessons.zig");
const run_tests = @import("test.zig").run_tests;

pub const Lesson = lessons_module.Lesson;
pub const Manifest = lessons_module.Manifest;
pub const lessons_max = lessons_module.lessons_max;

/// A tutorial's folder and its manifest.
pub const Tutorial = struct {
    /// The folder, as it was given: paths are joined to it.
    root: []const u8,
    manifest: Manifest,

    /// The tutorial at `root`, its manifest read and each of its lessons there; null when it
    /// isn't, and then why is written to `context.err`. It is allocated from `context.arena`.
    pub fn open(context: *const Context, root: []const u8) ?Tutorial {
        assert(root.len > 0);
        const manifest_path = join(context.arena, root, lessons_module.path) catch
            return no_memory(context);
        const source = context.cwd.readFileAlloc(
            context.io,
            manifest_path,
            context.arena,
            .limited(lessons_module.bytes_max + 1),
        ) catch |failure| {
            const said = switch (failure) {
                error.FileNotFound => context.err.print(
                    "kreate: no kreatelings at '{s}': it has no {s}; " ++
                        "'kreate learn --init' writes the lessons\n",
                    .{ root, lessons_module.path },
                ),
                else => context.err.print("kreate: can't read '{s}': {t}\n", .{
                    manifest_path,
                    failure,
                }),
            };
            said catch {};
            return null;
        };
        var diagnostic: kreate_data.Diagnostic = .{};
        const manifest = lessons_module.read(context.arena, source, &diagnostic) catch |failure| {
            switch (failure) {
                error.OutOfMemory => return no_memory(context),
                error.ManifestInvalid => write_diagnostic(context, root, &diagnostic),
            }
            return null;
        };
        const tutorial: Tutorial = .{ .root = root, .manifest = manifest };
        if (!tutorial.has_every_lesson(context)) return null;
        assert(tutorial.count() > 0);
        return tutorial;
    }

    pub fn count(tutorial: *const Tutorial) u32 {
        assert(tutorial.manifest.lessons.len <= lessons_max);
        return @intCast(tutorial.manifest.lessons.len);
    }

    pub fn lesson(tutorial: *const Tutorial, index: u32) *const Lesson {
        assert(index < tutorial.count());
        return &tutorial.manifest.lessons[index];
    }

    /// The path of lesson `index`'s story from where the command runs.
    pub fn lesson_path(
        tutorial: *const Tutorial,
        arena: std.mem.Allocator,
        index: u32,
    ) error{OutOfMemory}![]const u8 {
        return join(arena, tutorial.root, tutorial.lesson(index).path);
    }

    /// The path of lesson `index`'s solution from where the command runs.
    pub fn solution_path(
        tutorial: *const Tutorial,
        arena: std.mem.Allocator,
        index: u32,
    ) error{OutOfMemory}![]const u8 {
        const solution = try tutorial.lesson(index).solution_path(arena);
        return join(arena, tutorial.root, solution);
    }

    /// Whether every lesson is where the manifest says; the first that isn't is told.
    fn has_every_lesson(tutorial: *const Tutorial, context: *const Context) bool {
        for (0..tutorial.count()) |index| {
            const at: u32 = @intCast(index);
            const story_path = tutorial.lesson_path(context.arena, at) catch {
                _ = no_memory(context);
                return false;
            };
            _ = context.cwd.statFile(context.io, story_path, .{}) catch {
                var diagnostic: kreate_data.Diagnostic = .{};
                tutorial.manifest.fail_at_path(at, &diagnostic, "no lesson at '{s}'", .{
                    tutorial.lesson(at).path,
                });
                write_diagnostic(context, tutorial.root, &diagnostic);
                return false;
            };
        }
        return true;
    }

    /// Checks lesson `index`, writing what `kreate check` and `kreate test` would say of it to
    /// `report`; whether it is solved. It works in memory of `context.gpa` that it frees.
    pub fn check(
        tutorial: *const Tutorial,
        context: *const Context,
        index: u32,
        report: *std.Io.Writer,
    ) bool {
        var arena_state: std.heap.ArenaAllocator = .init(context.gpa);
        defer arena_state.deinit();
        var own = context.*;
        own.arena = arena_state.allocator();
        own.out = report;
        own.err = report;
        const arguments = tutorial.test_arguments(&own, index) catch |failure| {
            const said = switch (failure) {
                error.OutOfMemory => report.writeAll("kreate: no memory to check it\n"),
                error.NoTests => report.print("kreate: '{s}' has no tests\n", .{
                    tutorial.lesson(index).path,
                }),
                else => report.print("kreate: can't list its tests: {t}\n", .{failure}),
            };
            said catch {};
            return false;
        };
        assert(arguments.len >= 2);
        return run_tests(&own, arguments) == .ok;
    }

    const ListError = compiler.story_walk.Error || error{NoTests};

    /// What `kreate test` takes for lesson `index`: its story, its tests and `--cover` if asked.
    fn test_arguments(
        tutorial: *const Tutorial,
        context: *const Context,
        index: u32,
    ) ListError![]const []const u8 {
        const arena = context.arena;
        const story_path = try tutorial.lesson_path(arena, index);
        const Source = compiler.story_walk.Source;
        const source: Source = try .open(context.io, context.cwd, story_path);
        defer source.close(context.io);
        const tests = try source.list_tests(context.io, arena);
        if (tests.len == 0) return error.NoTests;
        const folder = if (source.script == null)
            story_path
        else
            std.fs.path.dirname(story_path) orelse ".";
        const covers = tutorial.lesson(index).cover;
        const arguments = try arena.alloc([]const u8, 1 + tests.len + @intFromBool(covers));
        arguments[0] = story_path;
        for (arguments[1..][0..tests.len], tests) |*argument, listed| {
            argument.* = try join(arena, folder, listed.path);
        }
        if (covers) arguments[arguments.len - 1] = "--cover";
        return arguments;
    }
};

/// What a check of the whole tutorial found.
pub const Step = struct {
    /// The lessons solved since the check before, in order: `solved_from` up to but not
    /// including `solved_to`. None at the first check, nor when a lesson came undone.
    solved_from: u32,
    solved_to: u32,
    /// The first lesson that isn't solved; null once every lesson is.
    unsolved: ?u32,
    /// How many checks of the session have found `unsolved` not solved, this one included.
    failures: u32,
    /// Whether the lesson's hint goes with what it needs: from its second failure on.
    shows_hint: bool,
};

/// A writer's session with a tutorial: what it found the time before, and how often each
/// lesson failed, for its hint.
pub const Session = struct {
    tutorial: *const Tutorial,
    failures: [lessons_max]u32 = @splat(0),
    /// The lesson to do at the last check: `count()` once every lesson was solved; null before
    /// the first check.
    current: ?u32 = null,

    /// Checks the lessons in order up to the first that isn't solved, whose report it writes
    /// to `report`.
    // lint: allow recursion: `tutorial.check` is the Tutorial's, not this `check`.
    pub fn check(session: *Session, context: *const Context, report: *std.Io.Writer) Step {
        const tutorial = session.tutorial;
        const count = tutorial.count();
        var index: u32 = 0;
        while (index < count) : (index += 1) {
            // A solved lesson says nothing, so what it would say is kept apart until it fails.
            var said: std.Io.Writer.Allocating = .init(context.gpa);
            defer said.deinit();
            if (tutorial.check(context, index, &said.writer)) continue;
            report.writeAll(said.written()) catch {};
            break;
        }
        const unsolved: ?u32 = if (index < count) index else null;
        const before = session.current;
        session.current = index;
        const solved_from = before orelse index;
        var step: Step = .{
            .solved_from = @min(solved_from, index),
            .solved_to = index,
            .unsolved = unsolved,
            .failures = 0,
            .shows_hint = false,
        };
        if (unsolved) |at| {
            session.failures[at] += 1;
            step.failures = session.failures[at];
            step.shows_hint = step.failures >= 2;
        }
        assert(step.solved_from <= step.solved_to);
        return step;
    }
};

/// Whether every lesson is solved, lesson by lesson, into `solved`, which has room for them.
pub fn list_solved(tutorial: *const Tutorial, context: *const Context, solved: []bool) void {
    assert(solved.len >= tutorial.count());
    var discarding: std.Io.Writer.Discarding = .init(&.{});
    for (solved[0..tutorial.count()], 0..) |*one, index| {
        one.* = tutorial.check(context, @intCast(index), &discarding.writer);
    }
}

/// `path` under the tutorial's folder `root`: as it is for the folder where the command runs.
fn join(arena: std.mem.Allocator, root: []const u8, path: []const u8) ![]const u8 {
    assert(root.len > 0 and path.len > 0);
    if (std.mem.eql(u8, root, ".")) return path;
    return std.fs.path.join(arena, &.{ root, path });
}

/// A fault of the manifest, at its place: with the tutorial's folder before its path.
fn write_diagnostic(
    context: *const Context,
    root: []const u8,
    diagnostic: *const kreate_data.Diagnostic,
) void {
    const manifest_path = join(context.arena, root, diagnostic.path) catch diagnostic.path;
    context.err.print("{s}:{d}:{d}: {s}\n", .{
        manifest_path,
        diagnostic.line,
        diagnostic.column,
        diagnostic.message(),
    }) catch {};
}

fn no_memory(context: *const Context) ?Tutorial {
    context.err.writeAll("kreate: no memory for the tutorial\n") catch {};
    return null;
}
