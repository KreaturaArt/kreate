//! The story-wide limits of spec §13.1 the link checks (story_tree.zig, story_tools.zig,
//! story_event_data.zig), each at its limit and one past it.

const std = @import("std");
const limits = @import("core").limits;
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

var sources: [2][1024 * 1024]u8 = undefined;

/// `format` written `count` times, its `{[i]d}` the index, after `head`, in source `slot`.
fn repeated(
    slot: u32,
    head: []const u8,
    comptime format: []const u8,
    count: u32,
) ![]const u8 {
    var writer: std.Io.Writer = .fixed(&sources[slot]);
    try writer.writeAll(head);
    for (0..count) |index| try writer.print(format, .{ .i = index });
    return writer.buffered();
}

/// A story of `format` `count` times in story.krt: past the limit, then at it.
fn expect_limit(comptime format: []const u8, limit: u32, expected: []const u8) !void {
    const over = try repeated(0, "", format, limit + 1);
    try expect_diagnostics(&.{.{ .path = "story.krt", .bytes = over }}, expected);
    const at = try repeated(0, "", format, limit);
    try expect_diagnostics(&.{.{ .path = "story.krt", .bytes = at }}, "");
}

test "§13.1: a story declares at most 4096 variables" {
    try expect_limit("var v{[i]d} = 1\n", limits.variables_max,
        \\.: a story declares at most 4096 variables
        \\
    );
}

test "§13.1: a story declares at most 1024 areas" {
    const area = "area a{[i]d}\n    cue c\n        | A.\n    end cue\nend area\n";
    try expect_limit(area, limits.areas_per_story_max,
        \\.: a story declares at most 1024 areas
        \\
    );
}

test "§13.1: a story declares at most 256 characters, and 256 actors" {
    try expect_limit("character c{[i]d}\n    | C\nend character\n", limits.characters_max,
        \\.: a story declares at most 256 characters
        \\.: a story declares at most 256 characters and props
        \\
    );
    try expect_limit("actor p{[i]d} \"P{[i]d}\"\n", limits.actors_max,
        \\.: a story declares at most 256 characters and props
        \\
    );
}

test "§13.1: a story declares at most 1024 extern functions" {
    try expect_limit("extern function f{[i]d} = 1\n", limits.extern_functions_max,
        \\.: a story declares at most 1024 extern functions
        \\
    );
}

/// A cue whose lines hold `count` inline variations, 70 a line.
fn sites(count: u32) ![]const u8 {
    var writer: std.Io.Writer = .fixed(&sources[0]);
    try writer.writeAll("area a\n    cue c\n");
    var written: u32 = 0;
    while (written < count) {
        try writer.writeAll("        |");
        var line: u32 = 0;
        while (line < 70 and written < count) : ({
            line += 1;
            written += 1;
        }) try writer.writeAll(" {@cycle:a/b}");
        try writer.writeAll("\n");
    }
    try writer.writeAll("    end cue\nend area\n");
    return writer.buffered();
}

test "§13.1: a story holds at most 16384 variation sites" {
    const over = try sites(limits.variation_sites_max + 1);
    try expect_diagnostics(&.{.{ .path = "story.krt", .bytes = over }},
        \\.: a story holds at most 16384 variation sites
        \\
    );
    const at = try sites(limits.variation_sites_max);
    try expect_diagnostics(&.{.{ .path = "story.krt", .bytes = at }}, "");
}

test "§13.1: an enum of the data holds at most 1024 items" {
    const schema = "/// kreate: enum Big\n$ = {:}int\n";
    const over = try repeated(1, "{\n", "    \"k{[i]d}\": 1,\n", limits.items_per_enum_max + 1);
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "big.ziggy", .bytes = try close(over) },
        .{ .path = "big.ziggy-schema", .bytes = schema },
    },
        \\big.ziggy:2:5: enum 'Big' has more than 1024 items
        \\
    );
    const at = try repeated(1, "{\n", "    \"k{[i]d}\": 1,\n", limits.items_per_enum_max);
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "big.ziggy", .bytes = try close(at) },
        .{ .path = "big.ziggy-schema", .bytes = schema },
    }, "");
}

/// The map in `sources[1]` closed with `}`.
fn close(map: []const u8) ![]const u8 {
    const end = map.len;
    const closing = "}\n";
    @memcpy(sources[1][end..][0..closing.len], closing);
    return sources[1][0 .. end + closing.len];
}
