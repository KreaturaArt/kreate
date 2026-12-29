//! `kreate lines` (lines.zig) on real folders: a story's first lock file and the next ones,
//! `--check`, `--minor` and `--merge`, what it refuses, and every sample.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");

const line_lock = compiler.line_lock;

/// A story in a temporary folder, and the command run on it.
const Folder = struct {
    temporary: testing.TmpDir,
    arena_state: std.heap.ArenaAllocator,

    fn init() Folder {
        return .{
            .temporary = testing.tmpDir(.{ .iterate = true }),
            .arena_state = .init(testing.allocator),
        };
    }

    fn deinit(folder: *Folder) void {
        folder.temporary.cleanup();
        folder.arena_state.deinit();
    }

    fn write(folder: *Folder, path: []const u8, bytes: []const u8) !void {
        const dir = folder.temporary.dir;
        if (std.fs.path.dirnamePosix(path)) |parent| try dir.createDirPath(testing.io, parent);
        try dir.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }

    fn read(folder: *Folder, path: []const u8) ![]const u8 {
        const arena = folder.arena_state.allocator();
        return folder.temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
    }

    fn expect_run(
        folder: *Folder,
        arguments: []const []const u8,
        status: cli.Status,
        out_expected: []const u8,
        err_expected: []const u8,
    ) !void {
        const arena = folder.arena_state.allocator();
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        const context: cli.Context = .{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = folder.temporary.dir,
            .out = &out.writer,
            .err = &err.writer,
        };
        const found = cli.run(&context, arguments);
        try testing.expectEqualStrings(out_expected, out.written());
        try testing.expectEqualStrings(err_expected, err.written());
        try testing.expectEqual(status, found);
    }
};

const story =
    \\# title: The Pier
    \\character wren
    \\    | Wren
    \\    actor "Wren"
    \\end character
    \\area pier
    \\    cue look
    \\        | The tide is out.
    \\        wren: | It comes back.
    \\        | A gull.
    \\    end cue
    \\end area
    \\
;

const lock_path = "story/" ++ line_lock.path;
const template_path = "story/" ++ compiler.catalog.template_path;
const wrote_all = "wrote l10n/lines.ziggy\nwrote l10n/lines.ziggy-schema\n" ++
    "wrote l10n/story.pot\n";

/// `story` with `to` in the place of `from`.
inline fn replaced(comptime from: []const u8, comptime to: []const u8) []const u8 {
    return comptime replaced_bytes(from, to);
}

fn replaced_bytes(comptime from: []const u8, comptime to: []const u8) []const u8 {
    @setEvalBranchQuota(10_000);
    const start = std.mem.indexOf(u8, story, from).?;
    return story[0..start] ++ to ++ story[start + from.len ..];
}

test "kreate lines: the first lock file, a run that changes nothing, and an edit" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt", story);
    try folder.expect_run(&.{ "lines", "story", "--check" }, .failed, "",
        \\kreate: l10n/lines.ziggy isn't up to date: run 'kreate lines'
        \\kreate: l10n/lines.ziggy-schema isn't up to date: run 'kreate lines'
        \\kreate: l10n/story.pot isn't up to date: run 'kreate lines'
        \\
    );
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\4 lines, 1 declaration
        \\
    , "");
    const lock = try folder.read(lock_path);
    try testing.expectEqual(4, std.mem.count(u8, lock, ".place = "));
    try testing.expectEqualStrings(line_lock.schema, try folder.read(lock_path ++ "-schema"));
    const template = try folder.read(template_path);
    try testing.expectEqual(4, std.mem.count(u8, template, "\nmsgctxt "));
    try folder.expect_run(&.{ "lines", "story" }, .ok, "", "");
    try folder.expect_run(&.{ "lines", "story", "--check" }, .ok, "", "");
    try testing.expectEqualStrings(lock, try folder.read(lock_path));

    // Nobody edits the template.
    try folder.write(template_path, "<<<<<<< ours\n");
    try folder.expect_run(&.{ "lines", "story" }, .ok, "wrote l10n/story.pot\n", "");
    try testing.expectEqualStrings(template, try folder.read(template_path));

    try folder.write("story/story.krt", replaced("A gull.\n", "A heron.\n        | It waits.\n"));
    try folder.expect_run(&.{ "lines", "--check", "story" }, .failed,
        \\CE8V4 new · pier.look at story.krt:10:9
        \\J9WBT new · pier.look at story.krt:11:9
        \\33NYY retired · pier.look
        \\
    ,
        \\kreate: l10n/lines.ziggy isn't up to date: run 'kreate lines'
        \\kreate: l10n/story.pot isn't up to date: run 'kreate lines'
        \\
    );
    try testing.expectEqualStrings(lock, try folder.read(lock_path));
    try folder.write("story/story.krt", replaced("A gull.", "A heron."));
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\33NYY changed · pier.look at story.krt:10:9
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    try folder.write("story/story.krt", replaced("\"Wren\"", "\"Bird\""));
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\33NYY changed · pier.look at story.krt:10:9
        \\2M6T6 handle · wren was 'Wren', is 'Bird'
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
}

