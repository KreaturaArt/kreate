//! The checks of a story test (spec §11.2.4), against what the story printed, offers and
//! called since the last command that acted, and against its state.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate = @import("kreate");
const krtest_read = @import("krtest_read.zig");
const krtest_run = @import("krtest_run.zig");

const Story = kreate.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Literal = krtest_read.Value;
const Runner = krtest_run.Runner;
const Printed = krtest_run.Printed;
const Writer = std.Io.Writer;
const Path = compiler.story_state_keys.Path;
const none = std.math.maxInt(u32);

pub fn check(runner: *Runner, command: krtest_read.Command) void {
    const line = command.line;
    if (runner.transcript.full) {
        runner.fail(line, "the story printed or called more than the runner keeps", .{});
        return;
    }
    switch (command.action) {
        .expect_line => |expected| expect_line(runner, line, expected),
        .expect_options => |titles| expect_options(runner, line, titles),
        .expect_var => |named| expect_var(runner, line, named),
        .expect_ended => expect_ended(runner, line),
        .expect_call => |call| expect_call(runner, line, call),
        else => unreachable,
    }
}

/// The next line printed: of the speaker, the tone and the text expected, each where given.
fn expect_line(runner: *Runner, line: u32, expected: krtest_read.Line) void {
    const transcript = runner.transcript;
    var buffer: [1024]u8 = undefined;
    var wanted: Writer = .fixed(&buffer);
    write_expected(&wanted, expected) catch {};
    if (transcript.lines_read == transcript.lines_count) {
        runner.fail(line, "expected {s}; came no line", .{wanted.buffered()});
        return;
    }
    const printed = transcript.lines[transcript.lines_read];
    transcript.lines_read += 1;
    var speaker_buffer: [Path.bytes_max]u8 = undefined;
    const speaker = speaker_path(runner.story, printed.speaker, &speaker_buffer);
    const speaker_matches = if (expected.speaker) |path|
        std.mem.eql(u8, path, speaker)
    else
        printed.speaker == none;
    const tone_matches = if (expected.tone) |tone| std.mem.eql(u8, tone, printed.tone) else true;
    const text_matches = if (expected.text) |text| std.mem.eql(u8, text, printed.text) else true;
    if (speaker_matches and tone_matches and text_matches) return;
    var came_buffer: [1024]u8 = undefined;
    var came: Writer = .fixed(&came_buffer);
    write_printed(&came, speaker, printed) catch {};
    runner.fail(line, "expected {s}; came {s}", .{ wanted.buffered(), came.buffered() });
}

/// The character's path, or empty for narration.
fn speaker_path(story: *const Story, speaker: u32, buffer: []u8) []const u8 {
    if (speaker == none) return "";
    const tree = &story.linked.tree;
    const declaration = story.linked.tables.characters[speaker].declaration.to_int();
    const path: Path = .of(tree, declaration);
    var writer: Writer = .fixed(buffer);
    // A path fits `Path.bytes_max`.
    path.write(tree, &writer) catch unreachable;
    return writer.buffered();
}

fn write_expected(writer: *Writer, expected: krtest_read.Line) Writer.Error!void {
    if (expected.speaker) |speaker| try writer.print("{s}:", .{speaker});
    if (expected.tone) |tone| {
        if (expected.speaker != null) try writer.writeAll(" ");
        try writer.print("({s})", .{tone});
    }
    if (expected.text) |text| {
        if (expected.speaker != null or expected.tone != null) try writer.writeAll(" ");
        try writer.print("| {s}", .{text});
    }
}

fn write_printed(writer: *Writer, speaker: []const u8, printed: Printed) Writer.Error!void {
    if (speaker.len > 0) try writer.print("{s}: ", .{speaker});
    if (printed.tone.len > 0) try writer.print("({s}) ", .{printed.tone});
    try writer.print("| {s}", .{printed.text});
}

