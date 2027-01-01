//! The player without a window (spec §11.6.3): a story is played, changed while it plays, broken
//! and mended.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const Bench = @import("service_test.zig").Bench;

const Scene = boundary.Scene;

const stall =
    \\var gold = 2
    \\character hollis
    \\    | Hollis
    \\end character
    \\extern routine pay(amount: int)
    \\extern routine walk() @wait
    \\area stall
    \\    cue greeting
    \\        # warm
    \\        hollis: (glad) | Ä {@em: Welcome} to my stall.
    \\        do ? Buy bread
    \\            pay(1)
    \\            | You eat.
    \\        do ? Buy gold
    \\            wants gold > 5
    \\            else: | It is too dear.
    \\            | It shines.
    \\        do ? Walk on
    \\            walk()
    \\            | You walk on.
    \\    end cue
    \\end area
    \\
;

/// Plays a story of one file, which changes.
pub const Stall = struct {
    bench: Bench,
    temporary: testing.TmpDir,
    path: []const u8,
    scene: Scene,

    pub fn init(play: *Stall, text: []const u8) !void {
        try play.bench.init();
        errdefer play.bench.deinit();
        play.temporary = testing.tmpDir(.{});
        const folder = play.temporary.dir;
        try folder.writeFile(testing.io, .{ .sub_path = "story.krt", .data = text });
        const arena = play.bench.arena.allocator();
        play.path = try folder.realPathFileAlloc(testing.io, "story.krt", arena);
        play.scene = .empty;
        play.bench.service.desk.put(play.path, text);
        play.send(.{ .order = .open, .words = .of(play.path) });
        try play.bench.rest();
    }

    pub fn deinit(play: *Stall) void {
        play.bench.deinit();
        play.temporary.cleanup();
    }

    fn send(play: *Stall, order: boundary.Play) void {
        play.bench.service.stand.send(&order);
    }

    /// Has `order` done.
    pub fn do(play: *Stall, order: boundary.Play) !void {
        play.send(order);
        try play.bench.work();
        try play.look();
    }

    pub fn type_line(play: *Stall, line: []const u8) !void {
        try play.do(.{ .order = .command, .words = .of(line) });
    }

    pub fn pick(play: *Stall, number: u32) !void {
        try play.do(.{ .order = .pick, .number = number, .seen = play.scene.number });
    }

    /// Gives the story another text.
    pub fn change(play: *Stall, text: []const u8) !void {
        play.bench.service.desk.put(play.path, text);
        try play.bench.rest();
    }

    /// Takes the newest scene, if there is one.
    pub fn look(play: *Stall) !void {
        if (play.bench.service.stand.receive()) |scene| play.scene = scene;
        try testing.expect(play.scene.number > 0);
    }

    pub fn expect(play: *Stall, expected: []const u8) !void {
        try play.look();
        try testing.expectEqualStrings(expected, try play.shown());
    }

    /// The text of the story, `old` being `new` in it.
    fn with(play: *Stall, old: []const u8, new: []const u8) ![]const u8 {
        const arena = play.bench.arena.allocator();
        try testing.expect(std.mem.indexOf(u8, stall, old) != null);
        return std.mem.replaceOwned(u8, arena, stall, old, new);
    }

    /// Writes the scene, a row as `kind line:column name: (tone) text #tag <span>`, with a `*`
    /// before what is new.
    pub fn shown(play: *Stall) ![]const u8 {
        const scene = &play.scene;
        var text: std.Io.Writer.Allocating = .init(play.bench.arena.allocator());
        const out = &text.writer;
        try out.print("{t}", .{scene.state});
        if (scene.waiting_count > 0) try out.print(", {d} wait", .{scene.waiting_count});
        const trouble = &scene.trouble;
        if (trouble.path.len > 0) try out.print(", {s}:{d}:{d} {s}", .{
            std.fs.path.basename(trouble.path.slice()), trouble.line + 1, trouble.column + 1,
            trouble.text.slice(),
        }) else if (trouble.text.len > 0) try out.print(", {s}", .{trouble.text.slice()});
        try out.writeAll("\n");
        for ([_]boundary.PlayRows{ scene.rows, scene.options }) |rows| {
            for (rows.slice()) |*row| try write_row(out, row);
        }
        return text.written();
    }
};

