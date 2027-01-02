//! `kreate learn --init` (learn_init.zig): the files it writes are the embedded ones, a second
//! one is refused, and the tutorial it wrote starts at its first lesson.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;
const learn_init = @import("learn_init.zig");
const tutorial_module = @import("tutorial.zig");

test "--init writes the embedded tutorial into a new folder, and never over one" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var folder: Folder = .init();
    defer folder.deinit();
    const next =
        \\kreate: wrote the tutorial kreatelings into 'kreatelings'. To begin:
        \\
        \\    cd kreatelings
        \\    kreate learn
        \\
    ;
    try folder.expect_run(&.{ "learn", "--init" }, .ok, next, "");
    var count: u32 = 0;
    for (learn_init.files) |file| {
        const path = try std.fs.path.join(folder.arena_state.allocator(), &.{
            "kreatelings",
            file.path,
        });
        try testing.expectEqualStrings(file.bytes, try folder.read(path));
        count += 1;
    }
    try testing.expectEqual(count, try count_files(&folder, "kreatelings"));
    try testing.expect(count > 3);

    try folder.expect_run(&.{ "learn", "--init" }, .failed, "",
        \\kreate: 'kreatelings' is there already: --init writes a new folder only
        \\
    );
    try folder.expect_run(&.{ "learn", "--init", "--list" }, .usage, "", "usage: kreate learn " ++
        "[DIR] [--list], or kreate learn --init [DIR]\n");
    _ = try folder.run(&.{ "learn", "--init", "mine/tutorial" });
    _ = try folder.read("mine/tutorial/lessons.ziggy");
}

test "the tutorial that --init wrote starts at its first lesson" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var folder: Folder = .init();
    defer folder.deinit();
    _ = try folder.run(&.{ "learn", "--init", "tutorial" });
    const listed = try folder.run(&.{ "learn", "tutorial", "--list" });
    try testing.expect(std.mem.startsWith(u8, listed, "01  to do   First light\n"));

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    const arena = folder.arena_state.allocator();
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = folder.temporary.dir,
        .out = &out.writer,
        .err = &out.writer,
    };
    const tutorial = tutorial_module.Tutorial.open(&context, "tutorial").?;
    var session: tutorial_module.Session = .{ .tutorial = &tutorial };
    const step = session.check(&context, &out.writer);
    try testing.expectEqual(0, step.unsolved.?);
    try testing.expect(!step.shows_hint);
}

test "a tour writes into an empty folder, into kreatelings in another, and keeps a tutorial" {
    if (!learn_init.has_tutorial) return error.SkipZigTest;
    var folder: Folder = .init();
    defer folder.deinit();
    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    const context: cli.Context = .{
        .io = testing.io,
        .arena = folder.arena_state.allocator(),
        .gpa = testing.allocator,
        .cwd = folder.temporary.dir,
        .out = &err.writer,
        .err = &err.writer,
    };
    const cwd = folder.temporary.dir;
    try cwd.createDirPath(testing.io, "empty");
    try testing.expectEqualStrings("empty", learn_init.init_in(&context, "empty").?);
    try testing.expectEqual(learn_init.files.len, try count_files(&folder, "empty"));
    // Chosen again, it is the tutorial already.
    try testing.expectEqualStrings("empty", learn_init.init_in(&context, "empty").?);
    try testing.expectEqual(learn_init.files.len, try count_files(&folder, "empty"));

    try folder.write("Documents/notes.txt", "mine");
    const inside = learn_init.init_in(&context, "Documents").?;
    const expected = try std.fs.path.join(context.arena, &.{ "Documents", "kreatelings" });
    try testing.expectEqualStrings(expected, inside);
    _ = try folder.read("Documents/kreatelings/lessons.ziggy");
    try testing.expectEqualStrings("mine", try folder.read("Documents/notes.txt"));
    try testing.expectEqual(null, learn_init.init_in(&context, "Documents"));
    const refused = try std.fmt.allocPrint(context.arena, "kreate: '{s}' is there already: " ++
        "choose an empty folder\n", .{expected});
    try testing.expectEqualStrings(refused, err.written());
    try testing.expectEqual(learn_init.files.len + 1, try count_files(&folder, "Documents"));
}

/// How many files the folder at `path` holds, in it and below.
fn count_files(folder: *Folder, path: []const u8) !u32 {
    var root = try folder.temporary.dir.openDir(testing.io, path, .{ .iterate = true });
    defer root.close(testing.io);
    var walker = try root.walk(testing.allocator);
    defer walker.deinit();
    var count: u32 = 0;
    while (try walker.next(testing.io)) |entry| {
        if (entry.kind == .file) count += 1;
    }
    return count;
}
