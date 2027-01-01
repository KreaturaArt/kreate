//! Runs a story test (spec §11.2) on a fresh story, as a game would drive it. The runner
//! stands in for the host: it records every use of an extern routine as a host call, and
//! the routine's rows still run; a waiting one waits for `resume`. Extern functions give
//! their fallbacks until `set F = VALUE` or `set F(ARGS) = VALUE` fixes what they give.
//!
//! What a command that acts makes the story print, offer and call is kept until the next
//! one acts; the checks read it in order, and what they don't read is skipped. Each check
//! that fails is written as `PATH:LINE: expected …; came …`, and the run goes on.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate = @import("root.zig");
const limits = @import("core").limits;
const krtest_read = @import("krtest_read.zig");
const krtest_expect = @import("krtest_expect.zig");

const Story = kreate.Story;
const Host = kreate.Host;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Literal = krtest_read.Value;
const Command = krtest_read.Command;
const Writer = std.Io.Writer;
const none = std.math.maxInt(u32);
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

pub const lines_max = 1024;
pub const calls_max = 256;
pub const fixes_max = 256;
pub const arguments_max = 1024;
pub const bytes_max = 256 * 1024;
pub const heap_words_max = 16 * 1024;
/// The most steps one command plays: a run ended by a step can answer queued events, which
/// start runs of their own.
pub const steps_per_command_max = 64;

/// A line the story printed since the last command that acted.
pub const Printed = struct {
    /// The speaker's character record, or `none` for narration.
    speaker: u32,
    /// In the transcript's bytes.
    tone: []const u8,
    text: []const u8,
};

/// A use of an extern routine since the last command that acted: its arguments, their
/// words on the transcript's heap.
pub const Called = struct { routine: u32, arguments: []const Value };

/// Something that came between the lines printed since the last command that acted.
pub const Moment = struct {
    lines_before: u32,
    what: What,

    pub const What = union(enum) {
        /// In the transcript's calls.
        call: u32,
        /// A run's end: the area it ran out in, or null when it finished (§8.10).
        ended: ?u32,
    };
};

/// A result `set` fixed: of the extern function of record `function`, for `arguments`, or
/// for any arguments when null.
pub const Fix = struct { function: u32, arguments: ?[]const Literal, value: Literal };

/// What the story printed and called since the last command that acted, and how far the
/// checks read it.
pub const Transcript = struct {
    lines: [lines_max]Printed = undefined,
    lines_count: u32 = 0,
    lines_read: u32 = 0,
    calls: [calls_max]Called = undefined,
    calls_count: u32 = 0,
    calls_read: u32 = 0,
    arguments: [arguments_max]Value = undefined,
    arguments_count: u32 = 0,
    /// The calls and the runs' ends in order, for a console: the checks don't read them.
    moments: [calls_max + steps_per_command_max]Moment = undefined,
    moments_count: u32 = 0,
    /// What sending the command's event did, if it sent one.
    sent: ?kreate.events.Sent = null,
    bytes: [bytes_max]u8 = undefined,
    bytes_count: u32 = 0,
    words: [heap_words_max]u64 = undefined,
    heap: Heap = .{ .words = &.{} },
    /// More than the buffers hold: the checks report it.
    full: bool = false,

    pub fn clear(transcript: *Transcript) void {
        transcript.moments_count = 0;
        transcript.sent = null;
        transcript.lines_count = 0;
        transcript.lines_read = 0;
        transcript.calls_count = 0;
        transcript.calls_read = 0;
        transcript.arguments_count = 0;
        transcript.bytes_count = 0;
        transcript.heap = .{ .words = &transcript.words };
        transcript.full = false;
    }

    /// Notes what happened after `lines_more` lines than are kept yet.
    pub fn note(transcript: *Transcript, lines_more: u32, what: Moment.What) void {
        // A command makes at most `calls_max` calls and `steps_per_command_max` steps.
        assert(transcript.moments_count < transcript.moments.len);
        transcript.moments[transcript.moments_count] = .{
            .lines_before = transcript.lines_count + lines_more,
            .what = what,
        };
        transcript.moments_count += 1;
    }

    fn copy(transcript: *Transcript, bytes: []const u8) []const u8 {
        if (transcript.bytes_count + bytes.len > transcript.bytes.len) {
            transcript.full = true;
            return "";
        }
        const into = transcript.bytes[transcript.bytes_count..][0..bytes.len];
        @memcpy(into, bytes);
        transcript.bytes_count += @intCast(bytes.len);
        return into;
    }
};

