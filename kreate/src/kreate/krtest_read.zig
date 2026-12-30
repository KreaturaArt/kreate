//! Reads a story test (spec §11.2): a tool file, `tests/NAME.krtest`, of one command a
//! line. The list of `expect options:` may wrap after a comma; blank lines and `//` comment
//! lines are skipped. The reader only reads: what a command names is checked against the
//! linked story by krtest_check.zig, and the runner plays it.
//!
//! Everything a script holds lives in its own fixed buffers, and its texts are slices of
//! the source or of its text buffer, so a script is read without allocating.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;

pub const commands_max = 4096;
pub const named_max = 4096;
pub const values_max = 4096;
pub const titles_max = 4096;
pub const items_max = 4096;
/// A command's line, its continuations joined.
pub const line_bytes_max = 4096;
pub const errors_max = 64;
pub const source_bytes_max = limits.file_bytes_max;

pub const Value = union(enum) {
    whole: i32,
    decimal: f64,
    truth: bool,
    /// An item by its name, without the dot.
    item: []const u8,
    /// The items of a set written out, `.hare + .moth`: none, `[]`, or two and more.
    items: []const []const u8,
    text: []const u8,

    /// The items the value names: none for a value that isn't a set.
    pub fn named_items(value: *const Value) []const []const u8 {
        return switch (value.*) {
            .item => |*name| name[0..1],
            .items => |names| names,
            else => &.{},
        };
    }
};

/// A setting, `name = value`, or a variable's path and value.
pub const Named = struct { name: []const u8, value: Value };

pub const Event = @import("events.zig").Kind;

pub const Start = struct { path: []const u8, settings: []const Named };

pub const Send = struct {
    event: Event,
    /// The actor's path: none for `happen`.
    actor: ?[]const u8,
    /// The item, without its dot: for `use` and `happen`.
    item: ?[]const u8,
    settings: []const Named,
};

/// `set PATH = VALUE`, or `set F(ARGS) = VALUE` for an extern function's result.
pub const Set = struct { path: []const u8, arguments: ?[]const Value, value: Value };

pub const Data = struct { path: []const u8, file: []const u8 };

/// `expect SPEAKER: (TONE) | TEXT`; any part may be absent, not all.
pub const Line = struct { speaker: ?[]const u8, tone: ?[]const u8, text: ?[]const u8 };

pub const Title = struct { text: []const u8, greyed: bool };

/// `expect call NAME(ARGS)`, or `expect wait NAME(ARGS)`.
pub const Call = struct { name: []const u8, arguments: []const Value, wait: bool };

/// `expect render PATH(SLOTS) | TEXT`: a line break of the text is written `\n`.
pub const Render = struct { path: []const u8, slots: []const Named, text: []const u8 };

pub const Action = union(enum) {
    seed: i32,
    /// None for `level` alone: no level loaded.
    level: ?[]const u8,
    start: Start,
    send: Send,
    set: Set,
    seen: []const u8,
    @"resume",
    language: []const u8,
    data: Data,
    pick_title: []const u8,
    /// From 1.
    pick_number: u32,
    save,
    load,
    expect_line: Line,
    expect_options: []const Title,
    expect_var: Named,
    expect_ended,
    expect_call: Call,
    expect_render: Render,

    /// Whether it acts on the story, or checks what came.
    pub fn acts(action: Action) bool {
        return switch (action) {
            .expect_line, .expect_options, .expect_var, .expect_ended => false,
            .expect_call, .expect_render => false,
            else => true,
        };
    }
};

pub const Command = struct {
    /// From 1: the command's first line.
    line: u32,
    action: Action,
};

pub const Error = struct { line: u32, column: u32, message: []const u8 };

