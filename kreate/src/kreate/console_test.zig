//! The console (console.zig, spec §11.4.3): whole sessions on two samples, commands in and
//! text out, and any line at all.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const console_module = @import("console.zig");
const kreate_testing = @import("testing.zig");
const krtest_check = @import("krtest_check.zig");
const krtest_read = @import("krtest_read.zig");
const krtest_run = @import("krtest_run.zig");
const story_module = @import("story.zig");

const Console = console_module.Console;
const Story = story_module.Story;
const Path = compiler.story_state_keys.Path;

/// A console on a fresh story of the sample at `path`, writing to `out`.
fn console_of(
    arena: std.mem.Allocator,
    samples: std.Io.Dir,
    path: []const u8,
    out: *std.Io.Writer,
) !*Console {
    const entries = try compiler.story_walk.walk(testing.io, arena, samples, path);
    const linking = try kreate_testing.linking_of(arena, entries);
    const linked = linking.linked.?;
    const console = try arena.create(Console);
    const story = try arena.create(Story);
    console.init(.{
        .story = story,
        .fields = try krtest_check.fields_of(arena, &linking),
        .folder = .of(testing.io, samples, path, arena),
        .saved = try arena.alloc(u8, @intCast(Story.memory_bytes(linked))),
        .linking = linking,
        .out = out,
    });
    const memory_bytes: usize = @intCast(Story.memory_bytes(linked));
    const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
    const memory = try arena.alignedAlloc(u8, alignment, memory_bytes);
    story.* = try .init(linked, memory, console.runner.host());
    console.attach();
    return console;
}

/// Plays the `> ` lines of the golden session `name` on the sample at `path`: what comes is
/// the session itself.
fn expect_session(path: []const u8, name: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    const golden = try std.Io.Dir.cwd().readFileAlloc(io, name, arena, .limited(1024 * 1024));
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var text: std.Io.Writer.Allocating = .init(arena);
    const console = try console_of(arena, samples, path, &text.writer);
    var lines = std.mem.splitScalar(u8, golden, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "> ")) continue;
        try text.writer.print("{s}\n", .{line});
        _ = try console.run_line(line[2..]);
    }
    try testing.expectEqualStrings(golden, text.written());
}

test "a session of every command on samples/cabin, and what each did" {
    try expect_session("cabin", "test/consoles/cabin.txt");
}

test "a session on samples/story, with a mistake of each kind" {
    try expect_session("story", "test/consoles/story.txt");
}

test "a session that replaces data on samples/stair" {
    try expect_session("stair", "test/consoles/stair.txt");
}

test "a blank line and a comment do nothing, and a line past the limit is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    var text: std.Io.Writer.Allocating = .init(arena);
    const console = try console_of(arena, samples, "cabin", &text.writer);
    for ([_][]const u8{ "", "  \t\r", "// seed 1" }) |line| {
        try testing.expectEqual(.nothing, try console.run_line(line));
    }
    try testing.expectEqualStrings("", text.written());
    const long: [4097]u8 = @splat('x');
    try testing.expectEqual(.refused, try console.run_line(&long));
    try testing.expectEqualStrings(
        "column 1: a command is at most 4096 bytes long\n",
        text.written(),
    );
}

test "a function's fixed result lasts, and is replaced without taking more room" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    var text: std.Io.Writer.Allocating = .init(arena);
    const console = try console_of(arena, samples, "cabin", &text.writer);
    // More often than a story test may fix results.
    for (0..krtest_run.fixes_max + 1) |_| {
        try testing.expectEqual(.acted, try console.run_line("set deck_count(.hare) = 4"));
        try testing.expectEqual(.acted, try console.run_line("set deck_count = 7"));
    }
    try testing.expectEqual(2, console.runner.fixes_count);
}

/// The lines one fuzz input types.
const fuzz_lines_max = 32;

const Fuzzing = struct { console: *Console, twin: *Story, saved: []u8 };

