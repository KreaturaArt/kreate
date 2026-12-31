//! `kreate check` (check.zig): each sample checks clean and lists its information, as its
//! golden `.notes` says; a broken story lists its diagnostics and fails.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");

var out_buffer: [64 * 1024]u8 = undefined;
var err_buffer: [64 * 1024]u8 = undefined;
var golden_buffer: [64 * 1024]u8 = undefined;

const Ran = struct { status: cli.Status, out: []const u8, err: []const u8 };

fn run_check(arena: std.mem.Allocator, cwd: std.Io.Dir, arguments: []const []const u8) Ran {
    var out: std.Io.Writer = .fixed(&out_buffer);
    var err: std.Io.Writer = .fixed(&err_buffer);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = cwd,
        .out = &out,
        .err = &err,
    };
    const status = cli.run(&context, arguments);
    return .{ .status = status, .out = out.buffered(), .err = err.buffered() };
}

test "kreate check: each sample checks clean, with its information list" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var goldens = try std.Io.Dir.cwd().openDir(io, "test/stories", .{});
    defer goldens.close(io);
    for (compiler.sample_testing.sample_stories) |sample| {
        const path, const stem = sample;
        const ran = run_check(arena_state.allocator(), samples, &.{ "check", "--notes", path });
        try testing.expectEqual(cli.Status.ok, ran.status);
        try testing.expectEqualStrings("", ran.err);
        var name_buffer: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "{s}.notes", .{stem});
        const golden = try goldens.readFile(io, name, &golden_buffer);
        try testing.expectEqualStrings(golden, ran.out);
    }
}

test "kreate check: a line sums the information list up, and nothing an empty one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "cabin", "1 actor that no 'on' line names; 1 area where a run can run out; " ++
            "8 externs for the host to bind (--notes lists them)\n" },
        .{ "03_lighthouse_night", "" },
    };
    for (cases) |case| {
        const path, const expected = case;
        const ran = run_check(arena, samples, &.{ "check", path });
        try testing.expectEqual(cli.Status.ok, ran.status);
        try testing.expectEqualStrings("", ran.err);
        try testing.expectEqualStrings(expected, ran.out);
    }
    const lines = [_][]const []const u8{ &.{ "a", "b" }, &.{"--note"}, &.{""} };
    for (lines) |arguments| {
        const given = try std.mem.concat(arena, []const u8, &.{ &.{"check"}, arguments });
        const ran = run_check(arena, samples, given);
        try testing.expectEqual(cli.Status.usage, ran.status);
        try testing.expectEqualStrings("usage: kreate check [DIR] [--notes]\n", ran.err);
    }
}

test "kreate check: a broken story lists its diagnostics and fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    try temporary.dir.createDir(io, "broken", .default_dir);
    try temporary.dir.writeFile(io, .{
        .sub_path = "broken/story.krt",
        .data = "area a\ncue c\n    go nowhere\nend cue\nend area\n",
    });
    const ran = run_check(arena_state.allocator(), temporary.dir, &.{ "check", "broken" });
    try testing.expectEqual(cli.Status.failed, ran.status);
    try testing.expectEqualStrings("story.krt:3:8: 'nowhere' is not declared\n", ran.err);
    try testing.expectEqualStrings("", ran.out);

    const missing = run_check(arena_state.allocator(), temporary.dir, &.{ "check", "nothing" });
    try testing.expectEqual(cli.Status.failed, missing.status);
    try testing.expectEqualStrings("kreate: no story at 'nothing'\n", missing.err);
    try temporary.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "" });
    const other = run_check(arena_state.allocator(), temporary.dir, &.{ "check", "notes.txt" });
    try testing.expectEqualStrings(
        "kreate: 'notes.txt' is no story: a folder with story.krt, or a .krt file\n",
        other.err,
    );
}
