//! Paths for the host in data (story_references.zig): each way one resolves or breaks,
//! through the whole link.

const std = @import("std");
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

const events_schema =
    \\/// kreate: area
    \\$ = {:}Event
    \\
    \\struct Event {
    \\    weight: int,
    \\    /// kreate: character
    \\    voice: ?bytes,
    \\}
;

const story =
    \\var coins = 1
    \\character kit
    \\    | Kit
    \\end character
    \\area pier
    \\    cue look
    \\        | Pier.
    \\    end cue
    \\end area
    \\
;

const dock =
    \\area ferry
    \\    cue board
    \\        | Ferry.
    \\    end cue
    \\end area
    \\
;

fn entries(comptime events: []const u8) [6]Entry {
    return .{
        .{ .path = "story.krt", .bytes = story },
        .{ .path = "bay/dock.krt", .bytes = dock },
        .{ .path = "events.ziggy-schema", .bytes = events_schema },
        .{ .path = "events.ziggy", .bytes = events },
        .{ .path = "cards.ziggy-schema", .bytes = "$ = {:}int\n" },
        .{ .path = "cards.ziggy", .bytes = "{}\n" },
    };
}

test "a path for the host names an area or a character from the story's root" {
    try expect_diagnostics(&entries(
        \\{
        \\    "pier": .{ .weight = 1, .voice = "kit" },
        \\    "bay.ferry": .{ .weight = 2, .voice = null },
        \\}
        \\
    ), "");
}

test "a path for the host that names nothing" {
    try expect_diagnostics(&entries(
        \\{
        \\    "peir": .{ .weight = 1, .voice = "kit.dog" },
        \\    "bay.ferri": .{ .weight = 2, .voice = "" },
        \\    "pier.dock": .{ .weight = 3, .voice = "bay..ferry" },
        \\}
        \\
    ),
        \\events.ziggy:2:5: 'peir' names no area: 'peir' is not declared
        \\events.ziggy:2:5: note: did you mean 'pier'?
        \\events.ziggy:2:38: 'kit.dog' names no character: 'dog' is not declared in character 'kit'
        \\events.ziggy:3:5: 'bay.ferri' names no area: 'ferri' is not declared in folder 'bay'
        \\events.ziggy:3:5: note: did you mean 'ferry'?
        \\events.ziggy:3:43: '' names no character: names joined by dots make a path
        \\events.ziggy:4:5: 'pier.dock' names no area: 'dock' is not declared in area 'pier'
        \\events.ziggy:4:43: 'bay..ferry' names no character: names joined by dots make a path
        \\
    );
}

test "a path for the host that names something else" {
    try expect_diagnostics(&entries(
        \\{
        \\    "bay": .{ .weight = 1, .voice = "pier" },
        \\    "cards.x": .{ .weight = 2, .voice = "coins" },
        \\    "pier.look": .{ .weight = 3, .voice = null },
        \\}
        \\
    ),
        \\events.ziggy:2:5: 'bay' names no area: 'bay' is a folder
        \\events.ziggy:2:37: 'pier' names no character: 'pier' is an area, at story.krt:5:6
        \\story.krt:5:6: 'pier' is an area, and events.ziggy:2:37 names it as a character
        \\events.ziggy:3:5: 'cards.x' names no area: 'cards' is a data file
        \\events.ziggy:3:41: 'coins' names no character: 'coins' is a variable, at story.krt:1:5
        \\story.krt:1:5: 'coins' is a variable, and events.ziggy:3:41 names it as a character
        \\events.ziggy:4:5: 'pier.look' names no area: 'look' is a cue, at story.krt:6:9
        \\story.krt:6:9: 'look' is a cue, and events.ziggy:4:5 names it as an area
        \\
    );
}
