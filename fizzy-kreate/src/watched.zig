//! The expressions that the writer watches (spec §11.6.3), which fizzy's settings keep for each
//! story: a line each, `STORY<tab>EXPRESSION`, where STORY is the path of the story's folder or
//! of its one script. The service has those of the story that plays, and this sees to it that it
//! has the ones that the settings have.

const std = @import("std");
const assert = std.debug.assert;
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const player = @import("player.zig");
const settings = @import("settings.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const count_max = boundary.watches_max;

/// The scene that the service was last told at: it is told once, and answers with a new one.
var told_at: u64 = 0;

/// Tells the service what to watch in the story that plays, unless it knows. Called at the top
/// of each frame.
pub fn follow() void {
    const scene = player.current();
    const story = scene.story.slice();
    if (scene.state == .closed or story.len == 0 or told_at == scene.number) return;
    var buffer: [boundary.words_bytes_max]u8 = undefined;
    const words = words_of(settings.watched_expressions(), story, &buffer);
    const are_below = words.len > 0 and settings.shows_watches();
    if (is_same(words, scene.watches.slice()) and are_below == scene.has_watches_below) return;
    told_at = scene.number;
    player.watch(words, are_below);
}

/// The settings are others: what the service has may not be theirs.
pub fn settings_changed() void {
    told_at = 0;
}

fn is_same(words: []const u8, watches: []const boundary.Watch) bool {
    var lines = std.mem.tokenizeScalar(u8, words, '\n');
    for (watches) |*watch| {
        const line = lines.next() orelse return false;
        if (!std.mem.eql(u8, line, watch.text.slice())) return false;
    }
    return lines.next() == null;
}

pub const Change = enum {
    done,
    /// There are too many, or they are too long.
    no_room,
};

/// Has `text` in the place of the watch at `index`, or as one more where `index` is their count.
/// An empty one goes.
pub fn change(index: u32, text: []const u8) Change {
    const scene = player.current();
    const story = scene.story.slice();
    assert(story.len > 0);
    const arena = sdk.host().arena();
    const before = settings.watched_expressions();
    const after = with_change(arena, before, story, index, text) catch return .no_room;
    settings.set_watched_expressions(after);
    settings_changed();
    return .done;
}

/// The expression of a line of the setting's, if it is one of `story`'s.
fn expression_in(line: []const u8, story: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, line, story)) return null;
    const rest = line[story.len..];
    if (rest.len == 0 or rest[0] != '\t') return null;
    const expression = std.mem.trim(u8, rest[1..], " \t\r");
    return if (expression.len == 0) null else expression;
}

/// The expressions of `story` in `setting`, a line each, as many as can be watched.
fn words_of(
    setting: []const u8,
    story: []const u8,
    buffer: *[boundary.words_bytes_max]u8,
) []const u8 {
    var words: Writer = .fixed(buffer);
    var count: u32 = 0;
    var lines = std.mem.tokenizeScalar(u8, setting, '\n');
    while (lines.next()) |line| {
        const expression = expression_in(line, story) orelse continue;
        if (count == count_max or words.end + expression.len + 1 > buffer.len) break;
        words.print("{s}\n", .{expression}) catch unreachable;
        count += 1;
    }
    return words.buffered();
}

/// `setting` with another expression `text` at `index` of those of `story`.
fn with_change(
    arena: Allocator,
    setting: []const u8,
    story: []const u8,
    index: u32,
    text: []const u8,
) error{ OutOfMemory, NoRoom }![]const u8 {
    const expression = try one_line(arena, text);
    var after: Writer.Allocating = .init(arena);
    var count: u32 = 0;
    var bytes: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, setting, '\n');
    while (lines.next()) |line| {
        var kept = expression_in(line, story) orelse {
            after.writer.print("{s}\n", .{line}) catch return error.OutOfMemory;
            continue;
        };
        if (count == index) kept = expression;
        count += 1;
        bytes += kept.len + 1;
        try add_line(&after.writer, story, kept);
    }
    assert(index <= count);
    if (index == count) {
        try add_line(&after.writer, story, expression);
        count += 1;
        bytes += expression.len + 1;
    }
    if (expression.len > 0 and (count > count_max or bytes > boundary.words_bytes_max)) {
        return error.NoRoom;
    }
    return after.written();
}

fn add_line(writer: *Writer, story: []const u8, expression: []const u8) error{OutOfMemory}!void {
    if (expression.len == 0) return;
    writer.print("{s}\t{s}\n", .{ story, expression }) catch return error.OutOfMemory;
}

/// `text` without what ends a line, such as one that was pasted has.
fn one_line(arena: Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    const line = try arena.dupe(u8, text);
    for (line) |*byte| {
        if (std.ascii.isControl(byte.*)) byte.* = ' ';
    }
    return std.mem.trim(u8, line, " ");
}

const testing = std.testing;

test "each story has its own expressions in the setting" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var setting: []const u8 = "";
    const Step = struct { []const u8, u32, []const u8, []const u8 };
    for ([_]Step{
        .{ "/a/", 0, "coins", "coins\n" },
        .{ "/a/b/", 0, "day", "day\n" },
        .{ "/a/", 1, " hours *\n2 ", "coins\nhours * 2\n" },
        .{ "/a/", 0, "coins + 1", "coins + 1\nhours * 2\n" },
        .{ "/a/", 0, "", "hours * 2\n" },
        .{ "/a/b/", 1, "", "day\n" },
        .{ "/a/b/", 0, "", "" },
        .{ "/a/", 1, "day", "hours * 2\nday\n" },
    }) |step| {
        const story, const index, const text, const expected = step;
        setting = try with_change(arena, setting, story, index, text);
        var buffer: [boundary.words_bytes_max]u8 = undefined;
        try testing.expectEqualStrings(expected, words_of(setting, story, &buffer));
    }
    try testing.expectEqualStrings("/a/\thours * 2\n/a/\tday\n", setting);
}

test "no more than can be watched" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var setting: []const u8 = "";
    for (0..count_max) |index| {
        setting = try with_change(arena, setting, "/a/", @intCast(index), "1");
    }
    try testing.expectError(error.NoRoom, with_change(arena, setting, "/a/", count_max, "1"));
    const long: [boundary.words_bytes_max - 2 * count_max + 1]u8 = @splat('1');
    _ = try with_change(arena, setting, "/a/", 0, long[0 .. long.len - 1]);
    try testing.expectError(error.NoRoom, with_change(arena, setting, "/a/", 0, &long));
    // One that was written by hand can hold more.
    const lines: [count_max + 1][5]u8 = @splat("/a/\t1".*);
    const by_hand = try std.mem.join(arena, "\n", &.{ setting, &lines[0], &lines[1] });
    var buffer: [boundary.words_bytes_max]u8 = undefined;
    try testing.expectEqual(2 * count_max, words_of(by_hand, "/a/", &buffer).len);
}

test "what the service has is compared line by line" {
    const watches = [_]boundary.Watch{ .{ .text = .of("a") }, .{ .text = .of("b") } };
    try testing.expect(is_same("a\nb\n", &watches));
    try testing.expect(is_same("", &.{}));
    for ([_][]const u8{ "", "a\n", "a\nc\n", "a\nb\nc\n" }) |words| {
        try testing.expect(!is_same(words, &watches));
    }
}
