//! `save-test` (spec §11.4.3): for every sample, a session saved through the console is a
//! story test that `kreate test` passes; and what it refuses.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");
const play_stage = @import("play_stage.zig");
const story_module = @import("story.zig");

const samples_path = "../samples";

/// A sample, and the file whose commands play its golden path: its story test, or its golden
/// transcript, which writes a start and a pick as the console reads them.
pub const Sample = struct {
    /// The story, in `folder` or the folder itself.
    folder: []const u8,
    story: []const u8,
    commands: []const u8,
};

pub const samples = [_]Sample{
    .{
        .folder = "numbered",
        .story = "numbered/00_showcase.krt",
        .commands = "test/transcripts/00_showcase.txt",
    },
    .{
        .folder = "numbered",
        .story = "numbered/01_last_ferry.krt",
        .commands = "test/transcripts/01_last_ferry.txt",
    },
    .{
        .folder = "02_market_days",
        .story = "02_market_days/02_market_days.krt",
        .commands = "test/transcripts/02_market_days.txt",
    },
    .{
        .folder = "03_lighthouse_night",
        .story = "03_lighthouse_night/03_lighthouse_night.krt",
        .commands = "test/transcripts/03_lighthouse_night.txt",
    },
    .{ .folder = "story", .story = "story", .commands = "story/tests/lantern_fair.krtest" },
    .{ .folder = "cabin", .story = "cabin", .commands = "cabin/tests/cabin.krtest" },
    .{ .folder = "cabin", .story = "cabin", .commands = "cabin/tests/german.krtest" },
    .{ .folder = "stair", .story = "stair", .commands = "stair/tests/stair.krtest" },
    .{ .folder = "stair", .story = "stair", .commands = "stair/tests/german.krtest" },
    .{ .folder = "road", .story = "road", .commands = "road/tests/road.krtest" },
    .{
        .folder = "cardgame-workflow",
        .story = "cardgame-workflow",
        .commands = "cardgame-workflow/tests/cardgame-workflow.krtest",
    },
    .{
        .folder = "cardgame-workflow",
        .story = "cardgame-workflow",
        .commands = "cardgame-workflow/tests/german.krtest",
    },
};

pub const Bench = struct {
    arena: std.mem.Allocator,
    cwd: std.Io.Dir,
    out: std.Io.Writer.Allocating,
    err: std.Io.Writer.Allocating,

    pub fn init(arena: std.mem.Allocator, cwd: std.Io.Dir) Bench {
        return .{ .arena = arena, .cwd = cwd, .out = .init(arena), .err = .init(arena) };
    }

    pub fn context(bench: *Bench) cli.Context {
        return .{
            .io = testing.io,
            .arena = bench.arena,
            .gpa = testing.allocator,
            .cwd = bench.cwd,
            .out = &bench.out.writer,
            .err = &bench.err.writer,
        };
    }
};

/// Copies the sample's folder into `into`, or the numbered samples that stand alone.
pub fn copy_sample(arena: std.mem.Allocator, sample: *const Sample, into: std.Io.Dir) !void {
    const io = testing.io;
    var all = try std.Io.Dir.cwd().openDir(io, samples_path, .{});
    defer all.close(io);
    if (std.mem.eql(u8, sample.folder, "numbered")) {
        const name = std.fs.path.basename(sample.story);
        const bytes = try all.readFileAlloc(io, name, arena, .unlimited);
        try into.createDirPath(io, sample.folder);
        return into.writeFile(io, .{ .sub_path = sample.story, .data = bytes });
    }
    var folder = try all.openDir(io, sample.folder, .{ .iterate = true });
    defer folder.close(io);
    var walker = try folder.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const path = try std.fs.path.join(arena, &.{ sample.folder, entry.path });
        try into.createDirPath(io, std.fs.path.dirname(path).?);
        const bytes = try folder.readFileAlloc(io, entry.path, arena, .unlimited);
        try into.writeFile(io, .{ .sub_path = path, .data = bytes });
    }
}