/// A story's folder, whose files `data` reads: at `path` under `directory`. What replaces a
/// data file stays in `allocator`'s memory as long as the story may read it.
pub const Folder = struct {
    io: std.Io,
    directory: std.Io.Dir,
    path: []const u8,
    allocator: std.mem.Allocator,

    /// The folder of the story at `path`, which is a folder or a one-file story's script
    /// (§3.1.1): that one's folder is the one it stands in.
    pub fn of(
        io: std.Io,
        directory: std.Io.Dir,
        path: []const u8,
        allocator: std.mem.Allocator,
    ) Folder {
        assert(path.len > 0);
        const is_script = std.mem.endsWith(u8, path, ".krt");
        const folder = if (is_script) std.fs.path.dirname(path) orelse "." else path;
        return .{ .io = io, .directory = directory, .path = folder, .allocator = allocator };
    }
};

pub const Runner = struct {
    /// Made with the runner's host.
    story: *Story,
    /// The test's path, as its failures name it; null in a console, whose failures are of the
    /// line just typed.
    path: ?[]const u8,
    writer: *Writer,
    transcript: *Transcript,
    fixes: [fixes_max]Fix = undefined,
    fixes_count: u32 = 0,
    /// The last `save`'s bytes, and their length.
    saved: []u8,
    saved_count: ?u32 = null,
    /// Where `data` finds a file, by its path from the story's folder.
    folder: Folder,
    /// Where `language` finds a pack; without it only the source language is there.
    packs: ?kreate.PackSource = null,
    failures: u32 = 0,

    /// Reports a failure at the command of line `line`.
    pub fn fail(
        runner: *Runner,
        line: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) void {
        assert(line >= 1);
        runner.failures += 1;
        if (runner.path) |path| runner.writer.print("{s}:{d}: ", .{ path, line }) catch {};
        runner.writer.print(format ++ "\n", arguments) catch {};
    }

    /// The host the story is made with: it binds every extern routine and function, and a
    /// function whose result no `set` fixed gives its fallback.
    pub fn host(runner: *Runner) Host {
        return .{
            .context = runner,
            .binds_function = binds_function,
            .call_function = call_function,
            .binds_routine = binds_routine,
            .call_routine = call_routine,
            .runs_rows = true,
        };
    }
};

fn runner_of(context: ?*anyopaque) *Runner {
    return @ptrCast(@alignCast(context.?));
}

fn binds_function(context: ?*anyopaque, function: u32) bool {
    _ = context;
    _ = function;
    return true;
}

fn call_function(
    context: ?*anyopaque,
    function: u32,
    arguments: []const Value,
    heap: *Heap,
) runtime.evaluate.Error!?Value {
    const runner = runner_of(context);
    // The latest fix for these arguments wins.
    var index = runner.fixes_count;
    while (index > 0) {
        index -= 1;
        const fix = runner.fixes[index];
        if (fix.function != function) continue;
        if (fix.arguments) |expected| {
            if (!krtest_expect.values_match(runner.story, expected, arguments, heap)) continue;
        }
        const value = value_of(runner.story, fix.value, heap) catch return error.TypeMismatch;
        // A whole number fits a function that gives a decimal one (krtest_check.zig).
        const kind = runner.story.linked.function_kinds[function];
        if (value != .whole or kind != .decimal) return value;
        return .{ .decimal = @floatFromInt(value.whole) };
    }
    return null;
}

fn binds_routine(context: ?*anyopaque, routine: u32) bool {
    _ = context;
    _ = routine;
    return true;
}

fn call_routine(
    context: ?*anyopaque,
    story: *Story,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) void {
    keep_call(runner_of(context).transcript, story, routine, arguments, heap);
}

/// Keeps a use of an extern routine, within the step that uses it.
pub fn keep_call(
    transcript: *Transcript,
    story: *const Story,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) void {
    if (transcript.calls_count == transcript.calls.len or
        transcript.arguments_count + arguments.len > transcript.arguments.len)
    {
        transcript.full = true;
        return;
    }
    const start = transcript.arguments_count;
    for (arguments) |argument| {
        const copied = runtime.values.copy(heap, argument, &transcript.heap) catch {
            transcript.full = true;
            return;
        };
        transcript.arguments[transcript.arguments_count] = copied;
        transcript.arguments_count += 1;
    }
    // The step's own lines are kept when it ends.
    const place = transcript.calls_count;
    transcript.note(story.run.output.lines_count, .{ .call = place });
    const kept = transcript.arguments[start..transcript.arguments_count];
    transcript.calls[transcript.calls_count] = .{ .routine = routine, .arguments = kept };
    transcript.calls_count += 1;
}