/// A story test, read. It is large: a caller keeps one, and reads each file into it.
pub const Script = struct {
    commands: [commands_max]Command = undefined,
    commands_count: u32 = 0,
    named: [named_max]Named = undefined,
    named_count: u32 = 0,
    values: [values_max]Value = undefined,
    values_count: u32 = 0,
    titles: [titles_max]Title = undefined,
    titles_count: u32 = 0,
    items: [items_max][]const u8 = undefined,
    items_count: u32 = 0,
    /// Each command's text, its continuations joined, and the texts in it with their
    /// escapes worked out: at most twice the source.
    text: [2 * source_bytes_max]u8 = undefined,
    text_count: u32 = 0,
    errors: [errors_max]Error = undefined,
    errors_count: u32 = 0,
    /// More errors than `errors_max`, or commands than the buffers hold.
    errors_dropped: bool = false,

    pub fn list(script: *const Script) []const Command {
        return script.commands[0..script.commands_count];
    }

    pub fn failures(script: *const Script) []const Error {
        return script.errors[0..script.errors_count];
    }
};

/// Reads `source` into `script`, which it empties first: the commands, and the errors of
/// the lines that didn't read.
pub fn read(script: *Script, source: []const u8) void {
    script.commands_count = 0;
    script.named_count = 0;
    script.values_count = 0;
    script.titles_count = 0;
    script.items_count = 0;
    script.text_count = 0;
    script.errors_count = 0;
    script.errors_dropped = false;
    if (source.len > source_bytes_max) {
        add_error(script, 1, 1, "a story test is at most 1 MiB");
        return;
    }
    var lines = std.mem.splitScalar(u8, source, '\n');
    var number: u32 = 0;
    var joined: [line_bytes_max]u8 = undefined;
    while (lines.next()) |raw| {
        number += 1;
        assert(number <= source.len + 1);
        const first = trim(raw);
        if (first.len == 0 or std.mem.startsWith(u8, first, "//")) continue;
        const start_number = number;
        const wraps = is_option_list(first);
        var length: u32 = 0;
        var part = first;
        while (true) {
            const space: u32 = if (length > 0) 1 else 0;
            if (length + space + part.len > joined.len) {
                add_error(script, start_number, 1, "a command is at most 4096 bytes long");
                break;
            }
            if (length > 0) {
                joined[length] = ' ';
                length += 1;
            }
            @memcpy(joined[length..][0..part.len], part);
            length += @intCast(part.len);
            if (!wraps or part[part.len - 1] != ',') break;
            part = trim(lines.next() orelse break);
            number += 1;
            if (part.len == 0) break;
        }
        // A command's text is no longer than its lines, nor its texts.
        assert(script.text_count + length <= script.text.len);
        const text = script.text[script.text_count..][0..length];
        @memcpy(text, joined[0..length]);
        script.text_count += length;
        read_command(script, start_number, text);
    }
}

/// `expect options:`, whose list wraps after a comma: any other command that ends with one,
/// a printed line's text say, ends there.
fn is_option_list(line: []const u8) bool {
    var cursor: Cursor = .{ .script = undefined, .text = line };
    if (!std.mem.eql(u8, cursor.word(), "expect")) return false;
    return std.mem.eql(u8, cursor.word(), "options") and cursor.take(':');
}

/// How much of a script is used: what is read after it is given back with `release`.
pub const Mark = struct { named: u32, values: u32, titles: u32, items: u32, text: u32 };

pub fn mark_of(script: *const Script) Mark {
    return .{
        .named = script.named_count,
        .values = script.values_count,
        .titles = script.titles_count,
        .items = script.items_count,
        .text = script.text_count,
    };
}

/// Forgets what was read since `mark`: no action read since then may be used any more.
pub fn release(script: *Script, mark: Mark) void {
    assert(mark.named <= script.named_count and mark.values <= script.values_count);
    assert(mark.titles <= script.titles_count and mark.text <= script.text_count);
    assert(mark.items <= script.items_count);
    script.named_count = mark.named;
    script.values_count = mark.values;
    script.titles_count = mark.titles;
    script.items_count = mark.items;
    script.text_count = mark.text;
}

