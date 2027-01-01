//! The player as fizzy's thread knows it (spec §11.6.3): the scene that the service made last,
//! and the orders of the writer's. What it looks like is in player_view.zig.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");

const PlayRow = boundary.PlayRow;
const Scene = boundary.Scene;
const calls = boundary.calls;

var scene: Scene = .empty;
/// The file whose story was asked for last; empty for none.
var asked_memory: [4096]u8 = undefined;
var asked_len: u32 = 0;

/// It holds until the next frame.
pub fn current() *const Scene {
    return &scene;
}

/// Takes what the service made since the last frame.
pub fn receive() void {
    if (calls.kreate_service_scene(&scene) != .found) return;
    // The service forgot the story, such as one whose folder was closed.
    if (scene.state == .closed) asked_len = 0;
}

/// Has the story of the file at `path` played, which the writer is at.
pub fn follow(path: []const u8) void {
    if (path.len == 0 or path.len > asked_memory.len) return;
    if (std.mem.eql(u8, path, asked_memory[0..asked_len])) return;
    @memcpy(asked_memory[0..path.len], path);
    asked_len = @intCast(path.len);
    send(.{ .order = .open, .words = .of(path) });
}

/// Whether the file at `path` is of the story that plays, or of the one that was asked for.
pub fn plays(path: []const u8) bool {
    if (std.mem.eql(u8, path, asked_memory[0..asked_len])) return true;
    return is_of_story(scene.story.slice(), path);
}

/// Whether `path` is in the folder `story`, or is the script `story`. The service writes `/` on
/// every system.
fn is_of_story(story: []const u8, path: []const u8) bool {
    if (story.len == 0 or path.len < story.len) return false;
    for (story, path[0..story.len]) |expected, byte| {
        if (expected != if (byte == '\\') '/' else byte) return false;
    }
    return story[story.len - 1] == '/' or path.len == story.len;
}

fn send(play: boundary.Play) void {
    calls.kreate_service_play(&play);
}

pub fn has_story() bool {
    return scene.state != .closed and scene.state != .waiting;
}

/// Whether there is a turn to go back to, and not only the start.
pub fn can_go_back() bool {
    return has_story() and scene.turns_count > 1;
}

/// Picks the option `number` of the menu, from 1; whether there is one.
pub fn pick(number: u32) bool {
    if (number == 0 or number > scene.options.len) return false;
    send(.{ .order = .pick, .number = number, .seen = scene.number });
    return true;
}

pub fn restart() void {
    send(.{ .order = .restart });
}

/// Goes back to where `turns_count` turns were done.
pub fn go_back_to(turns_count: u32) void {
    send(.{ .order = .back_to, .number = turns_count, .seen = scene.number });
}

pub fn go_back() void {
    if (can_go_back()) go_back_to(scene.turns_count - 1);
}

/// Begins anew with the commands `opening`, a line each.
pub fn begin(opening: []const u8) void {
    send(.{ .order = .begin, .words = .of(opening) });
}

/// Begins anew with the event or the area at a line of a script, which is from 0.
pub fn begin_at(path: []const u8, line: u32) void {
    follow(path);
    send(.{ .order = .begin_at, .words = .of(path), .number = line });
}

/// Begins anew with the commands of a story test, `opening`, a line each.
pub fn begin_test(path: []const u8, opening: []const u8) void {
    follow(path);
    send(.{ .order = .begin_test, .words = .of(opening) });
}

/// Whether an event comes after something, and isn't what begins the session.
pub fn can_send() bool {
    return has_story() and scene.turns_count > 0;
}

/// Sends an event to the story as it stands, in the level that answers it.
pub fn send_event(event: *const boundary.Event) void {
    var commands = std.mem.tokenizeScalar(u8, event.opening.slice(), '\n');
    while (commands.next()) |command| {
        const is_level = std.mem.startsWith(u8, command, level_command);
        if (!is_level or !is_in_level(scene.rows.slice(), command)) type_line(command);
    }
}

const level_command = "level ";

/// Whether `command` was the last that loaded a level.
fn is_in_level(rows: []const PlayRow, command: []const u8) bool {
    var index = rows.len;
    while (index > 0) {
        index -= 1;
        if (rows[index].kind != .setting) continue;
        const text = rows[index].text.slice();
        if (std.mem.startsWith(u8, text, level_command)) return std.mem.eql(u8, text, command);
    }
    return false;
}

