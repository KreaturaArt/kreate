//! `kreate play [DIR] [--start PATH]` (spec §8.2.1, §8.10.4, §11.4): plays a story in the
//! terminal, with the console of §11.4.3. A number picks an option; any other line is a
//! command. What it does before the first prompt it does as commands too, so a session is
//! repeated by typing what it shows.
//!
//! It reads lines, not keys: a script can drive it, and then each line stands after its
//! prompt, as a terminal shows it. When a run ends the story has ended, and the prompt stays
//! for events, `start` and the rest. `--language` comes with M6.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const compiler = @import("compiler");
const Context = @import("context.zig").Context;
const story_module = @import("story.zig");
const Status = @import("root.zig").Status;

const Console = kreate.console.Console;
const Story = kreate.Story;
const Path = compiler.story_state_keys.Path;
const Writer = std.Io.Writer;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

const usage = "usage: kreate play [DIR] [--start PATH]\n";
const prompt = "> ";
/// The seeds a session draws one of: short, so it is easy to type again.
const seeds_count = 1_000_000;

const help =
    \\  N                         pick the option N
    \\  pick "TITLE"              pick the option with this title
    \\  start PATH                start a run in an area
    \\  send talk(P), near(P), enter(P), use(P, .item), happen(.item)
    \\                            send an event
    \\  resume                    end the use the run waits on
    \\  set PATH = VALUE          set a variable, or what an extern function gives
    \\  seen PATH                 mark an area, a cue or an option as played
    \\  level PATH                load a level, or none without PATH
    \\  data PATH "tests/FILE"    replace a data file
    \\  seed N                    seed the random streams
    \\  save, load                save the state, and load the last save
    \\  save-test NAME            write the session as the story test tests/NAME.krtest
    \\  quit                      leave
    \\
;

/// What to play, and from where.
pub const Playing = struct {
    path: []const u8 = ".",
    /// The area's path, or null for the story's own start (§8.2.1).
    start: ?[]const u8 = null,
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
        } else if (std.mem.eql(u8, argument, "--language")) {
            context.err.writeAll("kreate: '--language' isn't in this build yet\n") catch {};
            return .usage;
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
    const linking = story_module.read_and_link(context, playing.path) orelse return .failed;
    const console = make_console(context, playing.path, &linking) catch |failure| {
        context.err.print("kreate: can't play '{s}': {t}\n", .{ playing.path, failure }) catch {};
        return .failed;
    };
    const area = start_area(context, playing, console.runner.story) orelse return .failed;
    // An output that is closed ends the session.
    run_session(context, console, area, seed) catch return .failed;
    return .ok;
}

/// A console on a fresh story of the files at `path`.
pub fn make_console(
    context: *const Context,
    path: []const u8,
    linking: *const kreate.Linking,
) !*Console {
    const arena = context.arena;
    const linked = linking.linked.?;
    const story_bytes: usize = @intCast(Story.memory_bytes(linked));
    const story = try arena.create(Story);
    const console = try arena.create(Console);
    console.init(.{
        .story = story,
        .fields = try kreate.krtest_check.fields_of(arena, linking),
        .folder = .of(context.io, context.cwd, path, arena),
        // A save holds less than the story's memory.
        .saved = try arena.alloc(u8, story_bytes),
        .out = context.out,
    });
    const story_memory = try arena.alignedAlloc(u8, alignment, story_bytes);
    story.* = try .init(linked, story_memory, console.runner.host());
    console.attach();
    return console;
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

fn run_session(
    context: *const Context,
    console: *Console,
    area: u32,
    seed: u32,
) Writer.Error!void {
    const out = context.out;
    const story = console.runner.story;
    try write_tags(story, out);
    try out.writeAll("A number picks an option, 'help' lists the commands.\n");
    var buffer: [Path.bytes_max + 16]u8 = undefined;
    var line: Writer = .fixed(&buffer);
    try line.print("seed {d}", .{seed});
    try out.print("{s}{s}\n", .{ prompt, line.buffered() });
    _ = try console.run_line(line.buffered());

    line = .fixed(&buffer);
    try line.writeAll("start ");
    const declaration = story.linked.tables.areas[area].declaration.to_int();
    const path: Path = .of(&story.linked.tree, declaration);
    try path.write(&story.linked.tree, &line);
    try out.print("{s}{s}\n", .{ prompt, line.buffered() });
    // Once a run was going, its end is the story's (§8.10.4), but an error isn't.
    var played = try console.run_line(line.buffered()) == .acted;
    var ended = false;
    // Until the reader leaves, or the input ends.
    while (true) {
        played = played or !story.idle();
        if (played and !ended and story.idle()) {
            ended = true;
            if (console.runner.failures == 0) try out.writeAll(
                "The story has ended. 'start' and 'send' play on, 'quit' leaves.\n",
            );
        }
        try out.writeAll(prompt);
        try out.flush();
        const typed = read_line(context) orelse {
            try out.writeAll("\n");
            return;
        };
        if (!context.in_is_terminal) try out.print("{s}\n", .{typed});
        if (std.mem.eql(u8, typed, "quit")) return;
        if (std.mem.eql(u8, typed, "help")) {
            try out.writeAll(help);
            continue;
        }
        _ = try console.run_line(pick_line(typed, &buffer));
    }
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

/// `pick N` for a number alone, in `buffer`; any other line as it is.
fn pick_line(typed: []const u8, buffer: []u8) []const u8 {
    if (typed.len == 0 or typed.len > 10) return typed;
    for (typed) |byte| {
        if (!std.ascii.isDigit(byte)) return typed;
    }
    return std.fmt.bufPrint(buffer, "pick {s}", .{typed}) catch unreachable;
}