/// The menu that waits, exactly, in order, greyed options marked.
fn expect_options(runner: *Runner, line: u32, titles: []const krtest_read.Title) void {
    const story = runner.story;
    const menu = &story.run.menu;
    const offered = story.offered();
    var matches = offered.len == titles.len;
    if (matches) {
        for (offered, titles) |option, title| {
            const text = menu.text_of(menu.lines[option.title].text);
            if (!std.mem.eql(u8, text, title.text) or option.available == title.greyed) {
                matches = false;
            }
        }
    }
    if (matches) return;
    var buffer: [4096]u8 = undefined;
    var came: Writer = .fixed(&buffer);
    for (offered, 0..) |option, place| {
        if (place > 0) came.writeAll(", ") catch {};
        const text = menu.text_of(menu.lines[option.title].text);
        came.print("{s}\"{s}\"", .{ if (option.available) "" else "~", text }) catch {};
    }
    if (offered.len == 0) came.writeAll("no menu") catch {};
    var wanted_buffer: [4096]u8 = undefined;
    var wanted: Writer = .fixed(&wanted_buffer);
    for (titles, 0..) |title, place| {
        if (place > 0) wanted.writeAll(", ") catch {};
        wanted.print("{s}\"{s}\"", .{ if (title.greyed) "~" else "", title.text }) catch {};
    }
    runner.fail(line, "expected options: {s}; came {s}", .{ wanted.buffered(), came.buffered() });
}

/// A variable's value, or a history's (§6.5).
fn expect_var(runner: *Runner, line: u32, named: krtest_read.Named) void {
    const story = runner.story;
    var words: [1024]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const actual: Value = if (story.find_variable(named.name)) |variable| actual: {
        if (!story.state.held[variable]) {
            runner.fail(line, "'{s}' holds no value yet: its area never played", .{named.name});
            return;
        }
        const held = story.state.words_heap();
        break :actual krtest_run.copy_value(&held, story.state.values[variable], &heap) catch {
            runner.fail(line, "'{s}' doesn't fit the runner's heap", .{named.name});
            return;
        };
    } else .{ .truth = history_played(story, named.name) orelse unreachable };
    if (value_matches(story, named.value, actual, &heap)) return;
    var buffer: [1024]u8 = undefined;
    var came: Writer = .fixed(&buffer);
    write_value(story, &came, actual, &heap) catch {};
    var wanted_buffer: [1024]u8 = undefined;
    var wanted: Writer = .fixed(&wanted_buffer);
    write_literal(&wanted, named.value) catch {};
    runner.fail(line, "expected {s} == {s}; came {s}", .{
        named.name,
        wanted.buffered(),
        came.buffered(),
    });
}

/// Whether the area at `path` was visited, or the cue played or the option picked: a
/// history's value (§6.5).
fn history_played(story: *const Story, path: []const u8) ?bool {
    var buffer: [compiler.story_state_keys.key_bytes_max]u8 = undefined;
    const state = &story.state;
    for (story.linked.state_order) |entry| {
        var writer: Writer = .fixed(&buffer);
        // A key fits `key_bytes_max`.
        story.write_state_key(entry, &writer) catch unreachable;
        if (!std.mem.eql(u8, writer.buffered(), path)) continue;
        const count = switch (entry.kind_of()) {
            .area => state.areas[entry.record].visits,
            .cue => state.cues[entry.record].count,
            .option => state.options[entry.record].count,
            .variable, .site => continue,
        };
        return count > 0;
    }
    return null;
}

fn expect_ended(runner: *Runner, line: u32) void {
    const story = runner.story;
    const transcript = runner.transcript;
    if (!story.idle()) {
        runner.fail(line, "expected the run to have ended; it {s}", .{
            if (story.run.use_waiting) "waits for resume" else "waits for a pick",
        });
        return;
    }
    const unread = transcript.lines_count - transcript.lines_read;
    if (unread == 0) return;
    const next = transcript.lines[transcript.lines_read];
    var speaker_buffer: [Path.bytes_max]u8 = undefined;
    var buffer: [1024]u8 = undefined;
    var came: Writer = .fixed(&buffer);
    write_printed(&came, speaker_path(story, next.speaker, &speaker_buffer), next) catch {};
    runner.fail(line, "expected every line read; {d} more came, the first {s}", .{
        unread,
        came.buffered(),
    });
    transcript.lines_read = transcript.lines_count;
}

