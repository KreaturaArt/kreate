//! The console (spec §11.4.3), which `kreate play` and a dev build share: a line of text in,
//! one command of §11.2.3 that acts run on a story that plays, and what it did written out.
//! A line is read, checked and run by the code that runs a story test, and what comes is
//! written as a test would expect it: `hollis: (warm) | Welcome.`, `call pay(3)`, `ended`.
//! A menu's options stand one a line, by the number `pick` takes.
//!
//! The console is the story's observer (observer.zig): what is done to the story and what
//! comes of it is written as it happens, whoever does it. In `kreate play` the console is
//! the story's host too and plays its steps; in a dev build the game does both, and its own
//! acts are written as `game: send enter(fair.gate)`.
//!
//! A line that doesn't read, names something the story lacks or is refused says why, and the
//! story plays on. `save-test NAME` writes the session as a story test (console_record.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const runtime = @import("runtime");
const console_record = @import("console_record.zig");
const events = @import("events.zig");
const expressions_module = @import("expressions.zig");
const krtest_read = @import("krtest_read.zig");
const krtest_check = @import("krtest_check.zig");
const krtest_run = @import("krtest_run.zig");
const krtest_expect = @import("krtest_expect.zig");
const krtest_write = @import("krtest_write.zig");
const languages = @import("languages.zig");
const Linking = @import("link.zig").Linking;
const output_module = @import("output.zig");
const page_module = @import("page.zig");
const session_module = @import("session.zig");
const observer = @import("observer.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Action = krtest_read.Action;
const Notice = observer.Notice;
const Writer = std.Io.Writer;
const Code = @import("core").languages.Code;
const Path = compiler.story_state_keys.Path;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);
const none = std.math.maxInt(u32);

/// The most bytes in the name of a test that `save-test` writes.
const test_name_bytes_max = 64;
/// What a command says went wrong, at most.
const messages_bytes_max = 16 * 1024;

/// The commands, as `help` lists them.
pub const help =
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
    \\  language CODE             print in another language, as 'language de'
    \\  seed N                    seed the random streams
    \\  print EXPRESSION          the value of an expression in the story as it stands
    \\  save, load                save the state, and load the last save
    \\  save-test NAME            write the session as the story test tests/NAME.krtest
    \\
;

/// Whether `line` is the number of an option alone, which picks it.
pub fn is_number(line: []const u8) bool {
    if (line.len == 0 or line.len > 10) return false;
    for (line) |byte| {
        if (!std.ascii.isDigit(byte)) return false;
    }
    return true;
}

/// The longest of `start_command`.
pub const start_command_bytes_max = "start ".len + Path.bytes_max;

/// The command that starts `story` where a stand-alone reader does (§8.2.1), or null for one
/// without an area to start in.
pub fn start_command(story: *const Story, buffer: *[start_command_bytes_max]u8) ?[]const u8 {
    const area = story.linked.start() orelse return null;
    return start_area_command(story, area, buffer);
}

/// The command that starts the area of this record.
pub fn start_area_command(
    story: *const Story,
    area: u32,
    buffer: *[start_command_bytes_max]u8,
) []const u8 {
    const declaration = story.linked.tables.areas[area].declaration.to_int();
    var line: Writer = .fixed(buffer);
    line.writeAll("start ") catch unreachable;
    // A path fits `Path.bytes_max`.
    krtest_write.write_path(story, &line, declaration) catch unreachable;
    assert(line.end > "start ".len);
    return line.buffered();
}

/// Who answers the story's externs and plays its steps.
pub const Plays = enum { console, game };

pub const Options = struct {
    /// The story the console plays, which `Runner.host` may be the host of: it is made after
    /// the console, and before `attach`.
    story: *Story,
    plays: Plays = .console,
    /// The settings each item's event carries (`krtest_check.fields_of`): without them, a
    /// setting is checked as its event is sent.
    fields: []const compiler.story_event_data.Field = &.{},
    folder: krtest_run.Folder,
    /// Holds the last `save`: `Story.memory_bytes` are enough.
    saved: []u8,
    /// Where `language` finds the packs of the story, and of the one a reload brings.
    packs: ?languages.PackSource = null,
    /// The link of the story, for `print`: null where a game has the story's image alone.
    linking: ?Linking = null,
    /// Keeps the commands that act, for a tool that can make the story anew and play them
    /// again (console_replay.zig).
    session: ?*session_module.Session = null,
    /// Keeps what is played as rows, for a tool that draws them.
    page: ?*page_module.Page = null,
    /// Is told of each command that acted.
    follower: ?Follower = null,
    out: *Writer,
};

