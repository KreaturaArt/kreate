//! Story tests in the editor (spec §11.6.3): a session that is saved as one.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Stall = @import("player_test.zig").Stall;

/// Plays a copy of a sample of several files, which the test may write in.
pub fn open_copy(play: *Stall, sample: []const u8) !void {
    try play.init("var gold = 1\n");
    errdefer play.deinit();
    const arena = play.bench.arena.allocator();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    var folder = try samples.openDir(testing.io, sample, .{ .iterate = true });
    defer folder.close(testing.io);
    var walker = try folder.walk(arena);
    defer walker.deinit();
    const into = play.temporary.dir;
    while (try walker.next(testing.io)) |entry| {
        if (entry.kind != .file) continue;
        const path = try std.fs.path.join(arena, &.{ sample, entry.path });
        try into.createDirPath(testing.io, std.fs.path.dirname(path).?);
        const bytes = try folder.readFileAlloc(testing.io, entry.path, arena, .unlimited);
        try into.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }
    const script = try std.fs.path.join(arena, &.{ sample, "story.krt" });
    const text = try into.readFileAlloc(testing.io, script, arena, .unlimited);
    play.path = try into.realPathFileAlloc(testing.io, script, arena);
    play.bench.service.desk.put(play.path, text);
    try play.do(.{ .order = .open, .words = .of(play.path) });
    try play.bench.rest();
    try play.look();
}

fn read(play: *Stall, path: []const u8) ![]const u8 {
    const arena = play.bench.arena.allocator();
    return play.temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
}

/// The last row, as `kind text`.
fn last_row(play: *Stall) ![]const u8 {
    const rows = play.scene.rows.slice();
    const row = &rows[rows.len - 1];
    const arena = play.bench.arena.allocator();
    return std.fmt.allocPrint(arena, "{t} {s}", .{ row.kind, row.text.slice() });
}

test "a session is saved as a test, with the seed and the language it has" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try play.do(.{ .order = .begin, .words = .of("start wick_talks") });
    try play.do(.{ .order = .seed, .number = 7 });
    try play.do(.{ .order = .speak, .words = .of("de") });
    try play.pick(1);
    try play.type_line("save-test promise");
    try testing.expectEqualStrings("answer saved tests/promise.krtest", try last_row(&play));
    const saved = try read(&play, "cabin/tests/promise.krtest");
    for ([_][]const u8{
        "\nseed 7\n", "\nlanguage de\n", "\nstart wick_talks\n", "\npick \"",
    }) |line| try testing.expect(std.mem.indexOf(u8, saved, line) != null);

    try play.pick(1);
    try play.type_line("save-test promise");
    const there = "remark not saved: 'tests/promise.krtest' is there already";
    try testing.expectEqualStrings(there, try last_row(&play));
    try testing.expectEqualStrings(saved, try read(&play, "cabin/tests/promise.krtest"));
}

test "what isn't saved as a test says why" {
    var play: Stall = undefined;
    try play.init("var gold = 1\n");
    defer play.deinit();
    try play.look();
    try play.type_line("save-test empty");
    try testing.expectEqualStrings("remark not saved: nothing was done yet", try last_row(&play));
    try play.type_line("set gold = 2");
    try play.type_line("save-test ../out");
    const takes = "remark 'save-test NAME' takes";
    try testing.expect(std.mem.startsWith(u8, try last_row(&play), takes));
    // The story is the text in the editor, which isn't on the disk.
    try play.change("var gold = 1\nvar silver = 1\n");
    try play.type_line("set silver = 2");
    try play.type_line("save-test silver");
    try testing.expectEqualStrings("answer saved tests/silver.krtest", try last_row(&play));
    try testing.expectError(error.FileNotFound, read(&play, "out.krtest"));
}