/// The commands that act in `source`, a story test or a golden transcript.
pub fn commands_of(arena: std.mem.Allocator, path: []const u8) ![]const []const u8 {
    const io = testing.io;
    const is_test = std.mem.endsWith(u8, path, ".krtest");
    const full = if (is_test) try std.fs.path.join(arena, &.{ samples_path, path }) else path;
    const source = try std.Io.Dir.cwd().readFileAlloc(io, full, arena, .unlimited);
    var commands: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (is_test) {
            // An option list's second line begins with a space.
            const acts = line.len > 0 and line[0] != ' ' and line[0] != '/';
            if (acts and !std.mem.startsWith(u8, line, "expect")) try commands.append(arena, line);
        } else if (std.mem.startsWith(u8, line, "> ")) {
            try commands.append(arena, line[2..]);
        }
    }
    return commands.items;
}

/// Plays the sample's golden path in a copy of it at `cwd`, saves it, and tests it.
fn save_and_test(arena: std.mem.Allocator, sample: *const Sample, cwd: std.Io.Dir) !void {
    var bench: Bench = .init(arena, cwd);
    const context = bench.context();
    const linking = story_module.read_and_link(&context, sample.story) orelse
        return error.TestUnexpectedResult;
    const console = try play_stage.make_console(&context, sample.story, &linking, null);
    const commands = try commands_of(arena, sample.commands);
    try testing.expect(commands.len > 3);
    for (commands) |command| {
        const did = try console.run_line(command);
        if (did == .acted) continue;
        std.debug.print("{s}: {s}\n", .{ command, bench.out.written() });
        return error.TestUnexpectedResult;
    }
    bench.out.clearRetainingCapacity();
    _ = try console.run_line("save-test golden");
    try testing.expectEqualStrings("saved tests/golden.krtest\n", bench.out.written());

    // A one-file story has its tests beside it, given by name.
    bench.out.clearRetainingCapacity();
    const file = try std.fs.path.join(arena, &.{ sample.folder, "tests/golden.krtest" });
    const status = cli.run(&context, &.{ "test", sample.story, file });
    try testing.expectEqualStrings("kreate: 1 test passed\n", bench.out.written());
    try testing.expectEqual(cli.Status.ok, status);

    // Every line, menu and call is checked.
    const saved = try cwd.readFileAlloc(testing.io, file, arena, .unlimited);
    try testing.expect(std.mem.indexOf(u8, saved, "Unchecked") == null);
}

test "save-test: a session of every sample is saved, and kreate test passes it" {
    for (&samples) |*sample| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var temporary = testing.tmpDir(.{});
        defer temporary.cleanup();
        try copy_sample(arena, sample, temporary.dir);
        try save_and_test(arena, sample, temporary.dir);
    }
}

const shop =
    \\enum Goods: .bun, .pie
    \\var bag = []
    \\extern routine pack(what, weight, label)
    \\character hollis
    \\    | Hollis
    \\end character
    \\area market
    \\    cue stall again
    \\        | First, one, \
    \\        | glued.
    \\        hollis: (warm) | "Two" \\ three.
    \\        pack(.bun + .pie, 1.5 + 1.5, "a \\ \"b\"")
    \\        | {signs.long}
    \\        | After the sign.
    \\        do again ? Buy
    \\        do again ? Buy
    \\        do again ? Ask what is on tonight at the fair, if there is a fair at all tonight
    \\            wants bag has .pie
    \\        do again ? Leave the stall and walk on to the other stalls of the fair
    \\            finish
    \\    end cue
    \\end area
    \\area broken
    \\    cue c again
    \\        | {1 / (1 - 1)}
    \\    end cue
    \\end area
    \\
;

const shop_session =
    \\set bag = .bun
    \\start market
    \\pick 1
    \\jump
    \\pick 9
    \\pick 3
    \\save
    \\pick 4
    \\load
;

