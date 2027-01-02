//! `kreate test [DIR] [FILES] [--cover]` (spec §11.2, §11.4.1): links the story, then runs each
//! story test on a fresh story, every `tests/*.krtest` of the story folder when no file is given.
//! Each failure is written with its file and line; a test that doesn't read or check clean
//! doesn't run. `--cover` then names what no test reached (test_cover.zig). The status is
//! `failed` if any test failed or left something out.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const story_module = @import("story.zig");
const Status = @import("root.zig").Status;
const Shelf = @import("pack_shelf.zig").Shelf;
const test_bench = @import("test_bench.zig");
const krtest_read = kreate.krtest_read;

const Bench = test_bench.Bench;
const extension = test_bench.extension;

/// The most test files one command runs.
pub const files_max = 1024;

/// The tests of a story, and what the command runs with.
const Running = struct {
    context: *const Context,
    /// The story's folder, or its one file.
    story_path: []const u8,
    bench: Bench,
};

pub fn run_tests(context: *const Context, arguments: []const []const u8) Status {
    var story_path: ?[]const u8 = null;
    var files: [files_max][]const u8 = undefined;
    var files_count: u32 = 0;
    var covers = false;
    for (arguments) |argument| {
        if (std.mem.eql(u8, argument, "--cover")) {
            if (covers) return usage(context);
            covers = true;
        } else if (std.mem.endsWith(u8, argument, extension)) {
            if (files_count == files.len) return usage(context);
            files[files_count] = argument;
            files_count += 1;
        } else {
            if (story_path != null) return usage(context);
            story_path = argument;
        }
    }
    const path = story_path orelse ".";
    const linking = story_module.read_and_link(context, path) orelse return .failed;
    if (files_count == 0) {
        files_count = story_tests(context, path, &files) orelse return .failed;
    }
    var running: Running = .{
        .context = context,
        .story_path = path,
        .bench = make_bench(context, path, &linking, covers) catch {
            context.err.print("kreate: no memory to run the tests of '{s}'\n", .{path}) catch {};
            return .failed;
        },
    };
    var failed: u32 = 0;
    for (files[0..files_count]) |file| {
        if (!run_file(&running, file)) failed += 1;
    }
    assert(failed <= files_count);
    if (failed == 0) {
        context.out.print("kreate: {d} {s} passed\n", .{
            files_count,
            if (files_count == 1) "test" else "tests",
        }) catch {};
    } else {
        context.out.print("kreate: {d} of {d} tests failed\n", .{ failed, files_count }) catch {};
    }
    const cover = running.bench.cover orelse return if (failed == 0) .ok else .failed;
    const covered = cover.report(context.out) catch false;
    return if (failed == 0 and covered) .ok else .failed;
}

fn usage(context: *const Context) Status {
    context.err.print("usage: kreate test [DIR] [FILES] [--cover]: at most {d} files\n", .{
        files_max,
    }) catch {};
    return .usage;
}

/// The paths of `tests/*.krtest` in the story folder `path`, sorted, into `files`; null
/// when they can't be listed. A one-file story has no folder of tests: it names its tests.
fn story_tests(context: *const Context, path: []const u8, files: *[files_max][]const u8) ?u32 {
    const io = context.io;
    const tests_path = std.fs.path.join(context.arena, &.{ path, "tests" }) catch
        return no_memory(context);
    var folder = context.cwd.openDir(io, tests_path, .{ .iterate = true }) catch {
        context.err.print("kreate: no tests in '{s}'\n", .{tests_path}) catch {};
        return null;
    };
    defer folder.close(io);
    var count: u32 = 0;
    var iterator = folder.iterate();
    while (iterator.next(io) catch null) |child| {
        if (child.kind == .directory) continue;
        if (!std.mem.endsWith(u8, child.name, extension)) continue;
        if (count == files.len) {
            context.err.print("kreate: '{s}' holds more than {d} tests\n", .{
                tests_path,
                files_max,
            }) catch {};
            return null;
        }
        files[count] = std.fs.path.join(context.arena, &.{ tests_path, child.name }) catch
            return no_memory(context);
        count += 1;
    }
    std.mem.sort([]const u8, files[0..count], {}, less_than);
    return count;
}

fn less_than(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.lessThan(u8, left, right);
}

fn no_memory(context: *const Context) ?u32 {
    context.err.writeAll("kreate: no memory to list the tests\n") catch {};
    return null;
}

fn make_bench(
    context: *const Context,
    story_path: []const u8,
    linking: *const kreate.Linking,
    covers: bool,
) error{OutOfMemory}!Bench {
    const shelf = try context.arena.create(Shelf);
    shelf.* = try .init(context, story_path, linking);
    return .init(context.arena, linking, shelf, covers);
}

/// Runs the test at `path`; whether it passed.
fn run_file(running: *Running, path: []const u8) bool {
    const context = running.context;
    const source = context.open_text(path) orelse context.cwd.readFileAlloc(
        context.io,
        path,
        context.arena,
        .limited(krtest_read.source_bytes_max),
    ) catch |failure| {
        context.err.print("kreate: can't read '{s}': {t}\n", .{ path, failure }) catch {};
        return false;
    };
    const folder: kreate.krtest_run.Folder =
        .of(context.io, context.cwd, running.story_path, context.arena);
    const test_file: kreate.File = .{ .path = path, .bytes = source };
    return running.bench.run_test(test_file, folder, context.out) catch |failure| {
        context.err.print("kreate: can't make the story for '{s}': {t}\n", .{
            path,
            failure,
        }) catch {};
        return false;
    };
}