/// Has the tests run that are to run, and shows them: a line for each test and its failures,
/// with a `~` before what is old.
fn tests_of(play: *Stall) ![]const u8 {
    try play.bench.rest();
    const found = play.bench.service.stand.receive_tests() orelse return "nothing new\n";
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    for (found.rows.slice()) |*row| {
        if (row.is_old) try text.writer.writeAll("~");
        try text.writer.print("{t} ", .{row.kind});
        if (row.kind == .failure) try text.writer.print("{d}:{d} ", .{
            row.line + 1, row.column + 1,
        });
        const name = std.fs.path.basename(row.path.slice());
        const said = row.text.slice();
        if (row.kind != .failure) try testing.expect(std.mem.startsWith(u8, name, said));
        try text.writer.print("{s}\n", .{said});
    }
    if (found.runs_always) try text.writer.writeAll("always\n");
    return text.written();
}

fn write(play: *Stall, path: []const u8, text: []const u8) !void {
    try play.temporary.dir.createDirPath(testing.io, std.fs.path.dirname(path) orelse ".");
    try play.temporary.dir.writeFile(testing.io, .{ .sub_path = path, .data = text });
    const arena = play.bench.arena.allocator();
    const whole = try play.temporary.dir.realPathFileAlloc(testing.io, path, arena);
    play.bench.service.desk.tell(whole);
}

fn change_script(play: *Stall, old: []const u8, new: []const u8) !void {
    const arena = play.bench.arena.allocator();
    const text = try read(play, "cabin/story.krt");
    try testing.expect(std.mem.indexOf(u8, text, old) != null);
    const changed = try std.mem.replaceOwned(u8, arena, text, old, new);
    play.bench.service.desk.put(play.path, changed);
}

test "a story's tests run, and again where something changed" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try testing.expectEqualStrings(
        "~test_unrun cabin\n~test_unrun embers\n~test_unrun german\n",
        try tests_of(&play),
    );
    try testing.expectEqualStrings("nothing new\n", try tests_of(&play));
    try play.do(.{ .order = .run_tests });
    const passed = "test_passed cabin\ntest_passed embers\ntest_passed german\n";
    try testing.expectEqualStrings(passed, try tests_of(&play));
}

const dice = "failure 12:1 expected keeper: (leaning) | Sit. We'll play a game of cards.; came " ++
    "keeper: (leaning) | Sit. We'll play a game of dice.\n";

test "a story changes while its tests run, and they run anew" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    _ = try tests_of(&play);
    play.bench.service.stand.send(&.{ .order = .run_tests });
    // The order, and the first test.
    for (0..3) |_| _ = play.bench.service.clerk.take_turn(play.bench.now);
    const begun = play.bench.service.stand.receive_tests().?;
    try testing.expect(begun.waiting_count > 0);
    try change_script(&play, "play a game of cards", "play a game of dice");
    try testing.expectEqualStrings(
        "test_failed cabin\n" ++ dice ++ "test_passed embers\ntest_passed german\n",
        try tests_of(&play),
    );
}

test "one test runs alone, and one that changes is old" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    _ = try tests_of(&play);
    const path = try std.fs.path.join(play.bench.arena.allocator(), &.{
        std.fs.path.dirname(play.path).?, "tests", "embers.krtest",
    });
    try play.do(.{ .order = .run_tests, .words = .of(path) });
    const one = "~test_unrun cabin\ntest_passed embers\n~test_unrun german\n";
    try testing.expectEqualStrings(one, try tests_of(&play));
    try write(&play, "cabin/tests/embers.krtest", "seed 3\nlevel table\npick\n");
    try write(&play, "cabin/tests/broken.krtest", "seed 3\nlevel nowhere\n");
    try testing.expectEqualStrings(
        "~test_unrun broken\n~test_unrun cabin\n~test_passed embers\n~test_unrun german\n",
        try tests_of(&play),
    );
    try play.do(.{ .order = .run_tests });
    try testing.expectEqualStrings(
        \\test_failed broken
        \\failure 2:1 'nowhere' names no folder: 'level' takes a level
        \\test_passed cabin
        \\test_failed embers
        \\failure 3:5 a pick is "TITLE" or the option's number, from 1
        \\test_passed german
        \\
    , try tests_of(&play));
}