/// Reads one line, a console's, whose action holds what it names in `script` until it is
/// released: null for a blank line or a comment, and for a line that didn't read, whose
/// error is then the only one of `script.failures()`.
pub fn read_one(script: *Script, line: []const u8) ?Action {
    script.errors_count = 0;
    const trimmed = trim(line);
    if (trimmed.len == 0 or std.mem.startsWith(u8, trimmed, "//")) return null;
    if (trimmed.len > line_bytes_max) {
        add_error(script, 1, 1, "a command is at most 4096 bytes long");
        return null;
    }
    if (std.mem.indexOfScalar(u8, trimmed, '\n') != null) {
        add_error(script, 1, 1, "a command is one line");
        return null;
    }
    // The line, and its texts with their escapes worked out.
    if (script.text.len - script.text_count < 2 * trimmed.len) {
        add_error(script, 1, 1, "no more texts fit: the results that 'set' fixed fill them");
        return null;
    }
    const text = script.text[script.text_count..][0..trimmed.len];
    @memcpy(text, trimmed);
    script.text_count += @intCast(trimmed.len);
    return read_text_line(script, 1, text);
}

fn trim(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r");
}

fn add_error(script: *Script, line: u32, column: u32, message: []const u8) void {
    assert(line >= 1 and column >= 1);
    if (script.errors_count == script.errors.len) {
        script.errors_dropped = true;
        return;
    }
    script.errors[script.errors_count] = .{ .line = line, .column = column, .message = message };
    script.errors_count += 1;
}

const Failure = error{Syntax};

/// A command's text, read left to right; on a syntax error, `message` and `column` say
/// what and where.
const Cursor = struct {
    script: *Script,
    text: []const u8,
    position: u32 = 0,
    message: []const u8 = "",
    failed_at: u32 = 0,

    fn fail(cursor: *Cursor, message: []const u8) Failure {
        assert(message.len > 0);
        cursor.message = message;
        cursor.failed_at = cursor.position;
        return error.Syntax;
    }

    fn skip_spaces(cursor: *Cursor) void {
        while (cursor.position < cursor.text.len and cursor.text[cursor.position] == ' ') {
            cursor.position += 1;
        }
    }

    fn at_end(cursor: *Cursor) bool {
        cursor.skip_spaces();
        return cursor.position == cursor.text.len;
    }

    fn peek(cursor: *Cursor) ?u8 {
        cursor.skip_spaces();
        if (cursor.position == cursor.text.len) return null;
        return cursor.text[cursor.position];
    }

    /// Takes `byte` if it comes next.
    fn take(cursor: *Cursor, byte: u8) bool {
        if (cursor.peek() != byte) return false;
        cursor.position += 1;
        return true;
    }

    fn expect(cursor: *Cursor, byte: u8, message: []const u8) Failure!void {
        if (!cursor.take(byte)) return cursor.fail(message);
    }

    /// A word: letters, digits and `_`.
    fn word(cursor: *Cursor) []const u8 {
        cursor.skip_spaces();
        const start = cursor.position;
        while (cursor.position < cursor.text.len and is_name_byte(cursor.text[cursor.position])) {
            cursor.position += 1;
        }
        return cursor.text[start..cursor.position];
    }

    /// A path: words joined by dots.
    fn path(cursor: *Cursor) Failure![]const u8 {
        cursor.skip_spaces();
        const start = cursor.position;
        while (true) {
            if (cursor.word().len == 0) return cursor.fail("a path is names joined by dots");
            if (cursor.position == cursor.text.len or cursor.text[cursor.position] != '.') break;
            cursor.position += 1;
        }
        return cursor.text[start..cursor.position];
    }

    /// The rest of the command, trimmed.
    fn rest(cursor: *Cursor) []const u8 {
        cursor.skip_spaces();
        const result = trim(cursor.text[cursor.position..]);
        cursor.position = @intCast(cursor.text.len);
        return result;
    }

    fn end(cursor: *Cursor) Failure!void {
        if (!cursor.at_end()) return cursor.fail("the command ends here");
    }
};

fn is_name_byte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

/// The action of a command's `text`, or null with its error added.
fn read_text_line(script: *Script, line: u32, text: []const u8) ?Action {
    assert(text.len > 0);
    var cursor: Cursor = .{ .script = script, .text = text };
    return read_action(&cursor) catch {
        add_error(script, line, cursor.failed_at + 1, cursor.message);
        return null;
    };
}