/// Any line is run or refused, and after it the story saves, and loads to the same state.
fn type_any(fuzzing: *const Fuzzing, smith: *testing.Smith) anyerror!void {
    const console = fuzzing.console;
    const story = console.runner.story;
    var line_buffer: [512]u8 = undefined;
    for (0..fuzz_lines_max) |_| {
        // One number a line: an input of any bytes is as good a session as another.
        var random: std.Random.DefaultPrng = .init(smith.value(u64));
        const line = any_line(story, random.random(), &line_buffer);
        _ = try console.run_line(line);
        const bytes: usize = @intCast(try story.save_bytes());
        var writer: std.Io.Writer = .fixed(fuzzing.saved[0..bytes]);
        try story.save_state(&writer);
        var dropped: [4]Story.Dropped = undefined;
        const loaded = try fuzzing.twin.load_state(fuzzing.saved[0..bytes], &dropped);
        try testing.expectEqual(0, loaded.dropped_count);
        try testing.expectEqual(try story.state_hash(), try fuzzing.twin.state_hash());
        // The discarded text holds nothing the console reads.
        _ = console.out.consumeAll();
    }
}

/// A console and a story test's runner, each with its story.
const Saving = struct {
    console: *Console,
    memory: []align(story_module.alignment_max) u8,
    fields: []const compiler.story_event_data.Field,
    path: []const u8,
    samples: std.Io.Dir,
    /// What `data` reads, given back after each session.
    data: *std.heap.ArenaAllocator,
    runner: *krtest_run.Runner,
    runner_memory: []align(story_module.alignment_max) u8,
    script: *krtest_read.Script,
};

/// The test saved from any session passes, or the console says why there is none.
fn save_any(saving: *const Saving, smith: *testing.Smith) anyerror!void {
    const console = saving.console;
    const story = console.runner.story;
    const linked = story.linked;
    _ = saving.data.reset(.retain_capacity);
    const folder: krtest_run.Folder =
        .of(testing.io, saving.samples, saving.path, saving.data.allocator());
    console.init(.{
        .story = story,
        .fields = saving.fields,
        .folder = folder,
        .saved = console.runner.saved,
        .out = console.out,
    });
    story.* = try .init(linked, saving.memory, console.runner.host());
    console.attach();
    var random: std.Random.DefaultPrng = .init(smith.value(u64));
    var line_buffer: [512]u8 = undefined;
    for (0..fuzz_lines_max) |_| {
        _ = try console.run_line(any_line(story, random.random(), &line_buffer));
        _ = console.out.consumeAll();
    }
    const session = console.session_text() catch |failure| switch (failure) {
        error.Empty, error.Spoiled => return,
        error.OutOfMemory, error.Unsettled => return failure,
    };
    krtest_read.read(saving.script, session);
    try testing.expectEqual(0, saving.script.failures().len);
    const runner = saving.runner;
    runner.fixes_count = 0;
    runner.saved_count = null;
    runner.failures = 0;
    runner.folder = folder;
    runner.story.* = try .init(linked, saving.runner_memory, runner.host());
    var checking: krtest_check.Checking = .{
        .story = runner.story,
        .fields = saving.fields,
        .path = "saved",
        .writer = runner.writer,
    };
    const problems = krtest_check.check(&checking, saving.script);
    const failures = krtest_run.run(runner, saving.script);
    if (problems + failures > 0) {
        std.debug.print("{s}\n{s}", .{ session, runner.writer.buffered() });
        return error.TestUnexpectedResult;
    }
    try testing.expectEqual(try story.state_hash(), try runner.story.state_hash());
}

/// A command with paths of the story's in it, one in eight with a byte changed: `@` is any
/// path, `A` an area's, `I` an item's name and `V` a variable's path.
fn any_line(story: *const Story, random: std.Random, buffer: []u8) []const u8 {
    // zig fmt: off
    const forms = [_][]const u8{
        "start A", "start A", "start A(@ = 2)", "start @", "send talk(@)", "send near(@)",
        "send enter(@)", "send use(@, .I)", "send @(.I)", "send happen(.I)", "set V = 3",
        "set V = -1.5", "set V = .I", "set V = \"a \\\"b\"", "set V = true", "set @ = 0",
        "set @(.I) = 2", "seen @", "pick 1", "pick 2", "pick 1", "pick 3", "pick 1", "pick 2",
        "resume", "resume", "save", "load", "seed 9", "level @", "level", "expect ended",
        "data @ \"tests/daily_relics.ziggy\"",
    };
    // zig fmt: on
    const form = forms[random.uintLessThan(usize, forms.len)];
    var writer: std.Io.Writer = .fixed(buffer);
    for (form) |byte| {
        const written = switch (byte) {
            '@' => write_any(story, random, null, &writer),
            'A' => write_any(story, random, .area, &writer),
            'I' => write_any(story, random, .item, &writer),
            'V' => write_any(story, random, .variable, &writer),
            else => writer.writeByte(byte),
        };
        written catch break;
    }
    const line = writer.buffered();
    if (random.uintLessThan(usize, 8) == 0) {
        line[random.uintLessThan(usize, line.len)] = random.int(u8);
    }
    return line;
}

