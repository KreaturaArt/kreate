//! The console (spec §11.4.3), which `kreate play` and a dev build share: a line of text in,
//! one command of §11.2.3 that acts run on a story that plays, and what it did written out.
//! A line is read, checked and run by the code that runs a story test, and what comes is
//! written as a test would expect it: `hollis: (warm) | Welcome.`, `call pay(3)`, `ended`.
//! A menu's options stand one a line, by the number `pick` takes.
//!
//! A line that doesn't read, names something the story lacks or is refused says why, and the
//! story plays on.

const std = @import("std");
const assert = std.debug.assert;
const runtime = @import("runtime");
const compiler = @import("compiler");
const limits = @import("core").limits;
const krtest_read = @import("krtest_read.zig");
const krtest_check = @import("krtest_check.zig");
const krtest_run = @import("krtest_run.zig");
const krtest_expect = @import("krtest_expect.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Action = krtest_read.Action;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Writer = std.Io.Writer;
const Path = compiler.story_state_keys.Path;
const none = std.math.maxInt(u32);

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
    /// What a check or a run says, written after the lines that came before it.
    messages: Writer,
    messages_buffer: [messages_bytes_max]u8,

    pub fn init(console: *Console, options: Options) void {
        console.script = .{};
        console.transcript = .{};
        console.transcript.clear();
        console.fields = options.fields;
        console.out = options.out;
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
        try console.write_done(steps > 0 or offers);
        return if (refused) .refused else .acted;
    }

    /// Plays the steps of a run the host started, and writes them as `run_line` does.
    pub fn play_on(console: *Console) Writer.Error!void {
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
            try write_call(story, out, "wait", use.routine, use.arguments, use.heap);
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
                try write_call(story, out, verb, called.routine, called.arguments, heap);
            },
            .ended => |ran_out| {
                const area = ran_out orelse return out.writeAll("ended\n");
                const declaration = story.linked.tables.areas[area].declaration.to_int();
                try out.writeAll("ended: nothing left in ");
                try write_path(story, out, declaration);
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

/// The options of the menu that waits, `  1 "Buy"`, `~` before a greyed one's title.
fn write_menu(story: *const Story, out: *Writer) Writer.Error!void {
    const menu = &story.run.menu;
    for (story.offered(), 1..) |option, number| {
        try out.print("  {d} {s}", .{ number, if (option.available) "" else "~" });
        try write_text(out, menu.text_of(menu.lines[option.title].text));
        try out.writeAll("\n");
    }
}

/// `call pay(3, .hare, "Hollis")`, its arguments as a story test writes them.
fn write_call(
    story: *const Story,
    out: *Writer,
    verb: []const u8,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) Writer.Error!void {
    try out.print("{s} ", .{verb});
    try write_path(story, out, story.linked.tables.routines[routine].declaration.to_int());
    try out.writeAll("(");
    for (arguments, 0..) |argument, place| {
        if (place > 0) try out.writeAll(", ");
        try write_value(story, out, argument, heap);
    }
    try out.writeAll(")\n");
}

fn write_path(story: *const Story, out: *Writer, declaration: u32) Writer.Error!void {
    const path: Path = .of(&story.linked.tree, declaration);
    try path.write(&story.linked.tree, out);
}

/// A value as a story test's literal; a set of several items, which has none, in brackets.
fn write_value(
    story: *const Story,
    out: *Writer,
    value: Value,
    heap: *const Heap,
) Writer.Error!void {
    if (value == .text) return write_text(out, heap.text_bytes(value.text));
    var buffer: [limits.text_value_bytes_max + 64]u8 = undefined;
    var printed: Writer = .fixed(&buffer);
    krtest_expect.write_value(story, &printed, value, heap) catch
        return out.writeAll("...");
    if (value != .set) return out.writeAll(printed.buffered());
    const single = std.mem.indexOf(u8, printed.buffered(), ", ") == null;
    if (single and printed.end > 0) return out.print(".{s}", .{printed.buffered()});
    try out.writeAll("[");
    var items = std.mem.splitSequence(u8, printed.buffered(), ", ");
    var written: u32 = 0;
    while (items.next()) |item| {
        if (item.len == 0) break;
        try out.print("{s}.{s}", .{ if (written == 0) "" else ", ", item });
        written += 1;
    }
    try out.writeAll("]");
}

/// `text` in quotes, escaped as a story test reads it.
fn write_text(out: *Writer, text: []const u8) Writer.Error!void {
    try out.writeAll("\"");
    for (text) |byte| {
        if (byte == '"' or byte == '\\') try out.writeAll("\\");
        try out.writeByte(byte);
    }
    try out.writeAll("\"");
}
