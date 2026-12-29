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
        \\    |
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
        \\    note The story's name.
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
        \\pier.ferry · text 2 of 2 · bb0c812b at story.krt:27:5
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
        \\character wren "" at story.krt:11:11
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

test "§3.6.7: the data's texts and plurals, by the entry that holds them" {
    try expect_units(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "map/events.ziggy", .bytes =
        \\{
        \\    "ferry": .{ .title = "The Ferry", .counted = ["ferry", "ferries"], .hint = null },
        \\    "old mill\n": .{
        \\        .title = "A \"mill\"",
        \\        .counted = null,
        \\        .hint = \\It turns.
        \\            \\Slowly.
        \\        ,
        \\        .endings = [
        \\            .{ .text = "You left.", .next = .end },
        \\            .{ .text = "You stayed.", .next = .again(.{ .text = "It turned." }) },
        \\        ],
        \\        .place = .{ .name = "" },
        \\    },
        \\}
        \\
        },
        .{ .path = "map/events.ziggy-schema", .bytes =
        \\$ = {:}Event
        \\struct Event {
        \\    /// kreate: text 16
        \\    /// The event's name,
        \\    /// on the map.
        \\    title: bytes,
        \\    /// kreate: plural
        \\    counted: ?[]bytes,
        \\    /// kreate: text
        \\    hint: ?bytes,
        \\    endings: ?[]Ending,
        \\    place: ?Place,
        \\    struct Ending {
        \\        /// kreate: text
        \\        text: bytes,
        \\        next: Next,
        \\        union Next { end, again: Again }
        \\    }
        \\    struct Again {
        \\        /// kreate: text
        \\        text: bytes,
        \\    }
        \\    struct Place {
        \\        /// kreate: text
        \\        name: bytes,
        \\    }
        \\}
        \\
        },
    },
        \\map.events.@"old mill\n" · data 1 of 2 · 158d3d68 · title at map/events.ziggy:4:18
        \\    A "mill"
        \\    note The event's name,
        \\    note on the map.
        \\    at most 16
        \\map.events.@"old mill\n" · data 2 of 2 · 8fcf7aca · hint at map/events.ziggy:6:17
        \\    It turns.
        \\    Slowly.
        \\map.events.@"old mill\n".endings · data 1 of 3 · e735879a · text at map/events.ziggy:10:24
        \\    You left.
        \\map.events.@"old mill\n".endings · data 2 of 3 · e21358f7 · text at map/events.ziggy:11:24
        \\    You stayed.
        \\map.events.@"old mill\n".endings · data 3 of 3 · 1e948f77 · text at map/events.ziggy:11:65
        \\    It turned.
        \\map.events.ferry · data 1 of 2 · 4386f8db · title at map/events.ziggy:2:26
        \\    The Ferry
        \\    note The event's name,
        \\    note on the map.
        \\    at most 16
        \\map.events.ferry · plural 2 of 2 · 71d6ffd5 · counted at map/events.ziggy:2:50
        \\    ferry
        \\    ferries
        \\
    );
}

test "§3.7: a tool file's own marked fields are units, and the manifest limits every title" {
    try expect_units(&.{
        .{ .path = "story.krt", .bytes =
        \\area pier
        \\cue ferry
        \\    harbour.wren: | A ferry.
        \\    do ? Leave
        \\        # length_max: 9
        \\    do ? Stay
        \\        # length_max: 20
        \\end cue
        \\end area
        \\
        },
        .{ .path = "harbour/wren.krt", .bytes = wren },
        .{ .path = "story.ziggy", .bytes =
        \\.start = "pier",
        \\.languages = ["en"],
        \\.option_length_max = 12,
        \\.blurb = "A ferry.",
        \\
        },
        .{ .path = "story.ziggy-schema", .bytes =
        \\$ = Story
        \\struct Story {
        \\    /// kreate: area
        \\    start: ?bytes,
        \\    languages: []bytes,
        \\    option_length_max: ?int,
        \\    /// kreate: text 80
        \\    /// For the shop's page.
        \\    blurb: bytes,
        \\}
        \\
        },
        .{ .path = "cast.ziggy", .bytes =
        \\{ "harbour.wren": .{ .tones = [], .plate = "Wren, spices" } }
        \\
        },
        .{ .path = "cast.ziggy-schema", .bytes =
        \\/// kreate: character
        \\$ = {:}Member
        \\struct Member {
        \\    portrait: ?bytes,
        \\    color: ?bytes,
        \\    voice: ?bytes,
        \\    tones: []bytes,
        \\    /// kreate: text
        \\    plate: bytes,
        \\}
        \\
        },
    },
        \\cast.@"harbour.wren" · data 1 of 1 · c695b902 · plate at cast.ziggy:1:44
        \\    Wren, spices
        \\harbour.wren · name 1 of 1 · f6743b93 at harbour/wren.krt:2:5
        \\    Wren
        \\pier.ferry · text 1 of 3 · 075e4692 at story.krt:3:19
        \\    A ferry.
        \\    speaker harbour.wren, Wren
        \\    the cue plays once a visit
        \\pier.ferry · title 2 of 3 · fa996fd0 at story.krt:4:8
        \\    Leave
        \\    at most 9
        \\    the cue plays once a visit
        \\pier.ferry · title 3 of 3 · 936db0a9 at story.krt:6:8
        \\    Stay
        \\    at most 12
        \\    the cue plays once a visit
        \\story · data 1 of 1 · 075e4692 · blurb at story.ziggy:4:10
        \\    A ferry.
        \\    note For the shop's page.
        \\    at most 80
        \\character harbour.wren "" at harbour/wren.krt:1:11
        \\
    );
}

test "§10.2.5: the characters, the props and the items the game sends" {
    try expect_units(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Moment: .dawn, .dusk
        \\enum Weather: .rain, .sun
        \\enum Side: .left, .right
        \\on happen(.dawn): pier
        \\on happen(.Weather): pier
        \\on happen(.knock): pier
        \\on enter(gate): pier
        \\actor gate "MarketGate"
        \\area pier
        \\end area
        \\
        },
        .{ .path = "game.ziggy-schema", .bytes =
        \\$ = Game
        \\struct Game {
        \\    /// kreate: enum
        \\    union Signal { knock, ring }
        \\}
        \\
        },
        .{ .path = "market/wren.krt", .bytes =
        \\character wren
        \\    |
        \\    actor "Wren"
        \\end character
        \\character ada
        \\    | Ada
        \\end character
        \\
        },
    },
        \\market.ada · name 1 of 1 · 47093231 at market/wren.krt:6:5
        \\    Ada
        \\prop gate "MarketGate" at story.krt:8:7
        \\item item.Moment.dawn "dawn" at story.krt:1:14
        \\item item.Moment.dusk "dusk" at story.krt:1:21
        \\item item.Weather.rain "rain" at story.krt:2:15
        \\item item.Weather.sun "sun" at story.krt:2:22
        \\character market.ada "" at market/wren.krt:5:11
        \\character market.wren "Wren" at market/wren.krt:1:11
        \\
    );
}