test "kreate lines --minor: an edit that needs no new translation, and one that is none" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt", story);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\4 lines, 1 declaration
        \\
    , "");
    try folder.write("story/story.krt", replaced("A gull.", "A gull!"));
    const other = [_][]const u8{ "lines", "story", "--minor", "K7Q2M" };
    try folder.expect_run(&other, .failed, "",
        \\kreate: 'K7Q2M' didn't change: '--minor' marks a line that was edited since the last run
        \\
    );
    try folder.expect_run(&.{ "lines", "--minor", "33NYY", "story" }, .ok,
        \\33NYY changed, minor · pier.look at story.krt:10:9
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    const lock = try folder.read(lock_path);
    try testing.expect(std.mem.indexOf(u8, lock, ".older = [\"80282c82\"]") != null);
    // The text is the new one now: there is no edit left to mark.
    try folder.expect_run(&.{ "lines", "--minor", "33NYY", "story" }, .failed, "",
        \\kreate: '33NYY' didn't change: '--minor' marks a line that was edited since the last run
        \\
    );
}

test "kreate lines --merge: both sides of git's conflict" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt", story);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\4 lines, 1 declaration
        \\
    , "");
    const base = try folder.read(lock_path);
    const ours_story = replaced("A gull.", "A heron.");
    try folder.write("story/story.krt", ours_story);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\33NYY changed · pier.look at story.krt:10:9
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    const ours = try folder.read(lock_path);
    try folder.write(lock_path, base);
    try folder.write("story/story.krt", replaced("A gull.\n", "A gull.\n        | A boat.\n"));
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\CFKKS new · pier.look at story.krt:11:9
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    const theirs = try folder.read(lock_path);
    const arena = folder.arena_state.allocator();
    const conflict = try std.mem.concat(arena, u8, &.{
        "<<<<<<< HEAD\n", ours, "=======\n", theirs, ">>>>>>> fair\n",
    });
    try folder.write(lock_path, conflict);
    try folder.write("story/story.krt", replaced("A gull.\n", "A heron.\n        | A boat.\n"));
    try folder.expect_run(&.{ "lines", "story" }, .failed, "",
        \\kreate: l10n/lines.ziggy has a merge conflict: 'kreate lines --merge' resolves it
        \\
    );
    try testing.expectEqualStrings(conflict, try folder.read(lock_path));
    try folder.expect_run(&.{ "lines", "story", "--merge" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    try folder.expect_run(&.{ "lines", "story", "--check" }, .ok, "", "");

    try folder.write(lock_path, "<<<<<<< HEAD\n");
    try folder.expect_run(&.{ "lines", "story", "--merge" }, .failed, "",
        \\kreate: a merge conflict in l10n/lines.ziggy lacks a marker: take it from git again
        \\
    );
}

test "kreate lines: an option whose path changes, with the key before and after" {
    var folder: Folder = .init();
    defer folder.deinit();
    const menu =
        \\area pier
        \\    cue look
        \\        do ? Leave
        \\        do ? Leave
        \\        do swim ? Swim
        \\            ask
        \\                do ? Dive
        \\            end ask
        \\        do
        \\    end cue
        \\end area
        \\
    ;
    try folder.write("story/story.krt", menu);
    // Each unnamed option had its title's stand-in.
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\option pier.look.~128905da5de345c3 is now pier.look.~CETGN
        \\  key 2efe8d10d76b649e is now ca85cac666fd3200
        \\option pier.look.~128905da5de345c3, 2 is now pier.look.~J2SPD
        \\  key d7a2625f8cbc83c7 is now a4f02c6a1e5dd15b
        \\option pier.look.~3b75fdc167ceff9c is now pier.look.~MZ57K
        \\  key 39968c6bdb2e28b8 is now 96be3e683ce30fba
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\4 lines, 0 declarations
        \\
    , "");
    // An edited title keeps its option's path, and a new option has never had another.
    const edited = comptime swap(menu, "? Dive", "? Dive in");
    try folder.write("story/story.krt", edited);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\MZ57K changed · pier.look at story.krt:7:20
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    // A cue that moves takes its options with it.
    try folder.write("story/story.krt", comptime swap(edited, "cue look", "cue watch"));
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\pier.look moved to pier.watch
        \\option pier.look.~CETGN is now pier.watch.~CETGN
        \\  key ca85cac666fd3200 is now 64cd26731d8910a0
        \\option pier.look.~J2SPD is now pier.watch.~J2SPD
        \\  key a4f02c6a1e5dd15b is now 4e0949a32b220a8f
        \\option pier.look.~MZ57K is now pier.watch.~MZ57K
        \\  key 96be3e683ce30fba is now cd94f5d54038306c
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
}

