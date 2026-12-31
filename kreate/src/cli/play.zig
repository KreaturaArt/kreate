//! `kreate play [DIR] [--start PATH] [--language CODE]` (spec §8.2.1, §8.10.4, §11.4): plays
//! a story in the terminal, with the console of §11.4.3. A number picks an option; any other
//! line is a command. What it does before the first prompt it does as commands too, so a
//! session is repeated by typing what it shows, and `again`, `back` and `reload` do it.
//!
//! It reads lines, not keys: a script can drive it, and then each line stands after its
//! prompt, as a terminal shows it. When a run ends the story has ended, and the prompt stays
//! for events, `start` and the rest.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const compiler = @import("compiler");
const Context = @import("context.zig").Context;
const Stage = @import("play_stage.zig").Stage;
const Status = @import("root.zig").Status;

const Console = kreate.console.Console;
const Did = kreate.console.Did;
const Story = kreate.Story;
const Path = compiler.story_state_keys.Path;
const Writer = std.Io.Writer;

const usage = "usage: kreate play [DIR] [--start PATH] [--language CODE]\n";
const prompt = "> ";
/// The seeds a session draws one of: short, so it is easy to type again.
const seeds_count = 1_000_000;
const help_own =
    \\  again                     play the session again from its start
    \\  back N                    take back the last N turns, or one without N
    \\  reload                    link the files as they are now, and play the session on them
    \\  quit                      leave
    \\
;

/// What to play, and from where.
pub const Playing = struct {
    path: []const u8 = ".",
    /// The area's path, or null for the story's own start (§8.2.1).
    start: ?[]const u8 = null,
    /// The language's code, or null for the source language.
    language: ?[]const u8 = null,
};

pub fn play(context: *const Context, arguments: []const []const u8) Status {
    var playing: Playing = .{};
    var path: ?[]const u8 = null;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        const more = index + 1 < arguments.len;
        if (std.mem.eql(u8, argument, "--start") and more and playing.start == null) {
            index += 1;
            playing.start = arguments[index];
        } else if (std.mem.eql(u8, argument, "--language") and more and playing.language == null) {
            index += 1;
            playing.language = arguments[index];
        } else if (path == null and !std.mem.startsWith(u8, argument, "-")) {
            path = argument;
        } else {
            context.err.writeAll(usage) catch {};
            return .usage;
        }
    }
    if (path) |given| playing.path = given;
    var bytes: [4]u8 = undefined;
    context.io.random(&bytes);
    return play_seeded(context, &playing, std.mem.readInt(u32, &bytes, .little) % seeds_count);
}

/// Plays the story with its streams seeded with `seed`.
pub fn play_seeded(context: *const Context, playing: *const Playing, seed: u32) Status {
    assert(playing.path.len > 0);
    assert(seed < seeds_count);
    const session = context.arena.create(kreate.session.Session) catch {
        context.err.writeAll("kreate: no memory to play\n") catch {};
        return .failed;
    };
    var stage: Stage = Stage.open(context, playing.path, session) orelse return .failed;
    defer stage.close();
    const story = stage.take.console.runner.story;
    const area = start_area(context, playing, story) orelse return .failed;
    if (playing.language) |code| {
        if (!kreate.languages.has(story.linked, code)) {
            context.err.print("kreate: '{s}' is no language of '{s}'\n", .{
                code, playing.path,
            }) catch {};
            return .failed;
        }
        // Before the first text, the story's title. An output that is closed ends the session.
        var buffer: [64]u8 = undefined;
        const line = std.fmt.bufPrint(&buffer, "language {s}", .{code}) catch unreachable;
        const did = run_shown(&stage, line) catch return .failed;
        if (did != .acted) return .failed;
    }
    run_session(&stage, area, seed) catch return .failed;
    return .ok;
}

/// The record of the area the session starts at (§8.2.1); null, and said why, without one.
fn start_area(context: *const Context, playing: *const Playing, story: *const Story) ?u32 {
    const err = context.err;
    if (playing.start) |path| {
        if (story.find_area(path)) |area| return area;
        err.print("kreate: '{s}' names no area of '{s}'\n", .{ path, playing.path }) catch {};
        return null;
    }
    if (story.linked.start()) |area| return area;
    err.print("kreate: '{s}' names no start and story.krt has no area: " ++
        "name one with --start PATH\n", .{playing.path}) catch {};
    return null;
}

/// Runs the command `line` as if it were typed at the prompt.
fn run_shown(stage: *Stage, line: []const u8) Writer.Error!Did {
    assert(line.len > 0);
    try stage.context.out.print("{s}{s}\n", .{ prompt, line });
    return stage.take.console.run_line(line);
}

