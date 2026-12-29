//! `kreate build` (build.zig): each sample's linked story loads, and is the image
//! `kreate.link` gives; without `-o` it stands beside the story, named after it.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const cli = @import("root.zig");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
var err_buffer: [16 * 1024]u8 = undefined;

fn run_build(arena: std.mem.Allocator, cwd: std.Io.Dir, arguments: []const []const u8) !void {
    var out_buffer: [256]u8 = undefined;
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
    try testing.expectEqual(cli.Status.ok, cli.run(&context, arguments));
    try testing.expectEqualStrings("", err.buffered());
}

/// The image `kreate.link` gives for the story at `path` under `samples`.
fn linked_bytes(arena: std.mem.Allocator, samples: std.Io.Dir, path: []const u8) ![]const u8 {
    const files = try compiler.story_walk.walk(testing.io, arena, samples, path);
    var needed = kreate.link_memory_bytes_before_link(files);
    var memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    _ = kreate.link(files, memory, &needed) catch {
        memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    };
    const linking = try kreate.link(files, memory, &needed);
    const linked = linking.linked orelse return error.TestUnexpectedResult;
    const bytes = try arena.alloc(u8, @intCast(compiler.linked_image.image_bytes(linked)));
    var writer: std.Io.Writer = .fixed(bytes);
    try compiler.linked_image.write(linked, &writer);
    return bytes;
}

test "kreate build: each sample's linked story loads, and is kreate.link's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const output_folder = try temporary.dir.realPathFileAlloc(io, ".", arena);
    for (compiler.sample_testing.sample_stories) |sample| {
        const path, const stem = sample;
        const output = try std.fmt.allocPrint(arena, "{s}/{s}.kreate", .{ output_folder, stem });
        try run_build(arena, samples, &.{ "build", path, "-o", output, "--strict" });
        const written = try temporary.dir.readFileAlloc(
            io,
            try std.fmt.allocPrint(arena, "{s}.kreate", .{stem}),
            arena,
            .unlimited,
        );
        try testing.expectEqualSlices(u8, try linked_bytes(arena, samples, path), written);
        const memory_bytes = try compiler.linked_image.load_memory_bytes(written);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(memory_bytes));
        _ = try compiler.linked_image.load(written, memory);
    }
}

test "kreate build: without -o, the story's file stands beside it, named after it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const story = "area a\ncue c\n    | Hello.\nend cue\nend area\n";
    try temporary.dir.createDir(io, "tale", .default_dir);
    try temporary.dir.writeFile(io, .{ .sub_path = "tale/story.krt", .data = story });
    try temporary.dir.writeFile(io, .{ .sub_path = "short.krt", .data = story });
    try run_build(arena, temporary.dir, &.{ "build", "tale" });
    try run_build(arena, temporary.dir, &.{ "build", "short.krt" });
    _ = try temporary.dir.statFile(io, "tale.kreate", .{});
    _ = try temporary.dir.statFile(io, "short.kreate", .{});
}

test "kreate build --strict refuses an event area no data names, and writes nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    const script =
        \\area ferry @event
        \\cue c
        \\    do ? Cross
        \\        | Over.
        \\end cue
        \\end area
        \\area lost @event
        \\cue c
        \\    do ? Wander
        \\        | On.
        \\end cue
        \\end area
        \\
    ;
    try folder.createDir(io, "tale", .default_dir);
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = script });
    try folder.writeFile(io, .{ .sub_path = "tale/town.ziggy", .data = "{ \"ferry\": 1 }\n" });
    try folder.writeFile(io, .{
        .sub_path = "tale/town.ziggy-schema",
        .data = "/// kreate: area\n$ = {:}int\n",
    });
    var out_buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&out_buffer);
    var err: std.Io.Writer = .fixed(&err_buffer);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = folder,
        .out = &out,
        .err = &err,
    };
    try testing.expectEqual(.failed, cli.run(&context, &.{ "build", "tale", "--strict" }));
    try testing.expectEqualStrings(
        "story.krt:7:6: a strict build refuses the event area lost: " ++
            "no 'kreate: area' field or key names it\n",
        err.buffered(),
    );
    try testing.expectError(error.FileNotFound, folder.statFile(io, "tale.kreate", .{}));
    try run_build(arena, folder, &.{ "build", "tale" });
    _ = try folder.statFile(io, "tale.kreate", .{});
}

test "§10.2.6: kreate build --strict refuses a text the lock file doesn't have" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    const script = "# title: T\narea a\n    cue c\n        | A gull.\n        do ? Go\n" ++
        "    end cue\nend area\n";
    const cards = "{\n    \"moth\": .{ .name = \"Moth\" },\n" ++
        "    \"hare\": .{ .name = \"Hare\" },\n}\n";
    const schema = "$ = {:}Card\n\nstruct Card {\n    /// kreate: text\n    name: bytes,\n}\n";
    try folder.createDir(io, "tale", .default_dir);
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = script });
    try folder.writeFile(io, .{ .sub_path = "tale/cards.ziggy", .data = cards });
    try folder.writeFile(io, .{ .sub_path = "tale/cards.ziggy-schema", .data = schema });
    // Without a lock file the story isn't translated yet.
    const strict = [_][]const u8{ "build", "tale", "--strict" };
    try run_build(arena, folder, &strict);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = folder,
        .out = &out.writer,
        .err = &err.writer,
    };
    try testing.expectEqual(.ok, cli.run(&context, &.{ "lines", "tale" }));
    try run_build(arena, folder, &strict);

    const edited = try std.mem.replaceOwned(u8, arena, script, "A gull", "A heron");
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = edited });
    const renamed = try std.mem.replaceOwned(u8, arena, cards, "\"Hare\"", "\"Rabbit\"");
    try folder.writeFile(io, .{ .sub_path = "tale/cards.ziggy", .data = renamed });
    try testing.expectEqual(.failed, cli.run(&context, &strict));
    try testing.expectEqualStrings(
        \\story.krt:4:9: a strict build refuses a text without a line ID: run 'kreate lines'
        \\cards.ziggy:3:24: a strict build refuses a text without a line ID: run 'kreate lines'
        \\
    , err.written());
    // A dev build takes it, and so does a strict one after the next run.
    try run_build(arena, folder, &.{ "build", "tale" });
    try testing.expectEqual(.ok, cli.run(&context, &.{ "lines", "tale" }));
    try run_build(arena, folder, &strict);
}
