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
const Cover = @import("test_cover.zig").Cover;
const krtest_read = kreate.krtest_read;
const krtest_check = kreate.krtest_check;
const krtest_run = kreate.krtest_run;

const Story = kreate.Story;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const extension = ".krtest";

/// The most test files one command runs.
pub const files_max = 1024;

/// What every test of a story runs on: made once, the story made fresh for each test.
const Bench = struct {
    context: *const Context,
    /// The story's folder, or its one file.
    story_path: []const u8,
    linking: *const kreate.Linking,
    fields: []const @import("compiler").story_event_data.Field,
    story: *Story,
    story_memory: []align(kreate.alignment_max) u8,
    script: *krtest_read.Script,
    transcript: *krtest_run.Transcript,
    saved: []u8,
    shelf: *Shelf,
    /// What the tests reach, if `--cover` asks for it.
    cover: ?*Cover,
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
    var bench = make_bench(context, path, &linking, covers) orelse {
        context.err.print("kreate: no memory to run the tests of '{s}'\n", .{path}) catch {};
        return .failed;
    };
    var failed: u32 = 0;
    for (files[0..files_count]) |file| {
        if (!run_file(&bench, file)) failed += 1;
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
    const cover = bench.cover orelse return if (failed == 0) .ok else .failed;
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
) ?Bench {
    const arena = context.arena;
    const linked = linking.linked.?;
    const story_bytes: usize = @intCast(Story.memory_bytes(linked));
    var bench: Bench = .{
        .context = context,
        .story_path = story_path,
        .linking = linking,
        .fields = krtest_check.fields_of(arena, linking) catch return null,
        .story = arena.create(Story) catch return null,
        .story_memory = arena.alignedAlloc(u8, alignment, story_bytes) catch return null,
        .script = arena.create(krtest_read.Script) catch return null,
        .transcript = arena.create(krtest_run.Transcript) catch return null,
        // A save holds less than the story's memory.
        .saved = arena.alloc(u8, story_bytes) catch return null,
        .shelf = arena.create(Shelf) catch return null,
        .cover = null,
    };
    bench.shelf.* = Shelf.init(context, story_path, linking) catch return null;
    if (covers) {
        const cover = arena.create(Cover) catch return null;
        cover.* = Cover.init(arena, linked) catch return null;
        bench.cover = cover;
    }
    assert(bench.story_memory.len == story_bytes);
    return bench;
}

/// Reads, checks and runs the test at `path`; whether it passed.
fn run_file(bench: *Bench, path: []const u8) bool {
    const context = bench.context;
    const source = context.cwd.readFileAlloc(
        context.io,
        path,
        context.arena,
        .limited(krtest_read.source_bytes_max),
    ) catch |failure| {
        context.err.print("kreate: can't read '{s}': {t}\n", .{ path, failure }) catch {};
        return false;
    };
    const script = bench.script;
    krtest_read.read(script, source);
    for (script.failures()) |failure| {
        context.out.print("{s}:{d}:{d}: {s}\n", .{
            path,
            failure.line,
            failure.column,
            failure.message,
        }) catch {};
    }
    if (script.failures().len > 0) return false;
    const linked = bench.linking.linked.?;
    var runner: krtest_run.Runner = .{
        .story = bench.story,
        .path = path,
        .writer = context.out,
        .transcript = bench.transcript,
        .saved = bench.saved,
        .folder = .of(context.io, context.cwd, bench.story_path, context.arena),
        .packs = bench.shelf.source(),
    };
    bench.story.* = Story.init(linked, bench.story_memory, runner.host()) catch |failure| {
        context.err.print("kreate: can't make the story for '{s}': {t}\n", .{
            path,
            failure,
        }) catch {};
        return false;
    };
    if (bench.cover) |cover| cover.watch(bench.story);
    var checking: krtest_check.Checking = .{
        .story = bench.story,
        .fields = bench.fields,
        .path = path,
        .writer = context.out,
    };
    if (krtest_check.check(&checking, script) > 0) return false;
    return krtest_run.run(&runner, script) == 0;
}