/// A literal of the test as a value of the story, its words on `heap`.
pub fn value_of(story: *const Story, literal: Literal, heap: *Heap) !Value {
    return switch (literal) {
        .whole => |whole| .{ .whole = whole },
        .decimal => |decimal| .{ .decimal = @floatCast(decimal) },
        .truth => |truth| .{ .truth = truth },
        .text => |text| heap.add_text(text),
        .item, .items => set_of(story, literal.named_items(), heap),
    };
}

/// The set of the items `names`, its words alone on `heap`.
fn set_of(story: *const Story, names: []const []const u8, heap: *Heap) !Value {
    const context: runtime.operators.Context = .{
        .heap = heap,
        .enums = &story.starting.enums_table,
    };
    const start = heap.top;
    var set = runtime.values.empty_set(heap);
    for (names) |name| {
        const item = story.find_item(name) orelse return error.UnknownPath;
        const one = try story.item_value(item, heap);
        const both = (try runtime.operators.binary(context, .add, set, one)).set;
        heap.move_down(both.start, start, both.words);
        set = .{ .set = .{ .start = start, .words = both.words } };
    }
    return set;
}

/// Runs every command of the script; the count of failures.
pub fn run(runner: *Runner, script: *const krtest_read.Script) u32 {
    assert(script.failures().len == 0);
    runner.transcript.clear();
    for (script.list()) |command| {
        if (command.action.acts()) {
            runner.transcript.clear();
            act(runner, command);
            _ = advance(runner, command.line);
        } else {
            krtest_expect.check(runner, command);
        }
    }
    return runner.failures;
}

/// Plays steps while the run neither idles nor waits for a pick or a `resume`, and keeps
/// what they print; how many it played.
pub fn advance(runner: *Runner, line: u32) u32 {
    const story = runner.story;
    for (0..steps_per_command_max) |played| {
        const state = &story.run;
        const pending = state.picked != none or state.resumed;
        if (story.idle() or (state.waiting or state.use_waiting) and !pending) {
            return @intCast(played);
        }
        const step = story.step() catch |failure| {
            keep_lines(runner.transcript, &story.run.output);
            report_error(runner, line, failure);
            return @intCast(played + 1);
        };
        keep_lines(runner.transcript, &story.run.output);
        switch (step.end) {
            .menu, .waiting => {},
            .finished => runner.transcript.note(0, .{ .ended = null }),
            .ran_out => runner.transcript.note(0, .{ .ended = step.area }),
        }
    }
    runner.fail(line, "the story played {d} steps and didn't wait or end", .{
        steps_per_command_max,
    });
    return steps_per_command_max;
}

/// Keeps the lines of a step or a bark.
pub fn keep_lines(transcript: *Transcript, output: *const kreate.output.Output) void {
    for (output.lines[0..output.lines_count]) |line| {
        if (transcript.lines_count == transcript.lines.len) {
            transcript.full = true;
            return;
        }
        transcript.lines[transcript.lines_count] = .{
            .speaker = line.speaker,
            .tone = transcript.copy(line.tone),
            .text = transcript.copy(output.text_of(line.text)),
        };
        transcript.lines_count += 1;
    }
}

/// What a command asked for that can't be done right now, which is no error of the story's.
fn refusal_text(failure: anyerror) ?[]const u8 {
    return switch (failure) {
        error.RunActive => "a run is active already, and another starts only after its end",
        error.NoRun => "no run is active",
        error.NothingWaits => "no use waits for 'resume'",
        error.NoMenu => "no options are offered",
        error.Refused => "the option is greyed, and refuses without a word",
        error.UseWaiting => "a use waits for 'resume' first",
        else => null,
    };
}

/// A run-time error the story met, and where, or why it can't do what was asked.
pub fn report_error(runner: *Runner, line: u32, failure: anyerror) void {
    if (refusal_text(failure)) |text| return runner.fail(line, "{s}", .{text});
    var buffer: [512]u8 = undefined;
    var writer: Writer = .fixed(&buffer);
    if (runner.story.fault) |fault| {
        if (fault.place != .none) {
            writer.writeAll(" in ") catch {};
            runner.story.write_place(fault.place, &writer) catch {};
        }
    }
    runner.fail(line, "the story met error {t}{s}", .{ failure, writer.buffered() });
}

