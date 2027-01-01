//! What a story test does up to a line (spec §11.2.3), for the player to begin with: its commands
//! without what it expects.

const std = @import("std");

/// Writes the commands of `text` up to the line `line`, from 0, that act, a line each.
pub fn write(text: []const u8, line: u32, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    var lines = std.mem.splitScalar(u8, text, '\n');
    // The list of `expect options:` goes on after a comma, and ends at a blank line.
    var is_list = false;
    for (0..@as(usize, line) + 1) |_| {
        const command = std.mem.trim(u8, lines.next() orelse return, " \t\r");
        if (is_list) {
            is_list = std.mem.endsWith(u8, command, ",");
            continue;
        }
        if (command.len == 0 or std.mem.startsWith(u8, command, "//")) continue;
        if (after_word(command, "expect")) |expected| {
            const titles = after_word(expected, "options") orelse continue;
            is_list = std.mem.startsWith(u8, titles, ":") and std.mem.endsWith(u8, titles, ",");
            continue;
        }
        try writer.print("{s}\n", .{command});
    }
}

/// What follows `word` at the start of `text`, or null where that is another word.
fn after_word(text: []const u8, word: []const u8) ?[]const u8 {
    const rest = std.mem.cutPrefix(u8, text, word) orelse return null;
    if (rest.len > 0 and (std.ascii.isAlphanumeric(rest[0]) or rest[0] == '_')) return null;
    return std.mem.trimStart(u8, rest, " \t");
}

test "the commands of a story test up to a line" {
    const text =
        \\// A comment, with a comma,
        \\seed 3
        \\
        \\  start stall
        \\expect options: "Buy",
        \\    "pick 2",
        \\    "Leave"
        \\pick "Buy"
        \\expect hollis: | Yes,
        \\expectation
        \\pick 1
    ;
    const cases = [_]struct { u32, []const u8 }{
        .{ 0, "" },
        .{ 3, "seed 3\nstart stall\n" },
        .{ 6, "seed 3\nstart stall\n" },
        .{ 7, "seed 3\nstart stall\npick \"Buy\"\n" },
        .{ 99, "seed 3\nstart stall\npick \"Buy\"\nexpectation\npick 1\n" },
    };
    for (cases) |case| {
        var buffer: [128]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try write(text, case[0], &writer);
        try std.testing.expectEqualStrings(case[1], writer.buffered());
    }
}
