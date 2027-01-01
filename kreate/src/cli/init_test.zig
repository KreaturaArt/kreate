//! `kreate init` (init.zig): on a real folder, both schemas, one that is there already, and
//! folders it can't write to. The pre-commit hook has tests of its own (init_hook_test.zig).

const std = @import("std");
const testing = std.testing;
const story_templates = @import("compiler").story_templates;
const cli = @import("root.zig");
const init_hook_test = @import("init_hook_test.zig");

var out_buffer: [4 * 1024]u8 = undefined;
var err_buffer: [4 * 1024]u8 = undefined;

fn expect_run(
    arena: std.mem.Allocator,
    cwd: std.Io.Dir,
    arguments: []const []const u8,
    status: cli.Status,
    out_expected: []const u8,
    err_expected: []const u8,
) !void {
    var out: std.Io.Writer = .fixed(&out_buffer);
    var err: std.Io.Writer = .fixed(&err_buffer);
    const environ_map = try init_hook_test.environment(arena);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = cwd,
        .out = &out,
        .err = &err,
        .environ_map = &environ_map,
    };
    try testing.expectEqual(status, cli.run(&context, arguments));
    // What git says without a repository is git's to word.
    const hook_line = "no pre-commit hook: ";
    const end = std.mem.indexOf(u8, out.buffered(), hook_line) orelse out.buffered().len;
    try testing.expectEqualStrings(out_expected, out.buffered()[0..end]);
    try testing.expectEqualStrings(err_expected, err.buffered());
}

test "kreate init: writes the tool files' schemas, and overwrites none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.createDir(io, "story", .default_dir);
    try cwd.writeFile(io, .{
        .sub_path = "story/story.krt",
        .data = "area a\n    cue c again\n        | Hi.\n    end cue\nend area\n",
    });
    const wrote = "wrote story.ziggy-schema\nwrote cast.ziggy-schema\n" ++
        "wrote snippets.ziggy-schema\n";
    try expect_run(arena, cwd, &.{ "init", "story" }, .ok, wrote, "");
    var buffer: [4 * 1024]u8 = undefined;
    for (story_templates.all) |template| {
        const path = try std.fmt.allocPrint(arena, "story/{s}-schema", .{template.path});
        try testing.expectEqualStrings(template.schema, try cwd.readFile(io, path, &buffer));
    }
    // The schemas without their documents change nothing for the story.
    try expect_run(arena, cwd, &.{ "check", "story" }, .ok, "", "");

    // The game's own schema stays.
    try cwd.writeFile(io, .{ .sub_path = "story/cast.ziggy-schema", .data = "$ = any\n" });
    try cwd.deleteFile(io, "story/story.ziggy-schema");
    const kept = "wrote story.ziggy-schema\nkept cast.ziggy-schema: it is there already\n" ++
        "kept snippets.ziggy-schema: it is there already\n";
    try expect_run(arena, cwd, &.{ "init", "story" }, .ok, kept, "");
    const cast = try cwd.readFile(io, "story/cast.ziggy-schema", &buffer);
    try testing.expectEqualStrings("$ = any\n", cast);
}

test "kreate init: a missing folder, a file, and a command line it doesn't take" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    try cwd.writeFile(testing.io, .{ .sub_path = "ferry.krt", .data = "" });
    const missing = "kreate: no folder 'nothing'\n";
    try expect_run(arena, cwd, &.{ "init", "nothing" }, .failed, "", missing);
    const file = "kreate: 'ferry.krt' is no folder\n";
    try expect_run(arena, cwd, &.{ "init", "ferry.krt" }, .failed, "", file);
    const usage = "usage: kreate init DIR\n";
    try expect_run(arena, cwd, &.{"init"}, .usage, "", usage);
    try expect_run(arena, cwd, &.{ "init", "a", "b" }, .usage, "", usage);
}