/// `text` with `to` in the place of `from`.
fn swap(comptime text: []const u8, comptime from: []const u8, comptime to: []const u8) []const u8 {
    @setEvalBranchQuota(10_000);
    const start = std.mem.indexOf(u8, text, from).?;
    return text[0..start] ++ to ++ text[start + from.len ..];
}

test "kreate lines: a lock file that a link refuses" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt", story);
    try folder.write(lock_path, ".lines = 1,\n");
    try folder.expect_run(&.{ "check", "story" }, .failed, "",
        \\l10n/lines.ziggy:1:1: missing field 'declarations'
        \\
    );
    try folder.expect_run(&.{ "lines", "story" }, .failed, "",
        \\l10n/lines.ziggy:1:1: missing field 'declarations'
        \\
    );
    try folder.write(lock_path, "<<<<<<< a\n=======\n>>>>>>> b\n");
    try folder.expect_run(&.{ "check", "story" }, .failed, "",
        \\l10n/lines.ziggy:1:1: a merge conflict: run 'kreate lines --merge'
        \\
    );
}

test "kreate lines: what it refuses" {
    var folder: Folder = .init();
    defer folder.deinit();
    const usage = "usage: kreate lines [DIR] [--check] [--merge] [--minor ID]\n";
    try folder.expect_run(&.{ "lines", "a", "b" }, .usage, "", usage);
    try folder.expect_run(&.{ "lines", "--minor" }, .usage, "", usage);
    try folder.expect_run(&.{ "lines", "--minor", "k7q2m" }, .usage, "", usage);
    try folder.expect_run(&.{ "lines", "none" }, .failed, "", "kreate: no story at 'none'\n");
    try folder.write("story/story.krt", "area a\ncue c\n    go nowhere\nend cue\nend area\n");
    try folder.expect_run(&.{ "lines", "story" }, .failed, "",
        \\story.krt:3:8: 'nowhere' is not declared
        \\
    );
    try folder.write("story/story.krt", story);
    try folder.write(lock_path, ".lines = [],\n");
    try folder.expect_run(&.{ "lines", "story" }, .failed, "",
        \\l10n/lines.ziggy:1:1: missing field 'declarations'
        \\
    );

    // A script on its own: its lock file stands beside it.
    try folder.write("one/ferry.krt", story);
    try folder.expect_run(&.{ "lines", "one/ferry.krt" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\4 lines, 1 declaration
        \\
    , "");
    try testing.expect((try folder.read("one/" ++ line_lock.path)).len > 0);
    try folder.write("one/tide.krt", story);
    try folder.expect_run(&.{ "lines", "one/ferry.krt" }, .failed, "",
        \\kreate: 'tide.krt' stands beside 'ferry.krt': line IDs need a folder of its own
        \\
    );
}

test "kreate lines: a second run changes nothing, on every sample" {
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    for (compiler.sample_testing.sample_stories) |sample| {
        const path, const stem = sample;
        var folder: Folder = .init();
        defer folder.deinit();
        const arena = folder.arena_state.allocator();
        for (try compiler.story_walk.walk(io, arena, samples, path)) |file| {
            if (compiler.story_files.is_lock(file.path)) continue;
            const target = try std.fmt.allocPrint(arena, "{s}/{s}", .{ stem, file.path });
            try folder.write(target, file.bytes);
        }
        const is_script = std.mem.endsWith(u8, path, ".krt");
        const name = std.fs.path.basenamePosix(path);
        const own = if (is_script) try std.fs.path.join(arena, &.{ stem, name }) else stem;
        const lock_file = try std.fs.path.join(arena, &.{ stem, line_lock.path });
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        const context: cli.Context = .{
            .io = io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = folder.temporary.dir,
            .out = &out.writer,
            .err = &err.writer,
        };
        try testing.expectEqual(.ok, cli.run(&context, &.{ "lines", own }));
        try testing.expect(std.mem.indexOf(u8, out.written(), wrote_all) != null);
        const first = try folder.read(lock_file);
        try folder.expect_run(&.{ "lines", own }, .ok, "", "");
        try folder.expect_run(&.{ "lines", own, "--check" }, .ok, "", "");
        try testing.expectEqualStrings(first, try folder.read(lock_file));
    }
}

test "kreate lines --check: the lock file samples/story/ is committed with is up to date" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = .cwd(),
        .out = &out.writer,
        .err = &out.writer,
    };
    const status = cli.run(&context, &.{ "lines", "../samples/story", "--check" });
    try testing.expectEqualStrings("", out.written());
    try testing.expectEqual(.ok, status);
}