test "a test that is gone, and a catalog that changes" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try play.do(.{ .order = .run_tests });
    _ = try tests_of(&play);
    try play.temporary.dir.deleteFile(testing.io, "cabin/tests/embers.krtest");
    try write(&play, "cabin/l10n/de.po", "msgid");
    const old = "~test_passed cabin\n~test_passed german\n";
    try testing.expectEqualStrings(old, try tests_of(&play));
    try play.do(.{ .order = .run_tests });
    const broken =
        \\test_passed cabin
        \\test_failed german
        \\failure 1:1 l10n/de.po:1:1: no string follows 'msgid'
        \\failure 5:1 there is no pack of the language 'de'
        \\
    ;
    try testing.expectStringStartsWith(try tests_of(&play), broken);
}

test "the tests run after each change, if that is wanted" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try play.do(.{ .order = .run_tests_always, .number = 1 });
    const passed = "test_passed cabin\ntest_passed embers\ntest_passed german\nalways\n";
    try testing.expectEqualStrings(passed, try tests_of(&play));
    try change_script(&play, "play a game of cards", "play a game of dice");
    const failed = "test_failed cabin\n" ++ dice ++
        "test_passed embers\ntest_passed german\nalways\n";
    try testing.expectEqualStrings(failed, try tests_of(&play));
    // A story with an error isn't tested, until it has none.
    try change_script(&play, "keeper: (leaning) | Sit", "nobody: (leaning) | Sit");
    try testing.expectEqualStrings("nothing new\n", try tests_of(&play));
    try change_script(&play, "play a game of cards", "play a game of cards");
    try testing.expectEqualStrings(passed, try tests_of(&play));
    try write(&play, "cabin/tests/german.krtest", "\npick 1\n");
    const last = "test_passed cabin\ntest_passed embers\ntest_failed german\n" ++
        "failure 2:1 no option 1: 0 are offered\nalways\n";
    try testing.expectEqualStrings(last, try tests_of(&play));
}

/// What no test reached: a line for the counts, and one for each of the first three.
fn missed_of(play: *Stall) ![]const u8 {
    try play.bench.rest();
    const found = play.bench.service.stand.receive_tests() orelse return "nothing new\n";
    if (!found.has_missed) return "not known\n";
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    try text.writer.print("{s}{d} of {d} cues, {d} of {d} options\n", .{
        if (found.is_missed_old) "~" else "", found.cues_missed,   found.cues_count,
        found.options_missed,                 found.options_count,
    });
    for (found.missed.slice()[0..@min(found.missed.len, 3)]) |*row| {
        try testing.expectEqual(.missed, row.kind);
        try testing.expectEqual(found.is_missed_old, row.is_old);
        const name = std.fs.path.basename(row.path.slice());
        try text.writer.print("{s}:{d}:{d} {s}\n", .{
            name, row.line + 1, row.column + 1, row.text.slice(),
        });
    }
    return text.written();
}

test "what no test reaches, once all ran" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try testing.expectEqualStrings("not known\n", try missed_of(&play));
    try play.do(.{ .order = .run_tests });
    try testing.expectEqualStrings("0 of 9 cues, 0 of 4 options\n", try missed_of(&play));
    // Without one of them it is known again only once what changed has run.
    try play.temporary.dir.deleteFile(testing.io, "cabin/tests/embers.krtest");
    try write(&play, "cabin/tests/cabin.krtest", "seed 3\nlevel table\n");
    try testing.expectEqualStrings("~0 of 9 cues, 0 of 4 options\n", try missed_of(&play));
    const path = try std.fs.path.join(play.bench.arena.allocator(), &.{
        std.fs.path.dirname(play.path).?, "tests", "cabin.krtest",
    });
    try play.do(.{ .order = .run_tests, .words = .of(path) });
    const places =
        \\story.krt:98:9 new_attempt.begin
        \\story.krt:117:9 keeper_on_sacrifice.first_sacrifice
        \\story.krt:122:9 keeper_on_sacrifice.wick_spent
        \\
    ;
    const known = "7 of 9 cues, 1 of 4 options\n" ++ places;
    try testing.expectEqualStrings(known, try missed_of(&play));
    // A change of the story moves the lines, and the places stay as they were.
    try change_script(&play, "play a game of cards", "play a game of dice");
    try testing.expectEqualStrings("~" ++ known, try missed_of(&play));
}