/// Runs a command that acts, up to the steps it starts.
pub fn act(runner: *Runner, command: Command) void {
    const story = runner.story;
    const line = command.line;
    var words: [1024]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    switch (command.action) {
        .seed => |seed| story.seed(seed),
        .level => |path| story.set_level(path) catch |failure| report_error(runner, line, failure),
        .start => |start| act_start(runner, line, start, &heap),
        .send => |send| act_send(runner, line, send, &heap),
        .set => |set| act_set(runner, line, set, &heap),
        .seen => |path| story.mark_seen(path) catch |failure| report_error(runner, line, failure),
        .@"resume" => story.@"resume"() catch |failure| report_error(runner, line, failure),
        .data => |data| act_data(runner, line, data),
        .language => |code| act_language(runner, line, code),
        .pick_title => |title| act_pick_title(runner, line, title),
        .pick_number => |number| {
            if (number > story.offered().len) {
                runner.fail(line, "no option {d}: {d} are offered", .{
                    number,
                    story.offered().len,
                });
                return;
            }
            story.pick(number - 1) catch |failure| report_error(runner, line, failure);
        },
        .save => act_save(runner, line),
        .load => act_load(runner, line),
        else => unreachable,
    }
}

fn act_language(runner: *Runner, line: u32, code: []const u8) void {
    const story = runner.story;
    const is_source = std.mem.eql(u8, code, kreate.languages.source_code(story.linked));
    const pack = if (is_source) null else found: {
        const packs = runner.packs orelse
            return runner.fail(line, "no language packs are given here", .{});
        break :found packs.find(code) orelse
            return runner.fail(line, "there is no pack of the language '{s}'", .{code});
    };
    story.set_language(pack) catch |failure| report_error(runner, line, failure);
}

fn act_start(runner: *Runner, line: u32, start: krtest_read.Start, heap: *Heap) void {
    const story = runner.story;
    const linked = story.linked;
    const tree = &linked.tree;
    // The check found the area and its variables.
    const area = story.find_area(start.path).?;
    const namespace = tree.declaration_namespace(linked.tables.areas[area].declaration.to_int());
    var settings: [krtest_read.named_max]kreate.run.Setting = undefined;
    assert(start.settings.len <= settings.len);
    for (start.settings, settings[0..start.settings.len]) |setting, *into| {
        const target = tree.find(namespace, tree.find_string(setting.name).?).?;
        into.* = .{
            .variable = story.starting.buffers.records[target.index],
            .value = value_of(story, setting.value, heap) catch |failure| {
                return report_error(runner, line, failure);
            },
        };
    }
    story.start(area, settings[0..start.settings.len], heap) catch |failure| {
        report_error(runner, line, failure);
    };
}

fn act_send(runner: *Runner, line: u32, send: krtest_read.Send, heap: *Heap) void {
    const story = runner.story;
    var settings: [krtest_read.named_max]kreate.events.EventSetting = undefined;
    assert(send.settings.len <= settings.len);
    for (send.settings, settings[0..send.settings.len]) |setting, *into| {
        const value = value_of(story, setting.value, heap) catch |failure| {
            return report_error(runner, line, failure);
        };
        into.* = .{ .name = setting.name, .value = value };
    }
    const sent = story.send(send.event, send.actor, send.item, .{
        .settings = settings[0..send.settings.len],
        .heap = heap,
    }) catch |failure| {
        keep_lines(runner.transcript, &story.run.bark);
        return report_error(runner, line, failure);
    };
    keep_lines(runner.transcript, &story.run.bark);
    runner.transcript.sent = sent;
    switch (sent) {
        .started, .barked, .queued, .unanswered => {},
        .busy => runner.fail(line, "'{t}' is refused as busy: {d} events wait already", .{
            send.event,
            story.run.queue_count,
        }),
        // The check found its actor and its item (krtest_check.zig).
        .unknown => runner.fail(line, "an area that answers doesn't take a setting", .{}),
        // A test sends without `drop_if_busy`.
        .dropped => unreachable,
    }
}

