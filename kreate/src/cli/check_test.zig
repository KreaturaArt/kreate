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

fn run_check(arena: std.mem.Allocator, cwd: std.Io.Dir, path: []const u8) Ran {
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
    const status = cli.run(&context, &.{ "check", path });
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
        const ran = run_check(arena_state.allocator(), samples, path);
        try testing.expectEqual(cli.Status.ok, ran.status);
        try testing.expectEqualStrings("", ran.err);
        var name_buffer: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "{s}.notes", .{stem});
        const golden = try goldens.readFile(io, name, &golden_buffer);
        try testing.expectEqualStrings(golden, ran.out);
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
    const ran = run_check(arena_state.allocator(), temporary.dir, "broken");
    try testing.expectEqual(cli.Status.failed, ran.status);
    try testing.expectEqualStrings("story.krt:3:8: 'nowhere' is not declared\n", ran.err);
    try testing.expectEqualStrings("", ran.out);

    const missing = run_check(arena_state.allocator(), temporary.dir, "nothing");
    try testing.expectEqual(cli.Status.failed, missing.status);
    try testing.expectEqualStrings("kreate: no story at 'nothing'\n", missing.err);
    try temporary.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "" });
    const other = run_check(arena_state.allocator(), temporary.dir, "notes.txt");
    try testing.expectEqualStrings(
        "kreate: 'notes.txt' is no story: a folder with story.krt, or a .krt file\n",
        other.err,
    );
}