fn run_session(stage: *Stage, area: u32, seed: u32) Writer.Error!void {
    const context = stage.context;
    const out = context.out;
    const story = stage.take.console.runner.story;
    try write_tags(story, out);
    try out.writeAll("A number picks an option, 'help' lists the commands.\n");
    var buffer: [Path.bytes_max + 16]u8 = undefined;
    var line: Writer = .fixed(&buffer);
    try line.print("seed {d}", .{seed});
    _ = try run_shown(stage, line.buffered());

    line = .fixed(&buffer);
    try line.writeAll("start ");
    const declaration = story.linked.tables.areas[area].declaration.to_int();
    const path: Path = .of(&story.linked.tree, declaration);
    try path.write(&story.linked.tree, &line);
    var end: End = .{ .played = try run_shown(stage, line.buffered()) == .acted };
    // Until the reader leaves, or the input ends.
    while (true) {
        try end.tell(stage.take.console, out);
        try out.writeAll(prompt);
        try out.flush();
        const typed = read_line(context) orelse {
            try out.writeAll("\n");
            return;
        };
        if (!context.in_is_terminal) try out.print("{s}\n", .{typed});
        if (std.mem.eql(u8, typed, "quit")) return;
        if (std.mem.eql(u8, typed, "help")) {
            try out.writeAll(kreate.console.help);
            try out.writeAll(help_own);
        } else if (Replay.of(typed)) |replay| {
            if (try play_again(stage, replay)) {
                end = .{ .played = stage.session.turns_count() > 0 };
            }
        } else {
            _ = try stage.take.console.run_line(typed);
        }
    }
}

/// Says once that the story has ended.
const End = struct {
    /// A run was going: then its end is the story's (§8.10.4), but an error isn't.
    played: bool,
    told: bool = false,

    fn tell(end: *End, console: *const Console, out: *Writer) Writer.Error!void {
        const story = console.runner.story;
        end.played = end.played or !story.idle();
        if (end.told or !end.played or !story.idle()) return;
        end.told = true;
        if (console.runner.failures > 0) return;
        try out.writeAll("The story has ended. 'start' and 'send' play on, 'quit' leaves.\n");
    }
};

/// A command that plays the session again (§11.4.5).
const Replay = union(enum) {
    again,
    /// `back N`: null when N is no number from 1.
    back: ?u32,
    reload,

    /// Null for any other line.
    fn of(line: []const u8) ?Replay {
        if (std.mem.eql(u8, line, "again")) return .again;
        if (std.mem.eql(u8, line, "reload")) return .reload;
        if (!std.mem.startsWith(u8, line, "back")) return null;
        const rest = line["back".len..];
        if (rest.len == 0) return .{ .back = 1 };
        if (rest[0] != ' ') return null;
        const turns = std.fmt.parseInt(u32, std.mem.trim(u8, rest, " "), 10) catch 0;
        return .{ .back = if (turns == 0) null else turns };
    }
};

/// Whether the session was played again: else it says why not, and all is as it was.
fn play_again(stage: *Stage, replay: Replay) Writer.Error!bool {
    const out = stage.context.out;
    const session = stage.session;
    if (session.full) {
        try out.writeAll("the session is longer than can be played again\n");
        return false;
    }
    const turns_count = session.turns_count();
    const turns_fewer = switch (replay) {
        .again, .reload => 0,
        .back => |maybe_turns| maybe_turns orelse {
            try out.writeAll("'back N' takes a number of turns, from 1\n");
            return false;
        },
    };
    if (turns_fewer > turns_count) {
        try out.print("only {d} turn{s} played\n", .{
            turns_count, if (turns_count == 1) " was" else "s were",
        });
        return false;
    }
    // What was printed stands before the errors.
    try out.flush();
    if (!stage.renew(replay == .reload)) return false;
    try kreate.console_replay.play_again(
        stage.take.console,
        turns_fewer,
        if (replay == .back) .last_turn else .all,
    );
    return true;
}

/// The story's tags (§9.4.2), its title and author among them, a line each.
fn write_tags(story: *Story, out: *Writer) Writer.Error!void {
    for (0..story.story_tags_count()) |place| {
        try out.writeAll("# ");
        story.write_story_tag(@intCast(place), out) catch |failure| switch (failure) {
            error.WriteFailed => return error.WriteFailed,
            else => try out.print("(this tag met error {t})", .{failure}),
        };
        try out.writeAll("\n");
    }
}

/// Stands for a line longer than the reader's buffer: the console says it is too long.
const line_too_long: [kreate.krtest_read.line_bytes_max + 1]u8 = @splat('.');

/// The next line typed, trimmed, or null at the input's end.
fn read_line(context: *const Context) ?[]const u8 {
    const in = context.in orelse return null;
    const line = in.takeDelimiter('\n') catch |failure| switch (failure) {
        error.ReadFailed => return null,
        error.StreamTooLong => {
            assert(in.buffer.len > line_too_long.len);
            _ = in.discardDelimiterInclusive('\n') catch return null;
            return &line_too_long;
        },
    };
    return std.mem.trim(u8, line orelse return null, " \t\r");
}