fn act_set(runner: *Runner, line: u32, set: krtest_read.Set, heap: *Heap) void {
    const story = runner.story;
    if (find_function(story, set.path)) |function| {
        for (runner.fixes[0..runner.fixes_count]) |*fix| {
            if (fix.function != function or !same_arguments(fix.arguments, set.arguments)) continue;
            fix.value = set.value;
            // The latest wins: it goes last.
            std.mem.swap(Fix, fix, &runner.fixes[runner.fixes_count - 1]);
            return;
        }
        if (runner.fixes_count == runner.fixes.len) {
            runner.fail(line, "a test fixes at most {d} results", .{fixes_max});
            return;
        }
        runner.fixes[runner.fixes_count] = .{
            .function = function,
            .arguments = set.arguments,
            .value = set.value,
        };
        runner.fixes_count += 1;
        return;
    }
    const value = value_of(story, set.value, heap) catch |failure| {
        return report_error(runner, line, failure);
    };
    story.set_value(set.path, value, heap) catch |failure| report_error(runner, line, failure);
}

fn same_arguments(left: ?[]const Literal, right: ?[]const Literal) bool {
    const some = left orelse return right == null;
    const others = right orelse return false;
    if (some.len != others.len) return false;
    for (some, others) |one, other| {
        const same = switch (one) {
            .text => |text| other == .text and std.mem.eql(u8, text, other.text),
            .item, .items => same_items(one.named_items(), other.named_items()),
            else => std.meta.eql(one, other),
        };
        if (!same) return false;
    }
    return true;
}

/// Whether they are the same items in the same order.
fn same_items(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |one, other| {
        if (!std.mem.eql(u8, one, other)) return false;
    }
    return true;
}

/// The record of the extern function at `path`, if it is one.
pub fn find_function(story: *const Story, path: []const u8) ?u32 {
    const declaration = story.find_declaration(path) orelse return null;
    for (story.linked.tables.functions, 0..) |function, record| {
        if (function.declaration.to_int() != declaration) continue;
        return if (function.flags.@"extern") @intCast(record) else null;
    }
    return null;
}

/// Puts the file in the place of the story's: its memory stays to the end of the command.
fn act_data(runner: *Runner, line: u32, data: krtest_read.Data) void {
    const bytes = read_data(runner, data.file) catch |failure| {
        return runner.fail(line, "can't read '{s}': {t}", .{ data.file, failure });
    };
    const memory_bytes: usize = @intCast(Story.data_memory_bytes(bytes.len));
    const memory = runner.folder.allocator.alignedAlloc(u8, alignment, memory_bytes) catch {
        return runner.fail(line, "no memory for '{s}'", .{data.file});
    };
    var diagnostic: kreate.Diagnostic = .{};
    var lost: [1]Story.Lost = undefined;
    _ = runner.story.set_data(data.path, bytes, memory, &diagnostic, &lost) catch |failure| {
        if (failure != error.DataInvalid) return report_error(runner, line, failure);
        return runner.fail(line, "{s}:{d}:{d}: {s}", .{
            data.file,
            diagnostic.line,
            diagnostic.column,
            diagnostic.message(),
        });
    };
}

fn read_data(runner: *const Runner, file: []const u8) ![]const u8 {
    const folder = &runner.folder;
    const path = try std.fs.path.join(folder.allocator, &.{ folder.path, file });
    // One byte over the most a data file holds is read, which `set_data` refuses.
    const limit: std.Io.Limit = .limited(limits.data_file_bytes_max + 1);
    return folder.directory.readFileAlloc(folder.io, path, folder.allocator, limit);
}

fn act_pick_title(runner: *Runner, line: u32, title: []const u8) void {
    const story = runner.story;
    const menu = &story.run.menu;
    for (story.offered(), 0..) |offered, place| {
        const text = menu.text_of(menu.lines[offered.title].text);
        if (!std.mem.eql(u8, text, title)) continue;
        story.pick(@intCast(place)) catch |failure| report_error(runner, line, failure);
        return;
    }
    runner.fail(line, "no option \"{s}\" is offered", .{title});
}

fn act_save(runner: *Runner, line: u32) void {
    const story = runner.story;
    const bytes = story.save_bytes() catch |failure| return report_error(runner, line, failure);
    if (bytes > runner.saved.len) {
        runner.fail(line, "a save of {d} bytes doesn't fit the runner's {d}", .{
            bytes,
            runner.saved.len,
        });
        return;
    }
    var writer: Writer = .fixed(runner.saved);
    story.save_state(&writer) catch |failure| return report_error(runner, line, failure);
    runner.saved_count = @intCast(writer.buffered().len);
}

fn act_load(runner: *Runner, line: u32) void {
    const count = runner.saved_count orelse {
        runner.fail(line, "'load' needs a 'save' before it", .{});
        return;
    };
    var dropped: [16]Story.Dropped = undefined;
    _ = runner.story.load_state(runner.saved[0..count], &dropped) catch |failure| {
        report_error(runner, line, failure);
    };
}
