//! What a console's session did, kept as a story test (spec §11.4.3): each command that
//! acted, with an `expect` line for every line, menu and host call that came of it.
//! `save-test NAME` writes it as `tests/NAME.krtest`.
//!
//! The test is written as the session goes, in fixed buffers. What a game does between two
//! steps of a run is written once the run waits or ends, where a story test can do it. What
//! its extern functions gave stands as `set` lines before the command that read it. A
//! session a test can't repeat, one whose story met an error, say, is spoiled: it plays on,
//! and saving it says why it can't be saved.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const krtest_read = @import("krtest_read.zig");
const krtest_run = @import("krtest_run.zig");
const krtest_expect = @import("krtest_expect.zig");
const krtest_write = @import("krtest_write.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Transcript = krtest_run.Transcript;
const Path = compiler.story_state_keys.Path;
const Writer = std.Io.Writer;

/// What stands for what a test can't check: a line break, or more than a command holds.
const line_unwritable = "// Unchecked from here on: a line with a break in it, or a very long one.";
const call_unwritable = "// Unchecked from here on: a call with a break in it, or a very long one.";
const menu_unwritable = "// Unchecked: a menu with a break in it, or a very long one.";
/// A session's bytes: a file's most, less the comment that goes before them.
const bytes_max = krtest_read.source_bytes_max - 256;
const deferred_bytes_max = 64 * 1024;
/// Where a menu's list wraps.
const columns_max = 98;

/// Why a session can't be saved.
pub const Spoiled = enum {
    story_error,
    full,
    too_long,
    game_loaded,
    began_within,

    pub fn message(spoiled: Spoiled) []const u8 {
        return switch (spoiled) {
            .story_error => "the story met an error, and a story test fails at one",
            .full => "a command printed more than the console keeps",
            .too_long => "the session is longer than a story test may be",
            .game_loaded => "the game loaded a save, whose state a story test can't set",
            .began_within => "the console joined within a run",
        };
    }
};

pub const Recording = struct {
    bytes: [bytes_max]u8 = undefined,
    count: u32 = 0,
    /// Where the last command begins.
    command_start: u32 = 0,
    /// What was done between two steps of the run that the last command started.
    deferred: [deferred_bytes_max]u8 = undefined,
    deferred_count: u32 = 0,
    /// Whether what is added goes there.
    defers: bool = false,
    given: Given = .{},
    /// Whether each line and call since the last command is there: a check reads them in
    /// order, so none after one that a test can't name.
    lines_whole: bool = true,
    calls_whole: bool = true,
    /// A run ended since the last command.
    ended: bool = false,
    spoiled: ?Spoiled = null,

    pub fn spoil(recording: *Recording, why: Spoiled) void {
        // The first reason stands.
        if (recording.spoiled == null) recording.spoiled = why;
    }

    /// Notes the command `line`; `settled` says whether the run waited or was over before it.
    pub fn command(recording: *Recording, line: []const u8, settled: bool) void {
        assert(line.len > 0);
        recording.defers = !settled;
        if (settled) {
            recording.command_start = recording.count;
            recording.lines_whole = true;
            recording.calls_whole = true;
            recording.ended = false;
        }
        // The commands stand apart.
        recording.add("\n");
        recording.add_line(line);
    }

    /// Notes what the game did that no command of a story test does.
    pub fn remark(recording: *Recording, comptime format: []const u8, arguments: anytype) void {
        var buffer: [512]u8 = undefined;
        const line = std.fmt.bufPrint(&buffer, "// The game " ++ format, arguments) catch
            "// The game did what a story test can't.";
        recording.add_line(if (is_one_line(line)) line else "// The game set a text.");
    }

    /// The last command's steps are played, or what it did at once is noted.
    pub fn settle(recording: *Recording, story: *const Story, menu: bool) void {
        recording.defers = false;
        if (menu and story.run.waiting) recording.add_menu(story);
        // It also says that every line was read.
        if (recording.ended and recording.lines_whole and story.idle()) {
            recording.add_line("expect ended");
        }
        recording.ended = false;
        recording.insert_given();
        if (recording.deferred_count == 0) return;
        recording.command_start = recording.count;
        recording.add(recording.deferred[0..recording.deferred_count]);
        recording.deferred_count = 0;
    }

    /// The lines and the calls in the order they came; `waiting_call` is the transcript's
    /// call the run waits on.
    pub fn add_transcript(
        recording: *Recording,
        story: *const Story,
        transcript: *const Transcript,
        waiting_call: ?u32,
    ) void {
        if (transcript.full) return recording.spoil(.full);
        const moments = transcript.moments[0..transcript.moments_count];
        var next: u32 = 0;
        for (0..transcript.lines_count + 1) |place| {
            while (next < moments.len and moments[next].lines_before <= place) : (next += 1) {
                switch (moments[next].what) {
                    .ended => recording.ended = true,
                    .call => |call| if (recording.calls_whole) {
                        const verb = if (waiting_call == call) "expect wait" else "expect call";
                        recording.add_call(story, transcript, call, verb);
                    },
                }
            }
            if (place == transcript.lines_count or !recording.lines_whole) continue;
            recording.add_printed(story, transcript.lines[place]);
        }
    }

    /// `expect` for a printed line.
    fn add_printed(
        recording: *Recording,
        story: *const Story,
        printed: krtest_run.Printed,
    ) void {
        var path_buffer: [Path.bytes_max]u8 = undefined;
        const speaker = krtest_expect.speaker_path(story, printed.speaker, &path_buffer);
        var buffer: [krtest_read.line_bytes_max]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        const fits = if (write_printed(&writer, speaker, printed)) |_| true else |_| false;
        if (fits and is_one_line(writer.buffered())) {
            // The space a glued line ends with (§9.3.1).
            return recording.add_line(std.mem.trimEnd(u8, writer.buffered(), " "));
        }
        if (speaker.len > 0 and printed.tone.len > 0) {
            writer = .fixed(&buffer);
            writer.print("expect {s}: ({s})", .{ speaker, printed.tone }) catch unreachable;
            return recording.add_line(writer.buffered());
        }
        recording.lines_whole = false;
        recording.add_line(line_unwritable);
    }

    fn add_call(
        recording: *Recording,
        story: *const Story,
        transcript: *const Transcript,
        place: u32,
        verb: []const u8,
    ) void {
        const called = transcript.calls[place];
        const routine = called.routine;
        const heap = &transcript.heap;
        var buffer: [krtest_read.line_bytes_max]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        const written =
            krtest_write.write_call(story, &writer, verb, routine, called.arguments, heap);
        const fits = if (written) |_| true else |_| false;
        if (fits and is_one_line(writer.buffered())) return recording.add_line(writer.buffered());
        recording.calls_whole = false;
        recording.add_line(call_unwritable);
    }

    /// `expect options:` with the menu that waits.
    fn add_menu(recording: *Recording, story: *const Story) void {
        assert(!recording.defers);
        const menu = &story.run.menu;
        const start = recording.count;
        const head = "expect options:";
        recording.add(head);
        var column: u64 = head.len;
        // The length of the command with its lines joined.
        var length: u64 = head.len;
        for (story.offered(), 0..) |option, place| {
            var buffer: [krtest_read.line_bytes_max]u8 = undefined;
            var writer: Writer = .fixed(&buffer);
            const title = menu.text_of(menu.lines[option.title].text);
            const greyed = !option.available;
            const fits = if (write_title(&writer, title, greyed)) |_| true else |_| false;
            const written = writer.buffered();
            length += written.len + 2;
            if (!fits or !is_one_line(written) or length > krtest_read.line_bytes_max) {
                recording.count = start;
                return recording.add_line(menu_unwritable);
            }
            if (place > 0) recording.add(",");
            if (place > 0 and column + written.len + 2 > columns_max) {
                recording.add("\n   ");
                column = 3;
            }
            recording.add(" ");
            recording.add(written);
            column += written.len + 2;
        }
        recording.add("\n");
    }

    /// The `set` lines of what the extern functions gave the last command, before it.
    fn insert_given(recording: *Recording) void {
        var buffer: [16 * 1024]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        // They stand apart from the command before.
        writer.writeAll("\n") catch unreachable;
        recording.given.write_new(&writer) catch return recording.spoil(.too_long);
        const lines = writer.buffered();
        if (lines.len == 1) return;
        const start = recording.command_start;
        if (lines.len > recording.bytes.len - recording.count) return recording.spoil(.too_long);
        const count: u32 = @intCast(lines.len);
        const after = recording.bytes[start..recording.count];
        std.mem.copyBackwards(u8, recording.bytes[start + count ..][0..after.len], after);
        @memcpy(recording.bytes[start..][0..count], lines);
        recording.count += count;
    }

    fn add_line(recording: *Recording, line: []const u8) void {
        assert(is_one_line(line));
        recording.add(line);
        recording.add("\n");
    }

    fn add(recording: *Recording, bytes: []const u8) void {
        const buffer: []u8 = if (recording.defers) &recording.deferred else &recording.bytes;
        const count = if (recording.defers) &recording.deferred_count else &recording.count;
        if (bytes.len > buffer.len - count.*) return recording.spoil(.too_long);
        @memcpy(buffer[count.*..][0..bytes.len], bytes);
        count.* += @intCast(bytes.len);
    }
};

/// What a game's extern functions gave (§11.1.5), for each function with its arguments: a
/// story test's `set` gives the same.
pub const Given = struct {
    entries: [krtest_run.fixes_max]Entry = undefined,
    entries_count: u32 = 0,
    /// More functions and arguments than a test may fix, or longer ones than fit.
    dropped: bool = false,

    const text_bytes_max = 240;

    const Entry = struct {
        /// `affords(.pay)`, or `gold`.
        call: Text = .{},
        /// What the test's last `set` line gave, or is to give.
        value: Text = .{},
        /// The value the command read last, when it isn't `value`.
        later: Text = .{},
        /// `value` has no `set` line yet.
        new: bool = true,
        /// The command read it.
        read: bool = true,
        /// It gave `later` after `value` within the command.
        varied: bool = false,
    };

    const Text = struct {
        bytes: [text_bytes_max]u8 = undefined,
        count: u32 = 0,

        fn of(from: []const u8) Text {
            var text: Text = .{ .count = @intCast(from.len) };
            @memcpy(text.bytes[0..from.len], from);
            return text;
        }

        fn slice(text: *const Text) []const u8 {
            return text.bytes[0..text.count];
        }
    };

    /// Notes that `call`, a function with its arguments as `set` names it, gave `value`.
    pub fn note(given: *Given, call: []const u8, value: []const u8) void {
        const long = @max(call.len, value.len) > text_bytes_max;
        if (long or !is_one_line(call) or !is_one_line(value)) {
            given.dropped = true;
            return;
        }
        for (given.entries[0..given.entries_count]) |*entry| {
            if (!std.mem.eql(u8, entry.call.slice(), call)) continue;
            const last = if (entry.varied) &entry.later else &entry.value;
            if (!std.mem.eql(u8, last.slice(), value)) {
                if (entry.read) {
                    entry.varied = true;
                    entry.later = .of(value);
                } else {
                    entry.new = true;
                    entry.value = .of(value);
                }
            }
            entry.read = true;
            return;
        }
        if (given.entries_count == given.entries.len) {
            given.dropped = true;
            return;
        }
        given.entries[given.entries_count] = .{ .call = .of(call), .value = .of(value) };
        given.entries_count += 1;
    }

    /// The lines for what the last command read, and a new one begins.
    fn write_new(given: *Given, writer: *Writer) Writer.Error!void {
        for (given.entries[0..given.entries_count]) |*entry| {
            if (!entry.read) continue;
            if (entry.new) {
                try writer.print("set {s} = {s}\n", .{ entry.call.slice(), entry.value.slice() });
            }
            entry.new = false;
            entry.read = false;
            if (!entry.varied) continue;
            entry.varied = false;
            entry.new = true;
            entry.value = entry.later;
            try writer.print("// {s} gave {s} later in this command, which a test can't.\n", .{
                entry.call.slice(),
                entry.value.slice(),
            });
        }
        if (!given.dropped) return;
        given.dropped = false;
        try writer.writeAll("// An extern function gave what a test can't, or too many did.\n");
    }
};

/// `pick "TITLE"` for option `number` of the menu, from 1, in `buffer`, if no other option
/// has its title and a story test can name it.
pub fn pick_by_title(story: *const Story, number: u32, buffer: []u8) ?[]const u8 {
    assert(number >= 1);
    const offered = story.offered();
    if (number > offered.len) return null;
    const menu = &story.run.menu;
    const title = menu.text_of(menu.lines[offered[number - 1].title].text);
    for (offered, 1..) |option, other| {
        if (other == number) continue;
        if (std.mem.eql(u8, title, menu.text_of(menu.lines[option.title].text))) return null;
    }
    if (!is_one_line(title)) return null;
    var writer: Writer = .fixed(buffer);
    write_pick(&writer, title) catch return null;
    return writer.buffered();
}

fn write_pick(writer: *Writer, title: []const u8) Writer.Error!void {
    try writer.writeAll("pick ");
    try krtest_write.write_text(writer, title);
}

fn write_title(writer: *Writer, title: []const u8, greyed: bool) Writer.Error!void {
    if (greyed) try writer.writeAll("~");
    try krtest_write.write_text(writer, title);
}

fn write_printed(
    writer: *Writer,
    speaker: []const u8,
    printed: krtest_run.Printed,
) Writer.Error!void {
    try writer.writeAll("expect ");
    try krtest_expect.write_printed(writer, speaker, printed);
}

pub fn is_one_line(bytes: []const u8) bool {
    return std.mem.indexOfScalar(u8, bytes, '\n') == null;
}
