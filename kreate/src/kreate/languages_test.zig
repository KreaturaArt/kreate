//! A story's source language (spec §3.7.1, §10.1.5): its plural forms, decimal sign and list
//! separator in lines, options, starting values and data's plural texts, and raw values in
//! tags.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");

const Entry = compiler.story_files.Entry;

/// The transcript of a run of `source` from area `a`, its manifest naming `languages`.
fn transcript_of(
    arena: std.mem.Allocator,
    source: []const u8,
    languages: []const u8,
    more: []const Entry,
) ![]const u8 {
    const manifest = try std.fmt.allocPrint(arena, ".{{ .languages = [{s}] }}\n", .{languages});
    const own = [_]Entry{
        .{ .path = "story.krt", .bytes = source },
        .{ .path = "story.ziggy", .bytes = manifest },
        .{
            .path = "story.ziggy-schema",
            .bytes = compiler.story_templates.manifest.schema,
        },
    };
    const entries = try std.mem.concat(arena, Entry, &.{ &own, more });
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    return kreate_testing.transcript(arena, story, "a", &.{});
}

fn expect_line(transcript: []const u8, line: []const u8) !void {
    if (std.mem.indexOf(u8, transcript, line) != null) return;
    std.debug.print("no '{s}' in:\n{s}", .{ line, transcript });
    return error.TestUnexpectedResult;
}

const polish =
    \\enum Kind: .miecz, .tarcza
    \\var label = "x " + 0.5
    \\function hares(n) = | {n} {@plural(n): zając / zające / zajęcy / zająca}
    \\area a
    \\    cue c
    \\        | {hares(1)}, {hares(3)}, {hares(5)}, {hares(22)}, {hares(1.5)}.
    \\        | {hares(2.0)}, {hares(0 - 1)}.
    \\        | {[.miecz, .tarcza]}, {label}.
    \\        # volume: {0.5}
    \\        do ? Zapłać {2.5}
    \\            finish
    \\    end cue
    \\end area
    \\
;

test "§10.1.2, §10.1.5: a story prints as its source language does" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const printed = try transcript_of(arena, polish, "\"pl\", \"en\"", &.{});
    try expect_line(printed, "1 zając, 3 zające, 5 zajęcy, 22 zające, 1,5 zająca.");
    // A decimal without a fraction prints as a whole number and counts as one.
    try expect_line(printed, "2 zające, -1 zając.");
    try expect_line(printed, "miecz, tarcza, x 0,5.");
    try expect_line(printed, "Zapłać 2,5");
    // A tag's values are the same in every language (§9.4.3).
    try expect_line(printed, "volume: 0.5");
}

const japanese =
    \\enum Kind: .ken, .tate
    \\area a
    \\    cue c
    \\        | {[.ken, .tate]} {1.5}{@plural(1): 本}{@plural_of(1, cards.owl.many)}
    \\    end cue
    \\end area
    \\
;

test "a language with one plural form, and data's plural texts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const printed = try transcript_of(arena, japanese, "\"ja\"", &.{
        .{ .path = "cards.ziggy", .bytes = "{ \"owl\": .{ .many = [\"羽\"] } }\n" },
        .{ .path = "cards.ziggy-schema", .bytes = "$ = {:}Card\n\nstruct Card {\n" ++
            "    /// kreate: plural\n    many: []bytes,\n}\n" },
    });
    try expect_line(printed, "ken、tate 1.5本羽");
}

const german =
    \\area a
    \\    cue c
    \\        | Eins.
    \\        # title: {1.5} Meter
    \\        # part: {1.5}
    \\    end cue
    \\end area
    \\
;

test "§10.1.4: a tag whose key is marked text prints as a line does" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const printed = try transcript_of(arena, german, "\"de_AT\"", &.{
        .{ .path = "tags.ziggy-schema", .bytes = "$ = Tags\n\nstruct Tags {\n" ++
            "    /// kreate: text\n    title: bytes,\n    part: float,\n}\n" },
    });
    try expect_line(printed, "title: 1,5 Meter");
    try expect_line(printed, "part: 1.5");
}