fn read_command(script: *Script, line: u32, text: []const u8) void {
    const action = read_text_line(script, line, text) orelse return;
    if (script.commands_count == script.commands.len) {
        script.errors_dropped = true;
        add_error(script, line, 1, "a story test holds at most 4096 commands");
        return;
    }
    script.commands[script.commands_count] = .{ .line = line, .action = action };
    script.commands_count += 1;
}

/// The commands that act.
const Verb = enum {
    seed,
    level,
    start,
    send,
    set,
    seen,
    @"resume",
    language,
    data,
    pick,
    save,
    load,
};

/// Whether `line` begins as a command that acts does, whatever follows.
pub fn names_command(line: []const u8) bool {
    var cursor: Cursor = .{ .script = undefined, .text = line };
    return std.meta.stringToEnum(Verb, cursor.word()) != null;
}

fn read_action(cursor: *Cursor) Failure!Action {
    const verb = cursor.word();
    if (std.mem.eql(u8, verb, "expect")) return read_expect(cursor);
    const known = std.meta.stringToEnum(Verb, verb) orelse {
        cursor.position = 0;
        return cursor.fail("no such command: the commands are in spec §11.2");
    };
    const action: Action = switch (known) {
        .seed => .{ .seed = try read_whole(cursor) },
        .level => .{ .level = if (cursor.at_end()) null else try cursor.path() },
        .start => .{ .start = try read_start(cursor) },
        .send => .{ .send = try read_send(cursor) },
        .set => .{ .set = try read_set(cursor) },
        .seen => .{ .seen = try cursor.path() },
        .@"resume" => .@"resume",
        .language => .{ .language = try read_word(cursor, "a language is a code: 'de'") },
        .data => .{ .data = .{ .path = try cursor.path(), .file = try read_text(cursor) } },
        .pick => if (cursor.peek() == '"')
            .{ .pick_title = try read_text(cursor) }
        else
            .{ .pick_number = try read_count(cursor) },
        .save => .save,
        .load => .load,
    };
    try cursor.end();
    return action;
}

fn read_word(cursor: *Cursor, message: []const u8) Failure![]const u8 {
    const found = cursor.word();
    if (found.len == 0) return cursor.fail(message);
    return found;
}

fn read_whole(cursor: *Cursor) Failure!i32 {
    cursor.skip_spaces();
    const start = cursor.position;
    _ = cursor.take('-');
    _ = cursor.word();
    return std.fmt.parseInt(i32, cursor.text[start..cursor.position], 10) catch {
        cursor.position = start;
        return cursor.fail("a whole number, 32-bit signed");
    };
}

/// `pick N`: from 1.
fn read_count(cursor: *Cursor) Failure!u32 {
    cursor.skip_spaces();
    const start = cursor.position;
    const count = std.fmt.parseInt(u32, cursor.word(), 10) catch 0;
    if (count == 0) {
        cursor.position = start;
        return cursor.fail("a pick is \"TITLE\" or the option's number, from 1");
    }
    return count;
}

/// `"text"`, with `\"` and `\\`, in the script's text buffer.
fn read_text(cursor: *Cursor) Failure![]const u8 {
    try cursor.expect('"', "a text stands in double quotes");
    const script = cursor.script;
    const start = script.text_count;
    while (cursor.position < cursor.text.len) : (cursor.position += 1) {
        var byte = cursor.text[cursor.position];
        if (byte == '"') {
            cursor.position += 1;
            return script.text[start..script.text_count];
        }
        if (byte == '\\') {
            cursor.position += 1;
            if (cursor.position == cursor.text.len) break;
            byte = cursor.text[cursor.position];
            if (byte != '"' and byte != '\\') {
                return cursor.fail("a text escapes '\"' and '\\' only");
            }
        }
        // The buffer holds twice the source: its commands and their texts.
        assert(script.text_count < script.text.len);
        script.text[script.text_count] = byte;
        script.text_count += 1;
    }
    return cursor.fail("a text ends with '\"'");
}