const shop_saved =
    \\// shop_1.krtest: a session saved with save-test (spec §11.4.3).
    \\
    \\set bag = .bun
    \\
    \\start market
    \\expect | First, one,
    \\expect | glued.
    \\expect hollis: (warm) | "Two" \ three.
    \\expect call pack(.bun + .pie, 3.0, "a \\ \"b\"")
    \\// Unchecked from here on: a line with a break in it, or a very long one.
    \\expect options: "Buy", "Buy",
    \\    ~"Ask what is on tonight at the fair, if there is a fair at all tonight",
    \\    "Leave the stall and walk on to the other stalls of the fair"
    \\
    \\pick 1
    \\expect | First, one,
    \\expect | glued.
    \\expect hollis: (warm) | "Two" \ three.
    \\expect call pack(.bun + .pie, 3.0, "a \\ \"b\"")
    \\// Unchecked from here on: a line with a break in it, or a very long one.
    \\expect options: "Buy", "Buy",
    \\    ~"Ask what is on tonight at the fair, if there is a fair at all tonight",
    \\    "Leave the stall and walk on to the other stalls of the fair"
    \\
    \\save
    \\
    \\pick "Leave the stall and walk on to the other stalls of the fair"
    \\expect ended
    \\
    \\load
    \\expect options: "Buy", "Buy",
    \\    ~"Ask what is on tonight at the fair, if there is a fair at all tonight",
    \\    "Leave the stall and walk on to the other stalls of the fair"
    \\
;

const shop_refused =
    \\not saved: 'tests/shop_1.krtest' is there already
    \\ended
    \\the story met error DivisionByZero in broken.c
    \\not saved: the story met an error, and a story test fails at one
    \\
;

test "save-test: what it writes, and what it refuses" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const cwd = temporary.dir;
    const schema = "$ = Signs\nstruct Signs {\n    /// kreate: text\n    long: bytes,\n}\n";
    try cwd.createDirPath(io, "shop");
    try cwd.writeFile(io, .{ .sub_path = "shop/story.krt", .data = shop });
    try cwd.writeFile(io, .{ .sub_path = "shop/signs.ziggy-schema", .data = schema });
    try cwd.writeFile(io, .{
        .sub_path = "shop/signs.ziggy",
        .data = ".long =\n    \\\\Buns\n    \\\\and pies\n,\n",
    });
    var bench: Bench = .init(arena, cwd);
    const context = bench.context();
    const linking = story_module.read_and_link(&context, "shop") orelse {
        std.debug.print("{s}", .{bench.err.written()});
        return error.TestUnexpectedResult;
    };
    const console = try play_stage.make_console(&context, "shop", &linking, null);
    for ([_][]const u8{ "save-test a", "save-test", "save-test ../a", "save-test a b" }) |line| {
        try testing.expectEqual(.refused, try console.run_line(line));
    }
    const name_wrong = "'save-test NAME' takes a name of letters, digits, '_' and '-', " ++
        "64 at most\n";
    try testing.expectEqualStrings(
        "not saved: nothing was done yet\n" ++ name_wrong ++ name_wrong ++ name_wrong,
        bench.out.written(),
    );
    var lines = std.mem.splitScalar(u8, shop_session, '\n');
    while (lines.next()) |line| _ = try console.run_line(line);
    try testing.expectEqual(.acted, try console.run_line("save-test shop_1"));
    const saved = try cwd.readFileAlloc(io, "shop/tests/shop_1.krtest", arena, .unlimited);
    try testing.expectEqualStrings(shop_saved, saved);
    bench.out.clearRetainingCapacity();
    try testing.expectEqual(cli.Status.ok, cli.run(&context, &.{ "test", "shop" }));

    bench.out.clearRetainingCapacity();
    try testing.expectEqual(.refused, try console.run_line("save-test shop_1"));
    _ = try console.run_line("pick 4");
    _ = try console.run_line("start broken");
    try testing.expectEqual(.refused, try console.run_line("save-test shop_2"));
    try testing.expectEqualStrings(shop_refused, bench.out.written());
}
