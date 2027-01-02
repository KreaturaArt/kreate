//! `kreate fmt` on files on disk and on standard input (fmt.zig, spec §11.4.1). What the layout is,
//! format_test.zig of the compiler tests.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;

const crooked = "var  a=1\narea hall\ncue one\n|One.\nend cue\nend area\n";
const straight =
    \\var a = 1
    \\area hall
    \\    cue one
    \\        | One.
    \\    end cue
    \\end area
    \\
;
const broken = "var a =\nvar b=2\n";
const broken_error = ":2:1: expected an expression\n";

test "kreate fmt: a folder's files are formatted, and those that changed are named" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt", crooked);
    try folder.write("story/market/market.kreate", crooked);
    try folder.write("story/straight.krt", straight);
    try folder.write("story/cards.ziggy", "{ }\n");
    try folder.write("story/.hidden/old.krt", crooked);
    // What `kreate build` wrote is no script: it doesn't end in `.kreate`.
    try folder.write("story/story.kreate.bin", compiler.bundle_table.magic ++ "\x01");

    const would_change = "story/market/market.kreate\nstory/story.krt\n";
    try folder.expect_run(&.{ "fmt", "story", "--check" }, .failed, would_change, "");
    try testing.expectEqualStrings(crooked, try folder.read("story/story.krt"));

    try folder.expect_run(&.{ "fmt", "story" }, .ok, would_change, "");
    try testing.expectEqualStrings(straight, try folder.read("story/story.krt"));
    try testing.expectEqualStrings(straight, try folder.read("story/market/market.kreate"));
    try testing.expectEqualStrings(crooked, try folder.read("story/.hidden/old.krt"));
    try testing.expectEqualStrings("{ }\n", try folder.read("story/cards.ziggy"));

    try folder.expect_run(&.{ "fmt", "story" }, .ok, "", "");
    try folder.expect_run(&.{ "fmt", "--check" }, .ok, "", "");
}

test "kreate fmt: files are formatted alone, and one with an error stays as it is" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("a.krt", crooked);
    try folder.write("b.krt", broken);
    try folder.write("c.krt", crooked);
    try folder.write("d.krt", crooked);
    try folder.write("cards.ziggy", "{ }\n");
    const files = [_][]const u8{ "fmt", "c.krt", "b.krt", "a.krt", "cards.ziggy" };
    try folder.expect_run(&files, .failed, "a.krt\nc.krt\n", "b.krt" ++ broken_error);
    try testing.expectEqualStrings(broken, try folder.read("b.krt"));
    try testing.expectEqualStrings(straight, try folder.read("c.krt"));
    try testing.expectEqualStrings(crooked, try folder.read("d.krt"));
    // Without an argument, the current folder's.
    try folder.expect_run(&.{"fmt"}, .failed, "d.krt\n", "b.krt" ++ broken_error);

    const missing = "kreate: can't read 'e.krt': FileNotFound\n";
    try folder.expect_run(&.{ "fmt", "e.krt", "a.krt" }, .failed, "", missing);
}

test "kreate fmt: a file keeps its permissions, and one too long is left" {
    var folder: Folder = .init();
    defer folder.deinit();
    const io = testing.io;
    const dir = folder.temporary.dir;
    try folder.write("a.krt", crooked);
    if (std.Io.File.Permissions.has_executable_bit) {
        const file = try dir.openFile(io, "a.krt", .{ .mode = .read_write });
        defer file.close(io);
        try file.setPermissions(io, .executable_file);
    }
    const before = try dir.statFile(io, "a.krt", .{});
    try folder.expect_run(&.{ "fmt", "a.krt" }, .ok, "a.krt\n", "");
    const after = try dir.statFile(io, "a.krt", .{});
    try testing.expectEqual(before.permissions, after.permissions);

    const long = try folder.arena_state.allocator().alloc(u8, 1024 * 1024 + 1);
    @memset(long, ' ');
    try folder.write("long.krt", long);
    try folder.expect_run(&.{ "fmt", "long.krt" }, .failed, "", "kreate: 'long.krt' is longer " ++
        "than a file may be, 1048576 bytes\n");
}

/// Runs `kreate fmt --stdin` with `input`, and checks what it writes.
fn expect_input(
    input: []const u8,
    arguments: []const []const u8,
    status: cli.Status,
    out_expected: []const u8,
    err_expected: []const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var out: std.Io.Writer.Allocating = .init(arena_state.allocator());
    var err: std.Io.Writer.Allocating = .init(arena_state.allocator());
    var in: std.Io.Reader = .fixed(input);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena_state.allocator(),
        .gpa = testing.allocator,
        .cwd = std.Io.Dir.cwd(),
        .out = &out.writer,
        .err = &err.writer,
        .in = &in,
    };
    const status_found = cli.run(&context, arguments);
    try testing.expectEqualStrings(err_expected, err.written());
    try testing.expectEqualStrings(out_expected, out.written());
    try testing.expectEqual(status, status_found);
}

test "kreate fmt --stdin: standard input is formatted to standard output" {
    try expect_input(crooked, &.{ "fmt", "--stdin" }, .ok, straight, "");
    try expect_input(straight, &.{ "fmt", "--stdin" }, .ok, straight, "");
    try expect_input("", &.{ "fmt", "--stdin" }, .ok, "", "");
    try expect_input(broken, &.{ "fmt", "--stdin" }, .failed, "", "<stdin>" ++ broken_error);
    const check = [_][]const u8{ "fmt", "--check", "--stdin" };
    try expect_input(crooked, &check, .failed, "<stdin>\n", "");
    try expect_input(straight, &check, .ok, "", "");
    const usage = "usage: kreate fmt [FILES|DIR] [--check] [--stdin]\n";
    try expect_input("", &.{ "fmt", "--stdin", "a.krt" }, .usage, "", usage);
    try expect_input("", &.{ "fmt", "--verbose" }, .usage, "", usage);
}
