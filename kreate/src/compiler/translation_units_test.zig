//! The translation units (translation_units.zig, spec §10.2, §10.4): every sample's as its
//! golden, and a test for each thing a unit carries that they don't show.

const std = @import("std");
const testing = std.testing;
const story_testing = @import("story_testing.zig");
const story_tree_test = @import("story_tree_test.zig");
const story_files = @import("story_files.zig");

const Entry = story_files.Entry;

test "every sample story's translation units are its golden dump" {
    try story_tree_test.expect_golden_dumps("units", story_testing.units_text);
}

fn expect_units(entries: []const Entry, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, try story_testing.units_text(entries));
}

test "§10.2.4: an unnamed option's lines belong to its cue, a named one's to itself" {
    try expect_units(&.{.{ .path = "story.krt", .bytes =
        \\area pier
        \\cue ferry
        \\    needs @random(1, 2) == 1
        \\    /// The ferry is late.
        \\    ask
        \\        do stay ? Stay
        \\            needs 1 < 2
        \\            wants (1 + 2) * 3 == @max(1,
        \\                2) // enough
        \\            else: | You can't.
        \\            | You stay.
        \\            ask
        \\                do ? Wait
        \\                    | You wait.
        \\                    ask
        \\                        do sleep ? Sleep
        \\                            | You sleep.
        \\                    end ask
        \\            end ask
        \\    end ask
        \\end cue
        \\end area
        \\
    }},
        \\pier.ferry · title 1 of 2 · eaf56baf at story.krt:13:20
        \\    Wait
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    wants (1 + 2) * 3 == @max(1, 2)
        \\    the cue plays once a visit
        \\pier.ferry · text 2 of 2 · 3d5cb2a8 at story.krt:14:21
        \\    You wait.
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    wants (1 + 2) * 3 == @max(1, 2)
        \\    the cue plays once a visit
        \\pier.sleep · title 1 of 2 · bc8d1d95 at story.krt:16:34
        \\    Sleep
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    wants (1 + 2) * 3 == @max(1, 2)
        \\    the cue plays once a visit
        \\pier.sleep · text 2 of 2 · 07b1fd4d at story.krt:17:29
        \\    You sleep.
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    wants (1 + 2) * 3 == @max(1, 2)
        \\    the cue plays once a visit
        \\pier.stay · title 1 of 3 · 936db0a9 at story.krt:6:17
        \\    Stay
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    the cue plays once a visit
        \\pier.stay · text 2 of 3 · 106d73c7 at story.krt:10:19
        \\    You can't.
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    wants (1 + 2) * 3 == @max(1, 2)
        \\    refused
        \\    the cue plays once a visit
        \\pier.stay · text 3 of 3 · cd852c11 at story.krt:11:13
        \\    You stay.
        \\    needs @random(1, 2) == 1
        \\    needs 1 < 2
        \\    wants (1 + 2) * 3 == @max(1, 2)
        \\    the cue plays once a visit
        \\
    );
}

test "§10.4: a line's length limit, its notes, and those of its cue and its speaker" {
    try expect_units(&.{
        .{ .path = "story.krt", .bytes =
        \\/// A story for a test.
        \\# title: A { if 1 < 2: long / short } day
        \\# author: nobody
        \\/// It has one cue.
        \\
        \\extern routine wave
        \\/// The game waves.
        \\    | A wave.
        \\end routine
        \\
        \\character wren
        \\    | Wren
        \\    # length_max: 8
        \\    /// She sells spices.
        \\end character
        \\
        \\area pier
        \\cue ferry again
        \\    /// At dusk.
        \\    /// It rains.
        \\    wren: (sharp) | Hello, {  1 + 2 }!  
        \\    /// She shouts.
        \\    # length_max: 24
        \\    /// It carries.
        \\    # length_max: 20
        \\    | A line \/ a slash\
        \\end cue
        \\end area
        \\
        },
        .{ .path = "tags.ziggy-schema", .bytes =
        \\$ = Tags
        \\struct Tags {
        \\    /// kreate: text 30
        \\    /// The story's name.
        \\    title: bytes,
        \\    author: bytes,
        \\    length_max: int,
        \\}
        \\
        },
    },
        \\the story · tag 1 of 1 · b5708277 at story.krt:2:1
        \\    A { if 1 < 2: long / short } day
        \\    header's note A story for a test.
        \\    header's note It has one cue.
        \\    at most 30
        \\pier.ferry · text 1 of 2 · b78f42ee at story.krt:21:19
        \\    Hello, {  1 + 2 }!
        \\    speaker wren, Wren (sharp)
        \\    speaker's note She sells spices.
        \\    note She shouts.
        \\    note It carries.
        \\    header's note At dusk.
        \\    header's note It rains.
        \\    at most 20
        \\    the cue plays again and again
        \\pier.ferry · text 2 of 2 · bb0c812b at story.krt:26:5
        \\    A line \/ a slash\
        \\    header's note At dusk.
        \\    header's note It rains.
        \\    the cue plays again and again
        \\wave · text 1 of 1 · a3b1d9b2 at story.krt:8:5
        \\    A wave.
        \\    header's note The game waves.
        \\wren · name 1 of 1 · f6743b93 at story.krt:12:5
        \\    Wren
        \\    note She sells spices.
        \\    at most 8
        \\
    );
}

const wren =
    \\character wren
    \\    | Wren
    \\end character
    \\
;
const pier =
    \\area pier
    \\cue ferry
    \\    wren: | A ferry.
    \\    do ? Leave
    \\end cue
    \\end area
    \\
;
const fair =
    \\area fair
    \\cue crowd
    \\    | A crowd.
    \\end cue
    \\end area
    \\
;

/// The units of a story whose folder `market` holds two files, without their places.
fn units_without_places(first: []const u8, second: []const u8, buffer: []u8) ![]const u8 {
    const text = try story_testing.units_text(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "market/a.krt", .bytes = first },
        .{ .path = "market/b.krt", .bytes = second },
    });
    var writer: std.Io.Writer = .fixed(buffer);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const end = std.mem.indexOf(u8, line, " at market/") orelse line.len;
        try writer.print("{s}\n", .{line[0..end]});
    }
    return writer.buffered();
}

test "§10.2.3: a declaration that moves to another file of its folder changes no unit" {
    var buffers: [2][4096]u8 = undefined;
    const before = try units_without_places(wren ++ pier, fair, &buffers[0]);
    const after = try units_without_places(fair ++ pier, wren, &buffers[1]);
    try testing.expectEqualStrings(before, after);
    try testing.expect(std.mem.indexOf(u8, before, "market.pier.ferry · title 2 of 2") != null);
}