const test_opening = @import("../test_opening.zig");

/// Plays the test at `path` of the copied story up to the first line with `mark` in it.
fn play_to(play: *Stall, path: []const u8, mark: []const u8) !void {
    const arena = play.bench.arena.allocator();
    const text = try read(play, path);
    const end = std.mem.indexOf(u8, text, mark) orelse return error.NoSuchLine;
    var opening: std.Io.Writer.Allocating = .init(arena);
    const line: u32 = @intCast(std.mem.countScalar(u8, text[0..end], '\n'));
    try test_opening.write(text, line, &opening.writer);
    const whole = try play.temporary.dir.realPathFileAlloc(testing.io, path, arena);
    play.bench.service.stand.send(&.{ .order = .open, .words = .of(whole) });
    play.bench.service.stand.send(&.{ .order = .begin_test, .words = .of(opening.written()) });
    try play.bench.rest();
    try play.look();
}

/// The rows that say what was done, a line each.
fn done(play: *Stall) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
    for (play.scene.rows.slice()) |*row| switch (row.kind) {
        .turn, .pick, .setting, .remark => {
            try text.writer.print("{t} {s}\n", .{ row.kind, row.text.slice() });
        },
        else => {},
    };
    return text.written();
}

test "a story test is played to a line" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    try play.do(.{ .order = .seed, .number = 9 });
    try play_to(&play, "cabin/tests/german.krtest", "language en");
    try testing.expectEqualStrings("en", play.scene.language.slice());
    try testing.expectEqual(3, play.scene.seed);
    try testing.expectEqual(2, play.scene.options.len);
    const begun = "setting level table\nturn send talk(wick)\nsetting language en\n";
    try testing.expectEqualStrings(begun, try done(&play));
    // To its end, and over a session of its own.
    try write(&play, "cabin/tests/short.krtest", "start wick_talks\npick 1\nexpect ended\n// .");
    try play_to(&play, "cabin/tests/short.krtest", "// .");
    try testing.expectEqualStrings("en", play.scene.language.slice());
    try testing.expectEqualStrings(
        "turn start wick_talks\npick 'I'll keep you away from the candle.'\n",
        try done(&play),
    );
    try testing.expectEqual(.idle, play.scene.state);
    try testing.expect(!play.scene.has_seed);
}

test "a story test is played up to what can't be done, and a story by its test alone" {
    var play: Stall = undefined;
    try open_copy(&play, "cabin");
    defer play.deinit();
    const script = "area stall\n    cue only\n        | Hello.\n        do off ? Go\n" ++
        "            finish\n    end cue\nend area\n";
    try write(&play, "other/story.krt", script);
    try write(&play, "other/tests/x.krtest", "seed 4\nstart stall\npick 3\npick 1\n// .");
    try play_to(&play, "other/tests/x.krtest", "// .");
    try testing.expect(std.mem.endsWith(u8, play.scene.story.slice(), "/other/"));
    try testing.expectEqual(.menu, play.scene.state);
    try testing.expectEqual(4, play.scene.seed);
    try testing.expectEqualStrings(
        "turn start stall\nremark no option 3: 1 are offered\n" ++
            "remark the test is played up to here\n",
        try done(&play),
    );
    try testing.expectEqualStrings("~test_unrun x\n", try tests_of(&play));
}
