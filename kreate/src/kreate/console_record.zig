//! What a console's session did, kept as a story test (spec §11.4.3): each command that
//! acted, with an `expect` line for every line, menu and host call that came of it.
//! `save-test NAME` writes it as `tests/NAME.krtest`.
//!
//! The test is written as the session goes, in a fixed buffer. A session a test can't
//! repeat, one whose story met an error, say, is spoiled: it plays on, and saving it says
//! why it can't be saved.

const std = @import("std");
const assert = std.debug.assert;
const krtest_read = @import("krtest_read.zig");
const krtest_run = @import("krtest_run.zig");
const krtest_expect = @import("krtest_expect.zig");
const krtest_write = @import("krtest_write.zig");
const compiler = @import("compiler");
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
/// Where a menu's list wraps.
const columns_max = 98;

/// Why a session can't be saved.
pub const Spoiled = enum {
    story_error,
    full,
    too_long,
    host_acted,

    pub fn message(spoiled: Spoiled) []const u8 {
        return switch (spoiled) {
            .story_error => "the story met an error, and a story test fails at one",
            .full => "a command printed more than the console keeps",
            .too_long => "the session is longer than a story test may be",
            .host_acted => "the game acted on the story itself",
        };
    }
};

/// What a command did, as the console knows it.
pub const Done = struct {
    story: *const Story,
    transcript: *const Transcript,
    /// The transcript's call the run waits on, made by this command.
    waiting_call: ?u32,
    /// Whether a menu came of it.
    menu: bool,
};

pub const Recording = struct {
    bytes: [bytes_max]u8 = undefined,
    count: u32 = 0,
    /// Where the command that runs begins.
    start: u32 = 0,
    spoiled: ?Spoiled = null,

    pub fn text(recording: *const Recording) []const u8 {
        return recording.bytes[0..recording.count];
    }

    pub fn spoil(recording: *Recording, why: Spoiled) void {
        // The first reason stands.
        if (recording.spoiled == null) recording.spoiled = why;
    }

    /// Notes the command `line`, of action `action`, before it runs: a pick by number by
    /// its option's title, where no other option of the menu has it.
    pub fn begin(
        recording: *Recording,
        story: *const Story,
        line: []const u8,
        action: krtest_read.Action,
    ) void {
        assert(line.len > 0 and std.mem.indexOfScalar(u8, line, '\n') == null);
        recording.start = recording.count;
        if (action == .pick_number) {
            if (only_title(story, action.pick_number)) |title| {
                var buffer: [krtest_read.line_bytes_max]u8 = undefined;
                var writer: Writer = .fixed(&buffer);
                if (write_pick(&writer, title)) |_| {
                    return recording.add_line(writer.buffered());
                } else |_| {}
            }
        }
        recording.add_line(line);
    }

    /// Forgets the command that began: it was refused.
    pub fn drop(recording: *Recording) void {
        assert(recording.start <= recording.count);
        recording.count = recording.start;
    }

    /// Notes what the command that began did.
    pub fn finish(recording: *Recording, done: *const Done) void {
        if (done.transcript.full) return recording.spoil(.full);
        const whole = recording.add_transcript(done);
        if (done.menu and done.story.run.waiting) recording.add_menu(done.story);
        const transcript = done.transcript;
        const ended = for (transcript.moments[0..transcript.moments_count]) |moment| {
            if (moment.what == .ended) break true;
        } else false;
        // It also says that every line was read.
        if (ended and whole and done.story.idle()) recording.add_line("expect ended");
        // The commands stand apart.
        recording.add_line("");
    }

    /// The lines and the calls in the order they came; whether every line is there.
    fn add_transcript(recording: *Recording, done: *const Done) bool {
        const transcript = done.transcript;
        const moments = transcript.moments[0..transcript.moments_count];
        var next: u32 = 0;
        var lines_whole = true;
        var calls_whole = true;
        for (0..transcript.lines_count + 1) |place| {
            while (next < moments.len and moments[next].lines_before <= place) : (next += 1) {
                if (moments[next].what != .call or !calls_whole) continue;
                calls_whole = recording.add_call(done, moments[next].what.call);
            }
            if (place == transcript.lines_count or !lines_whole) continue;
            lines_whole = recording.add_printed(done.story, transcript.lines[place]);
        }
        return lines_whole;
    }

    /// `expect` for a printed line: false when a test can't name it, and then the lines
    /// after it can't be checked either.
    fn add_printed(
        recording: *Recording,
        story: *const Story,
        printed: krtest_run.Printed,
    ) bool {
        var path_buffer: [Path.bytes_max]u8 = undefined;
        const speaker = krtest_expect.speaker_path(story, printed.speaker, &path_buffer);
        var buffer: [krtest_read.line_bytes_max]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        const fits = if (write_printed(&writer, speaker, printed)) |_| true else |_| false;
        if (fits and is_one_line(writer.buffered())) {
            // The space a glued line ends with (§9.3.1).
            recording.add_line(std.mem.trimEnd(u8, writer.buffered(), " "));
            return true;
        }
        if (speaker.len > 0 and printed.tone.len > 0) {
            writer = .fixed(&buffer);
            writer.print("expect {s}: ({s})", .{ speaker, printed.tone }) catch unreachable;
            recording.add_line(writer.buffered());
            return true;
        }
        recording.add_line(line_unwritable);
        return false;
    }

    /// `expect call`, or `expect wait` for the call the run waits on: false when a test
    /// can't name it, and then the calls after it can't be checked either.
    fn add_call(recording: *Recording, done: *const Done, place: u32) bool {
        const called = done.transcript.calls[place];
        const verb = if (done.waiting_call == place) "expect wait" else "expect call";
        var buffer: [krtest_read.line_bytes_max]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        const heap = &done.transcript.heap;
        const written = krtest_write.write_call(
            done.story,
            &writer,
            verb,
            called.routine,
            called.arguments,
            heap,
        );
        const fits = if (written) |_| true else |_| false;
        if (fits and is_one_line(writer.buffered())) {
            recording.add_line(writer.buffered());
            return true;
        }
        recording.add_line(call_unwritable);
        return false;
    }

    /// `expect options:` with the menu that waits.
    fn add_menu(recording: *Recording, story: *const Story) void {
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

    fn add_line(recording: *Recording, line: []const u8) void {
        assert(is_one_line(line));
        recording.add(line);
        recording.add("\n");
    }

    fn add(recording: *Recording, bytes: []const u8) void {
        if (bytes.len > recording.bytes.len - recording.count) return recording.spoil(.too_long);
        @memcpy(recording.bytes[recording.count..][0..bytes.len], bytes);
        recording.count += @intCast(bytes.len);
    }
};

/// The title of option `number` of the menu, from 1, if no other option has it.
fn only_title(story: *const Story, number: u32) ?[]const u8 {
    assert(number >= 1);
    const offered = story.offered();
    if (number > offered.len) return null;
    const menu = &story.run.menu;
    const title = menu.text_of(menu.lines[offered[number - 1].title].text);
    for (offered, 1..) |option, other| {
        if (other == number) continue;
        if (std.mem.eql(u8, title, menu.text_of(menu.lines[option.title].text))) return null;
    }
    return if (is_one_line(title)) title else null;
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

fn is_one_line(bytes: []const u8) bool {
    return std.mem.indexOfScalar(u8, bytes, '\n') == null;
}