fn write_row(out: *std.Io.Writer, row: *const boundary.PlayRow) !void {
    if (row.is_new) try out.writeAll("*");
    try out.print("{t}", .{row.kind});
    if (row.path.len > 0) try out.print(" {d}:{d}", .{ row.line + 1, row.column + 1 });
    if (row.name.len > 0) try out.print(" {s}:", .{row.name.slice()});
    if (row.tone.len > 0) try out.print(" ({s})", .{row.tone.slice()});
    if (row.text.len > 0) try out.print(" {s}", .{row.text.slice()});
    if (row.tags.len > 0) try out.print(" #{s}", .{std.mem.trimEnd(u8, row.tags.slice(), "\n")});
    for (row.spans.slice()) |span| {
        try out.print(" <{s}{s}>", .{ span.style.slice(), row.text.slice()[span.start..span.end] });
    }
    try out.writeAll("\n");
}

const start =
    \\turn 7:6 start stall
    \\line 10:24 Hollis: (glad) Ä Welcome to my stall. #warm <Welcome>
    \\
;
const walk =
    \\pick 18:9 Walk on
    \\wait 6:16 walk()
    \\
;
const bread = "option 11:9 Buy bread\n";
const gold = "option_greyed 14:9 Buy gold\n";
const walk_on = "option 18:9 Walk on\n";

test "a story plays, goes back, and begins anew" {
    var play: Stall = undefined;
    try play.init(stall);
    defer play.deinit();
    const begun = "menu\n" ++ start ++ bread ++ gold ++ walk_on;
    try play.expect(begun);
    const first = play.scene.number;
    try play.pick(3);
    try play.expect("use\n" ++ start ++ walk);
    try play.type_line("resume");
    const resumed = "menu\n" ++ start ++ walk ++ "turn resume\nline 20:13 You walk on.\n" ++
        bread ++ gold;
    try play.expect(resumed);
    // The number is of a menu that is gone.
    try play.do(.{ .order = .pick, .number = 1, .seen = first });
    try play.expect(resumed);
    try play.do(.{ .order = .back_to, .number = 1, .seen = play.scene.number });
    try play.expect(begun);
    try testing.expectEqual(1, play.scene.turns_count);

    try play.type_line("set gold = 9");
    const rich = bread ++ "option 14:9 Buy gold\n" ++ walk_on;
    try play.expect("menu\n" ++ start ++ "setting set gold = 9\n" ++ rich);
    try play.type_line("set silver = 9");
    const silver = "remark 'silver' names no variable or extern function\n";
    try play.expect("menu\n" ++ start ++ "setting set gold = 9\n" ++ silver ++ rich);
    try play.do(.{ .order = .restart });
    try play.type_line("expect ended");
    try play.expect("menu\n" ++ start ++
        "remark 'expect' checks a story test: a console only acts\n" ++ bread ++ gold ++ walk_on);
    try play.do(.{ .order = .close });
    try play.expect("closed\n");
    // It has nothing to do with the next one.
    try play.do(.{ .order = .restart });
    try play.expect("closed\n");
}

