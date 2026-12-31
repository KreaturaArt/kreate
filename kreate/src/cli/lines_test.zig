//! `kreate lines` (lines.zig) on real folders: a story's first lock file and the next ones,
//! `--check`, `--minor` and `--merge`, what it refuses, and every sample.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");
const Folder = @import("folder_testing.zig").Folder;

const line_lock = compiler.line_lock;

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
    const usage = "usage: kreate lines [DIR] [--mod MOD] [--check] [--merge] [--minor ID]\n";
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

/// Checks what `kreate import --check` says of each language, a line each: nothing is stale, and
/// nothing is missing but in a region's language, which has the rest from its own (§10.3.3).
fn expect_whole(checked: []const u8) !void {
    try testing.expect(std.mem.endsWith(u8, checked, "\n"));
    var lines = std.mem.splitScalar(u8, checked[0 .. checked.len - 1], '\n');
    var whole_count: u32 = 0;
    while (lines.next()) |line| {
        try testing.expect(std.mem.indexOf(u8, line, " 0 fuzzy, ") != null);
        const code = std.mem.sliceTo(line, ':');
        if (std.mem.indexOfScalar(u8, code, '_') != null) continue;
        try testing.expect(std.mem.endsWith(u8, line, ", 0 not translated"));
        whole_count += 1;
    }
    try testing.expect(whole_count > 0);
}

test "§10.3: every sample with an l10n folder has its lock file and its translations whole" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer samples.close(io);
    var out: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = samples,
        .out = &out.writer,
        .err = &out.writer,
    };
    var translated_count: u32 = 0;
    var iterator = samples.iterate();
    while (try iterator.next(io)) |entry| {
        const folder = try std.fs.path.join(arena, &.{ entry.name, "l10n" });
        samples.access(io, folder, .{}) catch continue;
        const sample = try arena.dupe(u8, entry.name);
        out.clearRetainingCapacity();
        const lines_status = cli.run(&context, &.{ "lines", sample, "--check" });
        try testing.expectEqualStrings("", out.written());
        try testing.expectEqual(.ok, lines_status);
        const import_status = cli.run(&context, &.{ "import", "--check", sample });
        // samples/story has line IDs, and no language to translate it to.
        if (std.mem.eql(u8, sample, "story")) continue;
        try expect_whole(out.written());
        try testing.expectEqual(.ok, import_status);
        translated_count += 1;
    }
    try testing.expect(translated_count >= 3);
}

test "kreate lines: a text that prints a value of no known enum is told" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt",
        \\enum Tide: .low, .high
        \\function name(n) = | The {n}
        \\area pier
        \\    cue look
        \\        | {.low}
        \\    end cue
        \\end area
        \\
    );
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\story.krt:2:20: an item printed here isn't translated: its enum isn't known
        \\wrote l10n/lines.ziggy
        \\wrote l10n/lines.ziggy-schema
        \\wrote l10n/story.pot
        \\2 lines, 0 declarations
        \\
    , "");
    const template = try folder.read(template_path);
    try testing.expect(std.mem.indexOf(u8, template, "\nmsgctxt \"item.Tide.high\"\n") != null);
}

test "kreate lines: the data files that a language has data over" {
    var folder: Folder = .init();
    defer folder.deinit();
    try folder.write("story/story.krt", story);
    try folder.write("story/story.ziggy", ".{ .languages = [\"en\", \"de\"] }\n");
    const manifest = compiler.story_templates.manifest;
    try folder.write("story/story.ziggy-schema", manifest.schema);
    try folder.write("story/words/nouns.ziggy-schema",
        \\$ = {:}Noun
        \\struct Noun { the: bytes, plural: ?bytes }
        \\
    );
    const nouns = "{\n  \"gull\": .{ .the = \"the gull\" },\n" ++
        "  \"tide\": .{ .the = \"the tide\" },\n}\n";
    try folder.write("story/words/nouns.ziggy", nouns);
    try folder.expect_run(&.{ "lines", "story" }, .ok, wrote_all ++
        "4 lines, 1 declaration\n", "");
    const no_sources = ".sources = [],\n";
    try testing.expect(std.mem.endsWith(u8, try folder.read(lock_path), no_sources));

    // One that has no value yet is enough, but not one of a language the story isn't in.
    try folder.write("story/l10n/fr/words/nouns.ziggy", "{}\n");
    try folder.expect_run(&.{ "lines", "story", "--check" }, .ok, "", "");
    try folder.write("story/l10n/de/words/nouns.ziggy", "{}\n");
    try folder.expect_run(&.{ "lines", "story", "--check" }, .failed, "",
        \\kreate: l10n/lines.ziggy isn't up to date: run 'kreate lines'
        \\kreate: l10n/story.pot isn't up to date: run 'kreate lines'
        \\
    );
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    const template = try folder.read("story/l10n/story.pot");
    try testing.expectEqual(4, std.mem.count(u8, template, "msgctxt \"data.words.nouns."));
    const lock = try folder.read(lock_path);
    const sources = lock[std.mem.indexOf(u8, lock, ".sources").?..];
    try testing.expectEqualStrings(
        \\.sources = [
        \\    .{ .path = "words.nouns.gull", .fingerprint = "8e35edec" },
        \\    .{ .path = "words.nouns.tide", .fingerprint = "95342776" },
        \\],
        \\
    , sources);

    const edited = "{\n  \"fox\": .{ .the = \"the fox\" },\n" ++
        "  \"tide\": .{ .the = \"the tide\", .plural = \"tides\" },\n}\n";
    try folder.write("story/words/nouns.ziggy", edited);
    try folder.expect_run(&.{ "lines", "story" }, .ok,
        \\source changed · words.nouns.tide at words/nouns.ziggy:3:3
        \\source gone · words.nouns.gull
        \\wrote l10n/lines.ziggy
        \\wrote l10n/story.pot
        \\
    , "");
    try folder.expect_run(&.{ "lines", "story", "--check" }, .ok, "", "");
}