/// Plays the session in the language `code`.
pub fn speak(code: []const u8) void {
    send(.{ .order = .speak, .words = .of(code) });
}

/// Plays the session with other random numbers.
pub fn change_seed() void {
    // A short one is easy to tell someone.
    const time: u128 = @bitCast(dvui.frameTimeNS());
    const seed = 1 + std.hash.Wyhash.hash(scene.number, std.mem.asBytes(&time)) % 9999;
    send(.{ .order = .seed, .number = @intCast(seed) });
}

/// Watches the expressions `words`, a line each, instead of those before.
pub fn watch(words: []const u8, are_below: bool) void {
    assert(words.len <= boundary.words_bytes_max);
    send(.{ .order = .watch, .words = .of(words), .number = @intFromBool(are_below) });
}

/// Ends what the run waits for.
pub fn end_use() void {
    type_line("resume");
}

/// Does a command of the console's (spec §11.4.3).
pub fn type_line(line: []const u8) void {
    send(.{ .order = .command, .words = .of(line) });
}

/// Writes the session as a story test, `tests/NAME.krtest`. The page says what came of it.
pub fn save_test(name: []const u8) void {
    var buffer: [boundary.words_bytes_max]u8 = undefined;
    const line = std.fmt.bufPrint(&buffer, "save-test {s}", .{name}) catch return;
    type_line(line);
}

/// Puts the text that was played on the clipboard.
pub fn copy_text() void {
    var text: std.Io.Writer.Allocating = .init(sdk.host().arena());
    write_text(scene.rows.slice(), &text.writer) catch return;
    dvui.clipboardTextSet(text.written());
}

/// Writes the rows as one reads them: who speaks and what, and the picks.
fn write_text(rows: []const PlayRow, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (rows, 0..) |*row, index| {
        const text = row.text.slice();
        switch (row.kind) {
            .pick => try writer.print("{s}> {s}\n\n", .{ if (index > 0) "\n" else "", text }),
            .line, .bark => {
                const is_continued = index > 0 and rows[index - 1].glue;
                if (row.name.len > 0 and !is_continued) {
                    try writer.print("{s}: ", .{row.name.slice()});
                }
                try writer.writeAll(text);
                if (!row.glue) try writer.writeAll("\n");
            },
            .option, .option_greyed => unreachable,
            // What is no text of the story's.
            .turn, .setting, .call, .wait, .ended, .ran_out, .remark, .answer, .watch => {},
        }
    }
}

const testing = std.testing;

test "a file of the story that plays" {
    const cases = [_]struct { []const u8, []const u8, bool }{
        .{ "/a/b/", "/a/b/story.krt", true },
        .{ "/a/b/", "/a/b/c/d.krt", true },
        .{ "/a/b/", "/a/bc/story.krt", false },
        .{ "/a/b.krt", "/a/b.krt", true },
        .{ "/a/b.krt", "/a/b.krt.krt", false },
        .{ "c:/a/", "c:\\a\\b.krt", true },
        .{ "", "/a/b.krt", false },
    };
    for (cases) |case| try testing.expectEqual(case[2], is_of_story(case[0], case[1]));
}

test "the text of what was played" {
    const rows = [_]PlayRow{
        .{ .kind = .turn, .text = .of("start stall") },
        .{ .text = .of("Welcome, "), .name = .of("Hollis"), .glue = true },
        .{ .text = .of("friend."), .name = .of("Hollis") },
        .{ .kind = .call, .text = .of("pay(1)") },
        .{ .kind = .pick, .text = .of("Buy bread") },
        .{ .text = .of("You eat.") },
        .{ .kind = .ended },
    };
    var buffer: [128]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try write_text(&rows, &writer);
    try testing.expectEqualStrings(
        "Hollis: Welcome, friend.\n\n> Buy bread\n\nYou eat.\n",
        writer.buffered(),
    );
}

test "the level that an event needs" {
    const rows = [_]PlayRow{
        .{ .kind = .setting, .text = .of("level fair") },
        .{ .kind = .turn, .text = .of("send talk(fair.fenn)") },
        .{ .kind = .setting, .text = .of("set coins = 9") },
    };
    try std.testing.expect(is_in_level(&rows, "level fair"));
    try std.testing.expect(!is_in_level(&rows, "level market"));
    try std.testing.expect(!is_in_level(rows[1..], "level fair"));
}
