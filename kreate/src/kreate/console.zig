//! The console (spec §11.4.3), which `kreate play` and a dev build share: a line of text in,
//! one command of §11.2.3 that acts run on a story that plays, and what it did written out.
//! A line is read, checked and run by the code that runs a story test, and what comes is
//! written as a test would expect it: `hollis: (warm) | Welcome.`, `call pay(3)`, `ended`.
//! A menu's options stand one a line, by the number `pick` takes.
//!
//! A line that doesn't read, names something the story lacks or is refused says why, and the
//! story plays on. `save-test NAME` writes the session as a story test (console_record.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const console_record = @import("console_record.zig");
const krtest_read = @import("krtest_read.zig");
const krtest_check = @import("krtest_check.zig");
const krtest_run = @import("krtest_run.zig");
const krtest_expect = @import("krtest_expect.zig");
const krtest_write = @import("krtest_write.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Action = krtest_read.Action;
const Writer = std.Io.Writer;
const Path = compiler.story_state_keys.Path;
const none = std.math.maxInt(u32);

/// The most bytes in the name of a test that `save-test` writes.
const test_name_bytes_max = 64;
/// What a command says went wrong, at most.
const messages_bytes_max = 16 * 1024;

pub const Options = struct {
    /// The story the console plays, which `Runner.host` may be the host of: it is made after
    /// the console, and before the console's first line.
    story: *Story,
    /// The settings each item's event carries (`krtest_check.fields_of`).
    fields: []const compiler.story_event_data.Field,
    folder: krtest_run.Folder,
    /// Holds the last `save`: `Story.memory_bytes` are enough.
    saved: []u8,
    out: *Writer,
};

/// What came of a line.
pub const Did = enum {
    /// It was blank, or a comment.
    nothing,
    acted,
    /// It didn't read, check or run: the story is as it was.
    refused,
};

/// It is large, and its story's host points at it: a caller makes it in place, once.
pub const Console = struct {
    runner: krtest_run.Runner,
    script: krtest_read.Script,
    transcript: krtest_run.Transcript,
    fields: []const compiler.story_event_data.Field,
    out: *Writer,
    recording: console_record.Recording,
    /// What a check or a run says, written after the lines that came before it.
    messages: Writer,
    messages_buffer: [messages_bytes_max]u8,

    pub fn init(console: *Console, options: Options) void {
        console.script = .{};
        console.transcript = .{};
        console.transcript.clear();
        console.fields = options.fields;
        console.out = options.out;
        console.recording = .{};
        console.messages = .fixed(&console.messages_buffer);
        console.runner = .{
            .story = options.story,
            .path = null,
            .writer = &console.messages,
            .transcript = &console.transcript,
            .saved = options.saved,
            .folder = options.folder,
        };
    }

    /// Runs the command `line` and the steps it starts, and writes what it did, `ok` when
    /// there is nothing to say.
    pub fn run_line(console: *Console, line: []const u8) Writer.Error!Did {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (test_name(trimmed)) |name| return console.save_test(name);
        const script = &console.script;
        const runner = &console.runner;
        const mark = krtest_read.mark_of(script);
        const action = krtest_read.read_one(script, line) orelse {
            krtest_read.release(script, mark);
            for (script.failures()) |failure| {
                try console.out.print("column {d}: {s}\n", .{ failure.column, failure.message });
            }
            return if (script.failures().len == 0) .nothing else .refused;
        };
        // A result `set` fixed is read as long as the story plays.
        const keeps = action == .set and
            krtest_run.find_function(runner.story, action.set.path) != null;
        defer if (!keeps) krtest_read.release(script, mark);
        if (!action.acts()) {
            try console.out.writeAll("'expect' checks a story test: a console only acts\n");
            return .refused;
        }
        if (!console.checks(action)) {
            try console.write_messages();
            return .refused;
        }
        const state = runner.story.state_hash() catch null;
        console.recording.begin(runner.story, trimmed, action);
        console.transcript.clear();
        runner.failures = 0;
        krtest_run.act(runner, .{ .line = 1, .action = action });
        const refused = runner.failures > 0;
        const steps = krtest_run.advance(runner, 1);
        const offers = switch (action) {
            .set, .data, .load => !refused,
            // A bark collects a menu that waits again (§8.8.7).
            .send => console.transcript.sent == .barked,
            else => false,
        };
        console.record(refused, steps > 0 or offers, state);
        try console.write_done(steps > 0 or offers);
        return if (refused) .refused else .acted;
    }

    /// Records the command that ran, which a menu came of if it was `offered`; `state` is the
    /// hash of the story's state before it.
    fn record(console: *Console, refused: bool, offered: bool, state: ?u64) void {
        const story = console.runner.story;
        const recording = &console.recording;
        const transcript = &console.transcript;
        if (refused) {
            recording.drop();
            // Refused as it began, it left everything as it was; an error on its way didn't.
            const same = transcript.lines_count + transcript.moments_count == 0 and
                state == story.state_hash() catch null;
            if (!same) recording.spoil(.story_error);
            return;
        }
        if (console.runner.failures > 0) return recording.spoil(.story_error);
        recording.finish(&.{
            .story = story,
            .transcript = transcript,
            .waiting_call = console.waiting_call(),
            .menu = offered,
        });
    }

    /// Writes the session so far as `tests/NAME.krtest`, unless a test of the name is there.
    fn save_test(console: *Console, name: []const u8) Writer.Error!Did {
        const out = console.out;
        if (name.len == 0 or name.len > test_name_bytes_max or !is_test_name(name)) {
            try out.print("'save-test NAME' takes a name of letters, digits, '_' and '-', " ++
                "{d} at most\n", .{test_name_bytes_max});
            return .refused;
        }
        const session = console.session_text() catch |failure| {
            const why = switch (failure) {
                error.Spoiled => console.recording.spoiled.?.message(),
                error.Empty => "nothing was done yet",
                error.OutOfMemory => "no memory to check it",
            };
            try out.print("not saved: {s}\n", .{why});
            return .refused;
        };
        console.write_test(name, session) catch |failure| {
            if (failure == error.PathAlreadyExists) {
                try out.print("not saved: 'tests/{s}.krtest' is there already\n", .{name});
            } else {
                try out.print("can't write 'tests/{s}.krtest': {t}\n", .{ name, failure });
            }
            return .refused;
        };
        try out.print("saved tests/{s}.krtest\n", .{name});
        return .acted;
    }

    /// The commands since the story was fresh and what they did, as a story test that
    /// passes, or why there is none.
    pub fn session_text(
        console: *Console,
    ) (error{ Spoiled, Empty } || std.mem.Allocator.Error)![]const u8 {
        const recording = &console.recording;
        if (recording.spoiled != null) return error.Spoiled;
        if (recording.count == 0) return error.Empty;
        // It holds what a test may, its commands and titles too, if it reads.
        const allocator = console.runner.folder.allocator;
        const script = try allocator.create(krtest_read.Script);
        defer allocator.destroy(script);
        krtest_read.read(script, recording.text());
        if (script.failures().len > 0) {
            recording.spoil(.too_long);
            return error.Spoiled;
        }
        return recording.text();
    }

    fn write_test(console: *Console, name: []const u8, session: []const u8) !void {
        assert(session.len > 0);
        const folder = &console.runner.folder;
        var directory = try folder.directory.openDir(folder.io, folder.path, .{});
        defer directory.close(folder.io);
        try directory.createDirPath(folder.io, "tests");
        var buffer: [test_name_bytes_max + 16]u8 = undefined;
        const path = std.fmt.bufPrint(&buffer, "tests/{s}.krtest", .{name}) catch unreachable;
        const file = try directory.createFile(folder.io, path, .{ .exclusive = true });
        defer file.close(folder.io);
        var file_buffer: [4096]u8 = undefined;
        var file_writer = file.writerStreaming(folder.io, &file_buffer);
        const writer = &file_writer.interface;
        try writer.print("// {s}.krtest: a session saved with save-test (spec §11.4.3).\n", .{
            name,
        });
        try writer.writeAll("\n");
        // The last command's blank line stands before no other.
        try writer.print("{s}\n", .{std.mem.trimEnd(u8, session, "\n")});
        try writer.flush();
    }

    /// Plays the steps of a run the host started, and writes them as `run_line` does.
    pub fn play_on(console: *Console) Writer.Error!void {
        console.recording.spoil(.host_acted);
        console.transcript.clear();
        const steps = krtest_run.advance(&console.runner, 1);
        try console.write_done(steps > 0);
    }

    fn checks(console: *Console, action: Action) bool {
        var checking: krtest_check.Checking = .{
            .story = console.runner.story,
            .fields = console.fields,
            .path = null,
            .writer = &console.messages,
        };
        krtest_check.check_command(&checking, .{ .line = 1, .action = action });
        return checking.problems == 0;
    }

    /// Writes what the command did: its event's result, the lines with the calls and ends
    /// between them, what went wrong, and what waits if it is `offered` anew.
    fn write_done(console: *Console, offered: bool) Writer.Error!void {
        const transcript = &console.transcript;
        const story = console.runner.story;
        const out = console.out;
        var silent = transcript.lines_count + transcript.moments_count == 0;
        if (console.messages.end > 0) silent = false;
        if (transcript.sent) |sent| {
            if (sent != .busy and sent != .unknown) {
                try out.print("{t}\n", .{sent});
                silent = false;
            }
        }
        try console.write_transcript();
        if (transcript.full) {
            silent = false;
            try out.writeAll("more came than the console keeps\n");
        }
        try console.write_messages();
        if (offered and story.run.use_waiting and transcript.calls_count == 0) {
            silent = false;
            const use = story.waiting_use().?;
            const arguments = use.arguments;
            try krtest_write.write_call(story, out, "wait", use.routine, arguments, use.heap);
            try out.writeAll("\n");
        }
        if (offered and story.run.waiting) {
            silent = false;
            try write_menu(story, out);
        }
        if (silent) try out.writeAll("ok\n");
    }

    fn write_messages(console: *Console) Writer.Error!void {
        try console.out.writeAll(console.messages.buffered());
        console.messages.end = 0;
    }

    fn write_transcript(console: *Console) Writer.Error!void {
        const transcript = &console.transcript;
        const story = console.runner.story;
        const moments = transcript.moments[0..transcript.moments_count];
        var next: u32 = 0;
        for (transcript.lines[0..transcript.lines_count], 0..) |line, place| {
            while (next < moments.len and moments[next].lines_before <= place) : (next += 1) {
                try console.write_moment(moments[next]);
            }
            var buffer: [Path.bytes_max]u8 = undefined;
            const speaker = krtest_expect.speaker_path(story, line.speaker, &buffer);
            try krtest_expect.write_printed(console.out, speaker, line);
            try console.out.writeAll("\n");
        }
        for (moments[next..]) |moment| try console.write_moment(moment);
    }

    fn write_moment(console: *Console, moment: krtest_run.Moment) Writer.Error!void {
        const story = console.runner.story;
        const out = console.out;
        switch (moment.what) {
            .call => |place| {
                const transcript = &console.transcript;
                const called = transcript.calls[place];
                const verb = if (console.waiting_call() == place) "wait" else "call";
                const heap = &transcript.heap;
                const arguments = called.arguments;
                try krtest_write.write_call(story, out, verb, called.routine, arguments, heap);
                try out.writeAll("\n");
            },
            .ended => |ran_out| {
                const area = ran_out orelse return out.writeAll("ended\n");
                const declaration = story.linked.tables.areas[area].declaration.to_int();
                try out.writeAll("ended: nothing left in ");
                try krtest_write.write_path(story, out, declaration);
                try out.writeAll("\n");
            },
        }
    }

    /// The transcript's call the run waits on: the last of its routine.
    fn waiting_call(console: *const Console) ?u32 {
        const use = console.runner.story.waiting_use() orelse return null;
        const transcript = &console.transcript;
        var place = transcript.calls_count;
        while (place > 0) {
            place -= 1;
            if (transcript.calls[place].routine == use.routine) return place;
        }
        return null;
    }
};

/// The name after `save-test`, empty without one, or null for another line.
fn test_name(line: []const u8) ?[]const u8 {
    const verb = "save-test";
    if (!std.mem.startsWith(u8, line, verb)) return null;
    const rest = line[verb.len..];
    if (rest.len > 0 and rest[0] != ' ') return null;
    return std.mem.trim(u8, rest, " ");
}

fn is_test_name(name: []const u8) bool {
    for (name) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '-') return false;
    }
    return true;
}

/// The options of the menu that waits, `  1 "Buy"`, `~` before a greyed one's title.
fn write_menu(story: *const Story, out: *Writer) Writer.Error!void {
    const menu = &story.run.menu;
    for (story.offered(), 1..) |option, number| {
        try out.print("  {d} {s}", .{ number, if (option.available) "" else "~" });
        try krtest_write.write_text(out, menu.text_of(menu.lines[option.title].text));
        try out.writeAll("\n");
    }
}