/// A literal: a whole or decimal number, `true` or `false`, a text, or a set: an item
/// `.name`, several, `.hare + .moth`, or none, `[]`.
fn read_value(cursor: *Cursor) Failure!Value {
    const byte = cursor.peek() orelse return cursor.fail("a value comes here");
    if (byte == '"') return .{ .text = try read_text(cursor) };
    if (byte == '.') return read_items(cursor);
    if (byte == '[') {
        cursor.position += 1;
        try cursor.expect(']', "'[]' is the empty set; items are added: '.hare + .moth'");
        return .{ .items = &.{} };
    }
    if (byte == '-' or std.ascii.isDigit(byte)) return read_number(cursor);
    const found = cursor.word();
    if (std.mem.eql(u8, found, "true")) return .{ .truth = true };
    if (std.mem.eql(u8, found, "false")) return .{ .truth = false };
    return cursor.fail("a value is a number, true or false, an item '.name' or a \"text\"");
}

/// `.name`, or `.name + .name …`.
fn read_items(cursor: *Cursor) Failure!Value {
    const script = cursor.script;
    const start = script.items_count;
    // A command's bytes bound the names in it.
    while (true) {
        try cursor.expect('.', "an item is '.name'");
        const name = try read_word(cursor, "an item is '.name'");
        if (script.items_count == script.items.len) return cursor.fail("too many items");
        script.items[script.items_count] = name;
        script.items_count += 1;
        if (!cursor.take('+')) break;
    }
    const names = script.items[start..script.items_count];
    return if (names.len == 1) .{ .item = names[0] } else .{ .items = names };
}

fn read_number(cursor: *Cursor) Failure!Value {
    const start = cursor.position;
    _ = cursor.take('-');
    _ = cursor.word();
    if (cursor.position < cursor.text.len and cursor.text[cursor.position] == '.') {
        cursor.position += 1;
        _ = cursor.word();
        const decimal = std.fmt.parseFloat(f64, cursor.text[start..cursor.position]) catch
            return cursor.fail("a decimal number: '1.5'");
        return .{ .decimal = decimal };
    }
    const whole = std.fmt.parseInt(i32, cursor.text[start..cursor.position], 10) catch
        return cursor.fail("a whole number, 32-bit signed");
    return .{ .whole = whole };
}

fn read_start(cursor: *Cursor) Failure!Start {
    const path = try cursor.path();
    return .{ .path = path, .settings = try read_settings(cursor) };
}

/// `(name = value, …)` after a `start` or `expect render` path, or nothing.
fn read_settings(cursor: *Cursor) Failure![]const Named {
    if (!cursor.take('(')) return &.{};
    const start = cursor.script.named_count;
    if (!cursor.take(')')) {
        while (true) {
            try read_setting(cursor);
            if (cursor.take(')')) break;
            try cursor.expect(',', "settings are 'name = value', apart by commas");
        }
    }
    return cursor.script.named[start..cursor.script.named_count];
}

fn read_setting(cursor: *Cursor) Failure!void {
    const name = try read_word(cursor, "a setting is 'name = value'");
    try cursor.expect('=', "a setting is 'name = value'");
    const value = try read_value(cursor);
    const script = cursor.script;
    if (script.named_count == script.named.len) return cursor.fail("too many settings");
    script.named[script.named_count] = .{ .name = name, .value = value };
    script.named_count += 1;
}

/// `talk(P)`, `near(P)`, `enter(P)`, `use(P, .item)` or `happen(.item)`, each with
/// settings after its arguments.
fn read_send(cursor: *Cursor) Failure!Send {
    const name = cursor.word();
    const event = std.meta.stringToEnum(Event, name) orelse
        return cursor.fail("an event is talk, near, enter, use or happen");
    try cursor.expect('(', "an event's arguments stand in parentheses");
    var send: Send = .{ .event = event, .actor = null, .item = null, .settings = &.{} };
    if (event != .happen) send.actor = try cursor.path();
    if (event == .use) try cursor.expect(',', "'use' takes an actor and an item");
    if (event == .use or event == .happen) {
        try cursor.expect('.', "an item is '.name'");
        send.item = try read_word(cursor, "an item is '.name'");
    }
    const start = cursor.script.named_count;
    while (!cursor.take(')')) {
        try cursor.expect(',', "settings follow the event's arguments, apart by commas");
        try read_setting(cursor);
    }
    send.settings = cursor.script.named[start..cursor.script.named_count];
    return send;
}