/// The path of any declaration, of `kind` if it is given; an item's is its name.
fn write_any(
    story: *const Story,
    random: std.Random,
    kind: ?compiler.unit.DeclarationKind,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    const tree = &story.linked.tree;
    const count = tree.declarations.len;
    const start = random.uintLessThan(usize, count);
    for (0..count) |step| {
        const index = (start + step) % count;
        const declaration = tree.declarations[index];
        if (kind) |wanted| if (declaration.kind != wanted) continue;
        if (declaration.kind == .item) {
            return writer.writeAll(tree.strings.get(declaration.name));
        }
        const path: Path = .of(tree, @intCast(index));
        return path.write(tree, writer);
    }
    unreachable;
}

/// Inputs of random bytes.
fn corpus_of(arena: std.mem.Allocator, seed: u64) ![]const []const u8 {
    var random: std.Random.DefaultPrng = .init(seed);
    const corpus = try arena.alloc([]const u8, 16);
    for (corpus) |*input| {
        const bytes = try arena.alloc(u8, 4096);
        random.random().bytes(bytes);
        input.* = bytes;
    }
    return corpus;
}

test "any line is run or refused, and the story still saves and loads" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    const corpus = try corpus_of(arena, 61);
    for ([_][]const u8{ "cabin", "story", "stair" }) |path| {
        const out_buffer = try arena.alloc(u8, 1024 * 1024);
        var out: std.Io.Writer = .fixed(out_buffer);
        const console = try console_of(arena, samples, path, &out);
        const linked = console.runner.story.linked;
        const fuzzing: Fuzzing = .{
            .console = console,
            .twin = try kreate_testing.story_of(arena, linked, console.runner.host()),
            .saved = try arena.alloc(u8, @intCast(Story.memory_bytes(linked))),
        };
        try testing.fuzz(&fuzzing, type_any, .{ .corpus = corpus });
    }
}

test "the story test saved from any session passes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var data: std.heap.ArenaAllocator = .init(testing.allocator);
    defer data.deinit();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    const corpus = try corpus_of(arena, 62);
    for ([_][]const u8{ "cabin", "story", "stair", "cardgame-workflow" }) |path| {
        var out: std.Io.Writer = .fixed(try arena.alloc(u8, 1024 * 1024));
        var messages: std.Io.Writer = .fixed(try arena.alloc(u8, 64 * 1024));
        const console = try console_of(arena, samples, path, &out);
        const linked = console.runner.story.linked;
        const memory_bytes: usize = @intCast(Story.memory_bytes(linked));
        const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
        const runner = try arena.create(krtest_run.Runner);
        runner.* = .{
            .story = try arena.create(Story),
            .path = "saved",
            .writer = &messages,
            .transcript = try arena.create(krtest_run.Transcript),
            .saved = try arena.alloc(u8, memory_bytes),
            .folder = console.runner.folder,
        };
        runner.transcript.* = .{};
        const saving: Saving = .{
            .console = console,
            .memory = try arena.alignedAlloc(u8, alignment, memory_bytes),
            .fields = console.fields,
            .path = path,
            .samples = samples,
            .data = &data,
            .runner = runner,
            .runner_memory = try arena.alignedAlloc(u8, alignment, memory_bytes),
            .script = try arena.create(krtest_read.Script),
        };
        try testing.fuzz(&saving, save_any, .{ .corpus = corpus });
    }
}