/// A tool that adds something of its own below what a command played.
pub const Follower = struct {
    context: *anyopaque,
    /// The command's steps are played, in a session that is played again too. A turn moves the
    /// run (session.zig). It may read the story, and types nothing.
    acted: *const fn (context: *anyopaque, console: *Console, is_turn: bool) void,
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
    plays: Plays,
    script: krtest_read.Script,
    /// The lines, calls and ends of the step that plays.
    transcript: krtest_run.Transcript,
    fields: []const compiler.story_event_data.Field,
    session: ?*session_module.Session,
    page: ?*page_module.Page,
    follower: ?Follower,
    linking: ?Linking,
    /// What `print` evaluates, in memory of the folder's allocator.
    expressions: expressions_module.Expressions,
    out: *Writer,
    recording: console_record.Recording,
    /// What a check or a run says, written after the lines that came before it.
    messages: Writer,
    messages_buffer: [messages_bytes_max]u8,
    /// The command that runs, as a test writes it, while it acts on the story.
    typed: ?[]const u8,
    /// The language the story was in when the session began, or null for the source's: a
    /// saved test begins in it.
    language_first: ?Code,
    /// Whether the run waited or was over after the last notice.
    settled: bool,
    /// The event last sent barked.
    barked: bool,
    /// Something was written since the last line was typed.
    wrote: bool,
    /// Writing to `out` failed in a notice, which can't say so itself.
    write_failed: bool,

    pub fn init(console: *Console, options: Options) void {
        console.script = .{};
        console.transcript = .{};
        console.transcript.clear();
        console.fields = options.fields;
        console.session = options.session;
        console.page = options.page;
        console.follower = options.follower;
        console.linking = options.linking;
        console.expressions = .init(options.folder.allocator);
        console.out = options.out;
        console.plays = options.plays;
        console.messages = .fixed(&console.messages_buffer);
        console.runner = .{
            .story = options.story,
            .path = null,
            .writer = &console.messages,
            .transcript = &console.transcript,
            .saved = options.saved,
            .folder = options.folder,
            .packs = options.packs,
        };
        console.begin_session();
    }

    /// Frees what `print` took of the folder's allocator. The console may be made anew.
    pub fn deinit(console: *Console) void {
        console.expressions.deinit();
    }

    /// Follows the console's story, just made: a session begins.
    pub fn attach(console: *Console) void {
        const story = console.runner.story;
        story.observer = .{ .context = console, .observe = observe };
        console.runner.saved_count = null;
        console.begin_session();
        if (story.starting.pack) |pack| console.language_first = pack.parts.languages[0];
        console.settled = is_settled(story);
    }

    fn begin_session(console: *Console) void {
        console.recording = .{};
        console.typed = null;
        console.language_first = null;
        console.settled = true;
        console.barked = false;
        console.wrote = false;
        console.write_failed = false;
    }

    /// Runs the command `line`, and the steps it starts where the console plays them, and
    /// writes what it did, `ok` when there is nothing to say.
    pub fn run_line(console: *Console, line: []const u8) Writer.Error!Did {
        const runner = &console.runner;
        assert(runner.story.observer != null);
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (rest_after("save-test", trimmed)) |name| return console.save_test(name);
        if (rest_after("print", trimmed)) |text| {
            const column: u32 = @intCast(trimmed.len - text.len + 1);
            return console.print_value(text, column);
        }
        if (replays(trimmed)) {
            // `kreate play` takes them before.
            try console.out.writeAll("only 'kreate play' plays a session again: what a game " ++
                "did can't be undone\n");
            return .refused;
        }
        const script = &console.script;
        const mark = krtest_read.mark_of(script);
        var buffer: [32]u8 = undefined;
        const command = if (is_number(trimmed))
            std.fmt.bufPrint(&buffer, "pick {s}", .{trimmed}) catch unreachable
        else
            trimmed;
        const action = krtest_read.read_one(script, command) orelse {
            krtest_read.release(script, mark);
            for (script.failures()) |failure| {
                try console.out.print("column {d}: {s}\n", .{ failure.column, failure.message });
                console.remark(failure.message);
            }
            return if (script.failures().len == 0) .nothing else .refused;
        };
        // A result `set` fixed is read as long as the story plays.
        const fixes = action == .set and
            krtest_run.find_function(runner.story, action.set.path) != null;
        defer if (!fixes) krtest_read.release(script, mark);
        if (!action.acts()) {
            try console.out.writeAll("'expect' checks a story test: a console only acts\n");
            return .refused;
        }
        if (fixes and console.plays == .game) {
            try console.out.print("the game gives '{s}'\n", .{action.set.path});
            return .refused;
        }
        if (action == .data and console.plays == .game) {
            // The game keeps its own values of its data, which only it can replace.
            try console.out.writeAll("the game holds its data: save the file, and it reloads\n");
            return .refused;
        }
        if (!console.checks(action)) {
            try console.write_messages();
            return .refused;
        }
        return console.run_action(action, command);
    }

    fn run_action(console: *Console, action: Action, line: []const u8) Writer.Error!Did {
        const runner = &console.runner;
        const story = runner.story;
        const picked = session_module.picked_of(story, action);
        var pick_buffer: [krtest_read.line_bytes_max]u8 = undefined;
        const by_title = if (action == .pick_number)
            console_record.pick_by_title(story, action.pick_number, &pick_buffer)
        else
            null;
        console.wrote = false;
        console.barked = false;
        runner.failures = 0;
        console.typed = by_title orelse line;
        krtest_run.act(runner, .{ .line = 1, .action = action });
        const refused = runner.failures > 0;
        // An event that nobody answers changes nothing.
        const acted = !refused and runner.transcript.sent != .unanswered;
        if (acted) if (console.session) |session| session.note(story, action, line, picked);
        // One the story doesn't tell of: `save`, or an extern function's result.
        if (!refused) if (console.typed) |untold| {
            if (console.page) |page| page.add(.setting, null, &.{ .text = untold });
            console.recording.command(untold, console.settled);
            if (console.settled) console.settle(action == .set);
            if (console.settled and action == .set) try console.write_waiting();
        };
        console.typed = null;
        // The observer has written it.
        console.transcript.clear();
        try console.write_messages();
        if (!refused and console.plays == .console) try console.play_steps();
        if (acted) if (console.follower) |follower| {
            follower.acted(follower.context, console, session_module.Kind.of(action).is_turn());
        };
        if (console.write_failed) return error.WriteFailed;
        if (!console.wrote) try console.out.writeAll("ok\n");
        return if (refused) .refused else .acted;
    }

    /// Plays steps while the run neither idles nor waits, as a game would; the observer
    /// writes them.
    fn play_steps(console: *Console) Writer.Error!void {
        const runner = &console.runner;
        const story = runner.story;
        for (0..krtest_run.steps_per_command_max) |_| {
            if (is_settled(story)) return;
            _ = story.step() catch |failure| {
                krtest_run.report_error(runner, 1, failure);
                return console.write_messages();
            };
        }
        runner.fail(1, "the story played {d} steps and didn't wait or end", .{
            krtest_run.steps_per_command_max,
        });
        console.recording.spoil(.story_error);
        try console.write_messages();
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

    fn observe(context: *anyopaque, story: *Story, notice: Notice) void {
        const console: *Console = @ptrCast(@alignCast(context));
        assert(console.runner.story == story);
        console.take(notice) catch {
            console.write_failed = true;
        };
    }

    /// Writes and records what the story tells.
    fn take(console: *Console, notice: Notice) Writer.Error!void {
        const story = console.runner.story;
        const recording = &console.recording;
        switch (notice) {
            // The console's own host keeps them, and gives what a `set` fixed.
            .function => |call| if (console.plays == .game) console.note_given(call),
            .routine => |call| if (console.plays == .game) {
                const transcript = &console.transcript;
                krtest_run.keep_call(transcript, story, call.routine, call.arguments, call.heap);
            },
            .step => |step| try console.take_step(step),
            .failed => |failure| {
                krtest_run.keep_lines(&console.transcript, &story.run.output);
                try console.write_transcript(&story.run.output, .line, null);
                recording.spoil(.story_error);
                if (console.plays == .game and console.typed == null) {
                    krtest_run.report_error(&console.runner, 1, failure);
                    try console.write_messages();
                }
                console.settled = true;
            },
            .reload => {
                recording.remark("linked its story again here.", .{});
                if (console.plays == .game) try console.say("game: the story is linked again\n");
            },
            // What came of the event, the lines and the pick are told on their own.
            .passed, .skipped, .answered, .played, .taken => {},
            else => if (story.run.stepping) try console.take_within(notice) else {
                try console.take_act(notice);
            },
        }
    }

    /// What the host does from an extern routine, within the step: a test can't.
    fn take_within(console: *Console, notice: Notice) Writer.Error!void {
        var buffer: [krtest_read.line_bytes_max]u8 = undefined;
        var line: Writer = .fixed(&buffer);
        write_act(console.runner.story, notice, &line) catch {
            line.end = 0;
        };
        if (line.end == 0) line.print("{t}", .{notice}) catch unreachable;
        try console.say("game: ");
        try console.say(line.buffered());
        try console.say("\n");
        console.recording.remark("did this within the step: {s}", .{line.buffered()});
    }

    /// A call of the host's, or of a command's, that acted between steps.
    fn take_act(console: *Console, notice: Notice) Writer.Error!void {
        const story = console.runner.story;
        const recording = &console.recording;
        var buffer: [krtest_read.line_bytes_max]u8 = undefined;
        var line: Writer = .fixed(&buffer);
        const writes = if (write_act(story, notice, &line)) |_| true else |_| false;
        const has_command = switch (notice) {
            .stop, .reset, .load, .set_data, .translate_data, .clear_data => false,
            else => writes and line.end > 0 and console_record.is_one_line(line.buffered()),
        };
        if (console.typed) |typed| {
            if (console.page) |page| add_act(page, story, notice, typed);
            recording.command(typed, console.settled);
        } else {
            try console.say("game: ");
            if (writes) try console.say(line.buffered()) else try console.say(@tagName(notice));
            try console.say("\n");
            if (has_command) {
                recording.command(line.buffered(), console.settled);
            } else if (notice == .load) {
                recording.spoil(.game_loaded);
            } else {
                recording.remark("did this, which a test can't: {t}", .{notice});
            }
        }
        // `run_action` notes only what the story didn't tell of.
        console.typed = null;
        if (notice == .send) try console.take_sent(notice.send.sent);
        // The steps that follow are the run's, which began before.
        recording.defers = false;
        const offers = switch (notice) {
            .set, .load, .set_data, .translate_data, .clear_data, .language => true,
            // A bark collects a menu that waits again (§8.8.7).
            .send => |send| send.sent == .barked,
            else => false,
        };
        console.settled = is_settled(story);
        if (console.settled) {
            console.settle(offers);
            if (offers) try console.write_waiting();
        }
    }

    fn take_sent(console: *Console, sent: story_module.Sent) Writer.Error!void {
        console.barked = sent == .barked;
        try console.say(@tagName(sent));
        try console.say("\n");
        if (sent != .barked) {
            if (sent != .started) console.remark(@tagName(sent));
            return;
        }
        const bark = &console.runner.story.run.bark;
        krtest_run.keep_lines(&console.transcript, bark);
        try console.write_transcript(bark, .bark, null);
    }

    fn take_step(console: *Console, step: story_module.Step) Writer.Error!void {
        const story = console.runner.story;
        const transcript = &console.transcript;
        const recording = &console.recording;
        if (recording.count == 0) recording.spoil(.began_within);
        krtest_run.keep_lines(transcript, &story.run.output);
        switch (step.end) {
            .menu, .waiting => {},
            .finished => transcript.note(0, .{ .ended = null }),
            .ran_out => transcript.note(0, .{ .ended = step.area }),
        }
        try console.write_transcript(&story.run.output, .line, console.find_waiting_call());
        console.settled = is_settled(story);
        if (!console.settled) return;
        console.settle(true);
        if (story.run.waiting) try console.write_menu();
    }

    fn settle(console: *Console, menu: bool) void {
        assert(is_settled(console.runner.story));
        console.recording.settle(console.runner.story, menu);
    }

    /// What an extern function gave, for the saved test.
    fn note_given(console: *Console, call: @FieldType(Notice, "function")) void {
        const story = console.runner.story;
        var call_buffer: [1024]u8 = undefined;
        var value_buffer: [1024]u8 = undefined;
        var value: Writer = .fixed(&value_buffer);
        var name: Writer = .fixed(&call_buffer);
        const declaration = story.linked.tables.functions[call.function].declaration.to_int();
        const heap = call.heap;
        const written = write_given(story, &name, declaration, call.arguments, heap);
        const valued = krtest_write.write_value(story, &value, call.result, heap);
        if (written) |_| {
            if (valued) |_| {
                return console.recording.given.note(name.buffered(), value.buffered());
            } else |_| {}
        } else |_| {}
        console.recording.given.dropped = true;
    }

    /// Writes the value of the expression `text`, which begins at `column` of the line typed.
    /// Nothing comes of it, so the session has none of it.
    fn print_value(console: *Console, text: []const u8, column: u32) Writer.Error!Did {
        const out = console.out;
        const story = console.runner.story;
        const linking = console.linking orelse {
            try out.writeAll("the game didn't give its console the story's link, which " ++
                "'print' needs\n");
            return .refused;
        };
        if (linking.linked != story.linked) {
            try out.writeAll("the story was linked again, and its console wasn't given that " ++
                "link\n");
            return .refused;
        }
        const expressions = &console.expressions;
        const area = if (story.idle()) null else story.current_area();
        const place = area orelse expressions_module.none;
        expressions.link(story, linking.imported, place, &.{text}) catch {
            try out.writeAll("no memory to evaluate it\n");
            return .refused;
        };
        if (expressions.refusal(0)) |refusal| {
            try out.print("column {d}: {s}\n", .{ column + refusal.column - 1, refusal.message });
            return .refused;
        }
        var heap = expressions.fresh_heap();
        if (expressions.value(story, 0, &heap)) |value| {
            try expressions_module.write_value(story, out, value, &heap);
        } else |failure| {
            try out.writeAll(expressions_module.failure_text(failure));
        }
        try out.writeAll("\n");
        return .nothing;
    }

    /// Writes the session so far as `tests/NAME.krtest`, unless a test of the name is there,
    /// and plays it.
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
                error.Unsettled => "a run plays: save it when it waits or ends",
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
        const failures = console.run_test(name, session) catch |failure| {
            try out.print("it wasn't tried: {t}\n", .{failure});
            return .acted;
        };
        if (failures > 0) {
            try out.writeAll("as it stands it fails:\n");
            try console.write_messages();
        }
        return .acted;
    }

    /// The commands since the session began and what they did, as a story test, or why there
    /// is none.
    pub fn session_text(
        console: *Console,
    ) (error{ Spoiled, Empty, Unsettled } || std.mem.Allocator.Error)![]const u8 {
        const recording = &console.recording;
        if (recording.spoiled != null) return error.Spoiled;
        if (recording.count == 0) return error.Empty;
        if (!console.settled) return error.Unsettled;
        // It holds what a test may, its commands and titles too, if it reads.
        const allocator = console.runner.folder.allocator;
        const script = try allocator.create(krtest_read.Script);
        defer allocator.destroy(script);
        const session = recording.bytes[0..recording.count];
        krtest_read.read(script, session);
        if (script.failures().len > 0) {
            recording.spoil(.too_long);
            return error.Spoiled;
        }
        return session;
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
        try console.write_head(writer, name);
        try writer.writeAll(session);
        try writer.flush();
    }

    /// Runs the test `session` as `kreate test` runs it, on a new story, which stands in for
    /// the game: how many of its lines fail, `messages` saying which.
    pub fn run_test(console: *Console, name: []const u8, session: []const u8) !u32 {
        const folder = &console.runner.folder;
        const linked = console.runner.story.linked;
        var arena_state: std.heap.ArenaAllocator = .init(folder.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const story_bytes: usize = @intCast(Story.memory_bytes(linked));
        const memory = try arena.alignedAlloc(u8, alignment, story_bytes);
        const story = try arena.create(Story);
        const transcript = try arena.create(krtest_run.Transcript);
        transcript.* = .{};
        const runner = try arena.create(krtest_run.Runner);
        runner.* = .{
            .story = story,
            .path = try std.fmt.allocPrint(arena, "tests/{s}.krtest", .{name}),
            .writer = &console.messages,
            .transcript = transcript,
            .saved = try arena.alloc(u8, story_bytes),
            .folder = .{
                .io = folder.io,
                .directory = folder.directory,
                .path = folder.path,
                .allocator = arena,
            },
            .packs = console.runner.packs,
        };
        story.* = try .init(linked, memory, runner.host());
        const script = try arena.create(krtest_read.Script);
        var whole: Writer.Allocating = .init(arena);
        try console.write_head(&whole.writer, name);
        try whole.writer.writeAll(session);
        krtest_read.read(script, whole.written());
        assert(script.failures().len == 0);
        var checking: krtest_check.Checking = .{
            .story = story,
            .fields = console.fields,
            .path = runner.path,
            .writer = &console.messages,
        };
        const problems = krtest_check.check(&checking, script);
        if (problems > 0) return problems;
        return krtest_run.run(runner, script);
    }

    /// What a saved test has before its session.
    fn write_head(console: *const Console, writer: *Writer, name: []const u8) Writer.Error!void {
        const about = "a session saved with save-test (spec §11.4.3)";
        try writer.print("// {s}.krtest: {s}.\n", .{ name, about });
        const code = if (console.language_first) |*first| first else return;
        try writer.print("\nlanguage {s}\n", .{code.text()});
    }

    fn say(console: *Console, text: []const u8) Writer.Error!void {
        console.wrote = true;
        try console.out.writeAll(text);
    }

    fn write_messages(console: *Console) Writer.Error!void {
        const messages = console.messages.buffered();
        console.messages.end = 0;
        if (messages.len == 0) return;
        try console.say(messages);
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, messages, "\n"), '\n');
        while (lines.next()) |line| console.remark(line);
    }

    /// Tells the one who reads the page something about a command.
    pub fn remark(console: *Console, text: []const u8) void {
        if (console.page) |page| page.add(.remark, null, &.{ .text = text });
    }

    /// Writes and records the transcript, and empties it. Its lines are those that `output`
    /// begins with, and `waiting_call` is its call that the run waits on.
    fn write_transcript(
        console: *Console,
        output: *const output_module.Output,
        kind: page_module.Kind,
        waiting_call: ?u32,
    ) Writer.Error!void {
        const transcript = &console.transcript;
        defer transcript.clear();
        const story = console.runner.story;
        console.recording.add_transcript(story, transcript, waiting_call);
        const moments = transcript.moments[0..transcript.moments_count];
        var next: u32 = 0;
        for (transcript.lines[0..transcript.lines_count], 0..) |line, place| {
            while (next < moments.len and moments[next].lines_before <= place) : (next += 1) {
                try console.write_moment(moments[next], waiting_call);
            }
            var buffer: [Path.bytes_max]u8 = undefined;
            const speaker = krtest_expect.speaker_path(story, line.speaker, &buffer);
            try krtest_expect.write_printed(console.out, speaker, line);
            if (console.page) |page| page.add_line(story, output, @intCast(place), kind);
            try console.say("\n");
        }
        for (moments[next..]) |moment| try console.write_moment(moment, waiting_call);
        if (transcript.full) {
            try console.say("more came than the console keeps\n");
            console.remark("more came than the console keeps");
        }
    }

    fn write_moment(
        console: *Console,
        moment: krtest_run.Moment,
        waiting_call: ?u32,
    ) Writer.Error!void {
        const story = console.runner.story;
        const out = console.out;
        if (console.page) |page| add_moment(page, console, moment.what, waiting_call);
        switch (moment.what) {
            .call => |place| {
                const transcript = &console.transcript;
                const called = transcript.calls[place];
                const verb = if (waiting_call == place) "wait" else "call";
                const heap = &transcript.heap;
                const arguments = called.arguments;
                try krtest_write.write_call(story, out, verb, called.routine, arguments, heap);
                try console.say("\n");
            },
            .ended => |ran_out| {
                const area = ran_out orelse return console.say("ended\n");
                const declaration = story.linked.tables.areas[area].declaration.to_int();
                try console.say("ended: nothing left in ");
                try krtest_write.write_path(story, out, declaration);
                try console.say("\n");
            },
        }
    }

    /// The transcript's call the run waits on: the last of its routine.
    fn find_waiting_call(console: *const Console) ?u32 {
        const use = console.runner.story.waiting_use() orelse return null;
        const transcript = &console.transcript;
        var place = transcript.calls_count;
        while (place > 0) {
            place -= 1;
            if (transcript.calls[place].routine == use.routine) return place;
        }
        return null;
    }

    /// The use or the menu that waits, offered anew.
    pub fn write_waiting(console: *Console) Writer.Error!void {
        const story = console.runner.story;
        if (story.waiting_use()) |use| {
            const out = console.out;
            const arguments = use.arguments;
            try krtest_write.write_call(story, out, "wait", use.routine, arguments, use.heap);
            try console.say("\n");
        }
        if (story.run.waiting) try console.write_menu();
    }

    /// The options of the menu that waits, `  1 "Buy"`, `~` before a greyed one's title.
    fn write_menu(console: *Console) Writer.Error!void {
        const story = console.runner.story;
        const out = console.out;
        const menu = &story.run.menu;
        for (story.offered(), 1..) |option, number| {
            try out.print("  {d} {s}", .{ number, if (option.available) "" else "~" });
            try krtest_write.write_text(out, menu.text_of(menu.lines[option.title].text));
            try console.say("\n");
        }
    }
};