test "a change is played at once, and a story with errors leaves the last good one" {
    var play: Stall = undefined;
    try play.init(stall);
    defer play.deinit();
    try play.look();
    try play.pick(1);
    const bought = start ++ "pick 11:9 Buy bread\ncall 5:16 pay(1)\n";
    const after = "line 13:13 You eat.\n" ++ gold ++ walk_on;
    try play.expect("menu\n" ++ bought ++ after);
    try play.change(try play.with("You eat", "You chew"));
    const chewed = bought ++ "*line 13:13 You chew.\n" ++ gold ++ walk_on;
    try play.expect("menu\n" ++ chewed);
    const replays_count = play.scene.replays_count;
    try play.change(try play.with("gold > 5", "gould > 5"));
    try play.expect("menu, story.krt:15:19 'gould' is not declared\n" ++ chewed);
    try testing.expectEqual(replays_count, play.scene.replays_count);

    // The option that was picked is gone, and comes back.
    const option = "        do ? Buy bread\n            pay(1)\n            | You eat.\n";
    try play.change(try play.with(option, ""));
    try play.expect("menu, 1 wait\n" ++ start ++
        "*remark the session stops before pick \"Buy bread\"\n" ++
        "option_greyed 11:9 Buy gold\noption 15:9 Walk on\n");
    try play.change(stall);
    const back = "*pick 11:9 Buy bread\n*call 5:16 pay(1)\n*";
    try play.expect("menu\n" ++ start ++ back ++ after);

    // The first area gets another name.
    try play.change(try play.with("area stall", "area booth"));
    const renamed = try std.mem.replaceOwned(
        u8,
        play.bench.arena.allocator(),
        "menu\n*" ++ bought ++ after,
        "start stall",
        "start booth",
    );
    try play.expect(renamed);
    try play.do(.{ .order = .open, .words = .of(play.path) });
    try play.expect(renamed);
    play.bench.service.desk.leave();
    try play.bench.rest();
    try play.expect("closed\n");
}

test "a story without an area begins once it has one" {
    var play: Stall = undefined;
    try play.init("var gold = 1\n");
    defer play.deinit();
    try play.expect("idle\nremark the story has no area to start in\n");
    const area = "area {s}\n    cue c\n        | On.\n    end cue\nend area\n";
    const arena = play.bench.arena.allocator();
    try play.change(try std.fmt.allocPrint(arena, area, .{"a"}));
    try play.expect("idle\nturn 1:6 start a\nline 3:9 On.\nran_out 1:6 a\n");
    try play.change("var gold = 1\n");
    try play.expect("idle, 1 wait\n*remark 'a' names no area\n" ++
        "*remark the session stops before start a\n");
    try play.change(try std.fmt.allocPrint(arena, area, .{"b"}));
    try play.expect("idle\n*turn 1:6 start b\n*line 3:9 On.\n*ran_out 1:6 b\n");
}

test "a file that is no story's is told of, and one of another story plays that one" {
    var play: Stall = undefined;
    try play.init(stall);
    defer play.deinit();
    try play.expect("menu\n" ++ start ++ bread ++ gold ++ walk_on);
    const arena = play.bench.arena.allocator();
    const nowhere = try std.fs.path.join(arena, &.{ std.fs.path.dirname(play.path).?, "a.txt" });
    try play.do(.{ .order = .open, .words = .of(nowhere) });
    try play.expect("waiting, the file isn't one of a story's\n");

    const harbour = "../samples/story/harbour/harbour.krt";
    const path = try play.bench.path_of(harbour);
    play.bench.service.desk.put(path, try play.bench.text_of(harbour));
    try play.do(.{ .order = .open, .words = .of(path) });
    try play.bench.rest();
    try play.type_line("start harbour.talk_mara");
    try testing.expect(std.mem.endsWith(u8, play.scene.story.slice(), "samples/story/"));
    try testing.expectEqual(.menu, play.scene.state);
    // The rows of a story of many files each have their own.
    for (play.scene.rows.slice()) |*row| {
        if (row.kind != .line) continue;
        const text = try play.bench.text_of(row.path.slice());
        var lines = std.mem.splitScalar(u8, text, '\n');
        for (0..row.line) |_| _ = lines.next();
        const line = lines.next().?;
        try testing.expect(row.column < line.len);
        try testing.expect(line[row.column] != ' ');
    }
    // It has no area to start in, so it begins anew where the session did.
    const said = "remark the story has no area to start in\n";
    const begun = try std.mem.replaceOwned(u8, arena, try play.shown(), said, "");
    try play.pick(1);
    try testing.expectEqual(2, play.scene.turns_count);
    try play.do(.{ .order = .restart });
    try play.expect(begun);
}