fn read_set(cursor: *Cursor) Failure!Set {
    const path = try cursor.path();
    var arguments: ?[]const Value = null;
    if (cursor.take('(')) arguments = try read_arguments(cursor);
    try cursor.expect('=', "'set PATH = VALUE', or 'set F(ARGS) = VALUE'");
    return .{ .path = path, .arguments = arguments, .value = try read_value(cursor) };
}

/// The values up to `)`, after the `(`.
fn read_arguments(cursor: *Cursor) Failure![]const Value {
    const script = cursor.script;
    const start = script.values_count;
    if (cursor.take(')')) return script.values[start..start];
    while (true) {
        const value = try read_value(cursor);
        if (script.values_count == script.values.len) return cursor.fail("too many arguments");
        script.values[script.values_count] = value;
        script.values_count += 1;
        if (cursor.take(')')) break;
        try cursor.expect(',', "arguments stand apart by commas");
    }
    return script.values[start..script.values_count];
}

fn read_expect(cursor: *Cursor) Failure!Action {
    const mark = cursor.position;
    const word = cursor.word();
    if (std.mem.eql(u8, word, "options") and cursor.take(':')) {
        return .{ .expect_options = try read_titles(cursor) };
    }
    if (std.mem.eql(u8, word, "var")) {
        const path = try cursor.path();
        try cursor.expect('=', "'expect var PATH == VALUE'");
        try cursor.expect('=', "'expect var PATH == VALUE'");
        const value = try read_value(cursor);
        try cursor.end();
        return .{ .expect_var = .{ .name = path, .value = value } };
    }
    if (std.mem.eql(u8, word, "ended")) {
        try cursor.end();
        return .expect_ended;
    }
    if (std.mem.eql(u8, word, "call") or std.mem.eql(u8, word, "wait")) {
        const name = try cursor.path();
        try cursor.expect('(', "'expect call NAME(ARGS)'");
        const arguments = try read_arguments(cursor);
        try cursor.end();
        const wait = std.mem.eql(u8, word, "wait");
        return .{ .expect_call = .{ .name = name, .arguments = arguments, .wait = wait } };
    }
    if (std.mem.eql(u8, word, "render") and cursor.peek() != ':') {
        const path = try cursor.path();
        const slots = try read_settings(cursor);
        try cursor.expect('|', "'expect render PATH(SLOTS) | TEXT'");
        return .{ .expect_render = .{ .path = path, .slots = slots, .text = cursor.rest() } };
    }
    cursor.position = mark;
    return .{ .expect_line = try read_line(cursor) };
}

/// `"A", ~"B"`: the menu, in order; `~` marks a greyed option.
fn read_titles(cursor: *Cursor) Failure![]const Title {
    const script = cursor.script;
    const start = script.titles_count;
    while (true) {
        const greyed = cursor.take('~');
        const text = try read_text(cursor);
        if (script.titles_count == script.titles.len) return cursor.fail("too many options");
        script.titles[script.titles_count] = .{ .text = text, .greyed = greyed };
        script.titles_count += 1;
        if (cursor.at_end()) break;
        try cursor.expect(',', "options stand apart by commas");
    }
    return script.titles[start..script.titles_count];
}

/// `SPEAKER: (TONE) | TEXT`, `SPEAKER: (TONE)`, `SPEAKER: | TEXT` or `| TEXT`.
fn read_line(cursor: *Cursor) Failure!Line {
    var line: Line = .{ .speaker = null, .tone = null, .text = null };
    if (cursor.peek() != '|') {
        line.speaker = try cursor.path();
        try cursor.expect(':', "'expect SPEAKER: (TONE) | TEXT', or 'expect | TEXT'");
        if (cursor.take('(')) {
            line.tone = try read_word(cursor, "a tone is a name");
            try cursor.expect(')', "a tone ends with ')'");
        }
    }
    if (cursor.take('|')) {
        line.text = cursor.rest();
    } else if (line.tone == null) {
        return cursor.fail("a line expected has a tone or a text: '| TEXT'");
    }
    try cursor.end();
    return line;
}