/// Adds a typed command that the story told of.
fn add_act(
    page: *page_module.Page,
    story: *const Story,
    notice: Notice,
    typed: []const u8,
) void {
    const tables = &story.linked.tables;
    switch (notice) {
        .pick => |place| {
            const menu = &story.run.menu;
            const title = menu.text_of(menu.lines[story.offered()[place].title].text);
            page.add(.pick, page_module.option_place(story, place), &.{ .text = title });
        },
        .start => |start| {
            const area = tables.areas[start.area].declaration.to_int();
            page.add(.turn, page_module.place_of_declaration(story, area), &.{ .text = typed });
        },
        .send => |send| {
            // An event that nobody answers is no turn (§11.4.5).
            const kind: page_module.Kind = if (send.sent == .unanswered) .setting else .turn;
            page.add(kind, null, &.{ .text = typed });
        },
        .@"resume" => page.add(.turn, null, &.{ .text = typed }),
        else => page.add(.setting, null, &.{ .text = typed }),
    }
}

fn add_moment(
    page: *page_module.Page,
    console: *const Console,
    what: krtest_run.Moment.What,
    waiting_call: ?u32,
) void {
    const story = console.runner.story;
    const tables = &story.linked.tables;
    var buffer: [krtest_read.line_bytes_max]u8 = undefined;
    var text: Writer = .fixed(&buffer);
    switch (what) {
        .call => |place| {
            const transcript = &console.transcript;
            const called = transcript.calls[place];
            const declaration = tables.routines[called.routine].declaration.to_int();
            // A call too long for a line is cut.
            krtest_write.write_call_bare(
                story,
                &text,
                called.routine,
                called.arguments,
                &transcript.heap,
            ) catch {};
            const kind: page_module.Kind = if (waiting_call == place) .wait else .call;
            const at = page_module.place_of_declaration(story, declaration);
            page.add(kind, at, &.{ .text = text.buffered() });
        },
        .ended => |ran_out| {
            const area = ran_out orelse return page.add(.ended, null, &.{});
            const declaration = tables.areas[area].declaration.to_int();
            krtest_write.write_path(story, &text, declaration) catch {};
            const at = page_module.place_of_declaration(story, declaration);
            page.add(.ran_out, at, &.{ .text = text.buffered() });
        },
    }
}