/// The next host call: that routine with those arguments; for `wait`, the run waits on it.
fn expect_call(runner: *Runner, line: u32, call: krtest_read.Call) void {
    const story = runner.story;
    const transcript = runner.transcript;
    var wanted_buffer: [1024]u8 = undefined;
    var wanted: Writer = .fixed(&wanted_buffer);
    wanted.print("{s}(", .{call.name}) catch {};
    for (call.arguments, 0..) |argument, place| {
        if (place > 0) wanted.writeAll(", ") catch {};
        write_literal(&wanted, argument) catch {};
    }
    wanted.writeAll(")") catch {};
    const kind = if (call.wait) "wait" else "call";
    if (transcript.calls_read == transcript.calls_count) {
        runner.fail(line, "expected {s} {s}; came no host call", .{ kind, wanted.buffered() });
        return;
    }
    const called = transcript.calls[transcript.calls_read];
    transcript.calls_read += 1;
    const tree = &story.linked.tree;
    const declaration = story.linked.tables.routines[called.routine].declaration.to_int();
    const name = tree.strings.get(tree.declarations[declaration].name);
    const last = if (std.mem.lastIndexOfScalar(u8, call.name, '.')) |dot|
        call.name[dot + 1 ..]
    else
        call.name;
    var matches = std.mem.eql(u8, name, last) and
        values_match(story, call.arguments, called.arguments, &transcript.heap);
    const waiting = story.waiting_use();
    if (call.wait and (waiting == null or waiting.?.routine != called.routine)) matches = false;
    if (matches) return;
    var came_buffer: [1024]u8 = undefined;
    var came: Writer = .fixed(&came_buffer);
    came.print("{s}(", .{name}) catch {};
    for (called.arguments, 0..) |argument, place| {
        if (place > 0) came.writeAll(", ") catch {};
        write_value(story, &came, argument, &transcript.heap) catch {};
    }
    came.writeAll(")") catch {};
    if (call.wait and waiting == null) came.writeAll(", and the run doesn't wait") catch {};
    runner.fail(line, "expected {s} {s}; came {s}", .{ kind, wanted.buffered(), came.buffered() });
}

/// Whether the values the story gave, their words on `heap`, are the literals expected.
pub fn values_match(
    story: *const Story,
    expected: []const Literal,
    actual: []const Value,
    heap: *const Heap,
) bool {
    if (expected.len != actual.len) return false;
    for (expected, actual) |literal, value| {
        if (!value_matches(story, literal, value, heap)) return false;
    }
    return true;
}

fn value_matches(story: *const Story, literal: Literal, value: Value, heap: *const Heap) bool {
    return switch (literal) {
        .whole => |whole| switch (value) {
            .whole => |actual| actual == whole,
            .decimal => |actual| actual == @as(f32, @floatFromInt(whole)),
            else => false,
        },
        .decimal => |decimal| value == .decimal and value.decimal == @as(f32, @floatCast(decimal)),
        .truth => |truth| value == .truth and value.truth == truth,
        .text => |text| value == .text and std.mem.eql(u8, heap.text_bytes(value.text), text),
        .item => |name| item_matches(story, name, value, heap),
    };
}

/// Whether `value` is a set of exactly the item `name` (§6.3: one item is a set of one).
fn item_matches(story: *const Story, name: []const u8, value: Value, heap: *const Heap) bool {
    if (value != .set) return false;
    var words: [64]u64 = undefined;
    var own: Heap = .{ .words = &words };
    const item = story.find_item(name) orelse return false;
    const expected = story.item_value(item, &own) catch return false;
    if (expected.set.words != value.set.words) return false;
    const actual_words = heap.words[value.set.start..][0..value.set.words];
    return std.mem.eql(u64, own.words[expected.set.start..][0..expected.set.words], actual_words);
}

fn write_literal(writer: *Writer, literal: Literal) Writer.Error!void {
    switch (literal) {
        .whole => |whole| try writer.print("{d}", .{whole}),
        .decimal => |decimal| try writer.print("{d}", .{decimal}),
        .truth => |truth| try writer.print("{}", .{truth}),
        .item => |item| try writer.print(".{s}", .{item}),
        .text => |text| try writer.print("\"{s}\"", .{text}),
    }
}

/// A value as it prints (§9), a text in quotes.
fn write_value(story: *const Story, writer: *Writer, value: Value, heap: *const Heap) !void {
    if (value == .text) return writer.print("\"{s}\"", .{heap.text_bytes(value.text)});
    var heap_copy = heap.*;
    const context: runtime.operators.Context = .{
        .heap = &heap_copy,
        .enums = &story.starting.enums_table,
    };
    assert(value != .reference);
    try runtime.operators.write_value(context, writer, value);
}