/// Whether the run is over or waits for a pick or a `resume` that hasn't come.
fn is_settled(story: *const Story) bool {
    const run = &story.run;
    if (story.idle()) return true;
    return (run.waiting or run.use_waiting) and run.picked == none and !run.resumed;
}

/// The command that does what `notice` tells of, or its name where a test has none.
fn write_act(story: *const Story, notice: Notice, out: *Writer) Writer.Error!void {
    const tables = &story.linked.tables;
    switch (notice) {
        .start => |start| {
            try out.writeAll("start ");
            const declaration = tables.areas[start.area].declaration.to_int();
            try krtest_write.write_path(story, out, declaration);
            for (start.settings, 0..) |setting, place| {
                try out.writeAll(if (place == 0) "(" else ", ");
                const variable = tables.variables[setting.variable].declaration.to_int();
                const tree = &story.linked.tree;
                try out.print("{s} = ", .{tree.strings.get(tree.declarations[variable].name)});
                try krtest_write.write_value(story, out, setting.value, start.heap);
            }
            if (start.settings.len > 0) try out.writeAll(")");
        },
        .send => |send| {
            try out.print("send {t}(", .{send.kind});
            if (send.actor) |actor| {
                // The story took the event, so it has the actor.
                const declaration = events.find_actor(story, actor).?;
                try krtest_write.write_path(story, out, declaration);
            }
            if (send.item) |item| {
                try out.print("{s}.{s}", .{ if (send.actor == null) "" else ", ", item });
            }
            for (send.sending.settings) |setting| {
                try out.print(", {s} = ", .{setting.name});
                try krtest_write.write_value(story, out, setting.value, send.sending.heap);
            }
            try out.writeAll(")");
        },
        .pick => |place| {
            assert(out.end == 0);
            if (console_record.pick_by_title(story, place + 1, out.buffer)) |pick| {
                out.end = pick.len;
            } else {
                try out.print("pick {d}", .{place + 1});
            }
        },
        .level => |level| {
            try out.writeAll("level");
            if (level) |path| try out.print(" {s}", .{path});
        },
        .set => |set| {
            try out.print("set {s} = ", .{set.path});
            try krtest_write.write_value(story, out, set.value, set.heap);
        },
        .seen => |path| try out.print("seen {s}", .{path}),
        .seed => |seed| try out.print("seed {d}", .{seed}),
        .set_data, .translate_data, .clear_data => |path| {
            try out.print("{t} {s}", .{ notice, path });
        },
        .language => |code| {
            try out.print("language {s}", .{code orelse languages.source_code(story.linked)});
        },
        .reset => |paths| {
            try out.writeAll("reset");
            for (paths) |path| try out.print(" {s}", .{path});
        },
        .@"resume", .stop, .load => try out.writeAll(@tagName(notice)),
        .reload, .step, .failed, .function, .routine => unreachable,
        .passed, .skipped, .answered, .played, .taken => unreachable,
    }
}

/// An extern function with its arguments, as `set` names it.
fn write_given(
    story: *const Story,
    out: *Writer,
    declaration: u32,
    arguments: []const runtime.values.Value,
    heap: *const runtime.values.Heap,
) Writer.Error!void {
    try krtest_write.write_path(story, out, declaration);
    for (arguments, 0..) |argument, place| {
        try out.writeAll(if (place == 0) "(" else ", ");
        try krtest_write.write_value(story, out, argument, heap);
    }
    if (arguments.len > 0) try out.writeAll(")");
}

/// What stands after the command `verb`, empty for nothing, or null for another line.
fn rest_after(verb: []const u8, line: []const u8) ?[]const u8 {
    assert(verb.len > 0);
    if (!std.mem.startsWith(u8, line, verb)) return null;
    const rest = line[verb.len..];
    if (rest.len > 0 and rest[0] != ' ') return null;
    return std.mem.trim(u8, rest, " ");
}

/// Whether `line` is one of the commands that play a session again (§11.4.5).
fn replays(line: []const u8) bool {
    var words = std.mem.tokenizeScalar(u8, line, ' ');
    const verb = words.next() orelse return false;
    for ([_][]const u8{ "again", "back", "reload" }) |own| {
        if (std.mem.eql(u8, verb, own)) return true;
    }
    return false;
}

fn is_test_name(name: []const u8) bool {
    for (name) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '-') return false;
    }
    return true;
}
