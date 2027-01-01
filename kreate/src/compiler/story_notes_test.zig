//! The information list (story_notes.zig, spec §13.2 "Not errors"): a test per kind of
//! note, and every sample's list as its golden.

const story_notes = @import("story_notes.zig");
const story_testing = @import("story_testing.zig");
const story_tree_test = @import("story_tree_test.zig");
const story_files = @import("story_files.zig");

test "every sample story's information list is its golden dump" {
    try story_tree_test.expect_golden_dumps("notes", story_testing.notes_text);
}

const std = @import("std");
const testing = std.testing;

fn expect_notes(entries: []const story_files.Entry, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, try story_testing.notes_text(entries));
}

// Not notes: `.dawn` and the items of `Weather` are answered, `sign` and `wren` are named,
// `first` has an `again` cue, `noise` is a bark area, `ferry` is in events.ziggy, and `look`
// has an exit in the side cue it joins.
test "§13.2: each kind of note, and what isn't one" {
    try expect_notes(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Moment: .dawn, .dusk, .noon
        \\enum Weather: .rain, .sun
        \\on happen(.dawn): first
        \\on happen(.Weather): first
        \\
        \\extern routine ring
        \\extern function luck = 1
        \\
        \\actor gate "Gate"
        \\actor sign "Sign"
        \\on enter(sign): first
        \\
        \\character wren
        \\    | Wren
        \\    actor "Wren"
        \\    on talk: first
        \\end character
        \\
        \\character hollis
        \\    | Hollis
        \\end character
        \\
        \\area first
        \\cue look again
        \\    | A look.
        \\    do ? Leave
        \\        wants luck > 2
        \\    with tip
        \\end cue
        \\cue tip side
        \\    do ? Go
        \\end cue
        \\cue stuck
        \\    | Stuck.
        \\    do ? Pay
        \\        wants luck > 2
        \\    do
        \\        | Nothing.
        \\    ask
        \\        do ? Wait
        \\            wants luck > 3
        \\    end ask
        \\end cue
        \\end area
        \\
        \\area second
        \\cue only
        \\    | Once.
        \\end cue
        \\end area
        \\
        \\area noise bark
        \\cue shout
        \\    wren: | Hey!
        \\end cue
        \\end area
        \\
        \\area ferry @event
        \\cue crossing
        \\    | A ferry.
        \\end cue
        \\end area
        \\
        \\area glade @event
        \\cue clearing
        \\    | A glade.
        \\end cue
        \\end area
        \\
        },
        .{ .path = "events.ziggy", .bytes = "{ \"ferry\": 1 }\n" },
        .{ .path = "events.ziggy-schema", .bytes = "/// kreate: area\n$ = {:}int\n" },
    },
        \\no line answers .dusk of Moment at story.krt:1:21
        \\no line answers .noon of Moment at story.krt:1:28
        \\no 'on' line names the prop gate at story.krt:9:7
        \\the character hollis has no actor: it is offstage at story.krt:19:11
        \\a run can end in second by running out: it has no 'again' cue at story.krt:46:6
        \\no 'kreate: area' value names the event area glade at story.krt:64:6
        \\the cue first.stuck can trap the player: each titled option has 'wants' at story.krt:33:5
        \\an ask can trap the player: each titled option has 'wants' at story.krt:39:5
        \\the host binds the extern routine ring at story.krt:6:16
        \\the host binds the extern function luck at story.krt:7:17
        \\
    );
}

test "§13.2: a path to a null in the shipped data, and what isn't one" {
    try expect_notes(&.{
        .{ .path = "cards.ziggy", .bytes =
        \\{
        \\    "owl": .{ .cost = 5, .maker = .{ .age = 3 }, .foe = .moth, .prey = null },
        \\    "moth": .{ .cost = null, .foe = .owl },
        \\}
        },
        .{ .path = "cards.ziggy-schema", .bytes =
        \\/// kreate: enum Card
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    cost: ?int,
        \\    maker: ?Maker,
        \\    /// kreate: item Card
        \\    foe: any,
        \\    /// kreate: item Card
        \\    prey: ?any,
        \\    sizes: []int,
        \\    struct Maker { age: int }
        \\}
        },
        .{ .path = "story.krt", .bytes =
        \\function cost = cards.moth.cost
        \\function costs = .moth.cost + cards.owl.cost + .owl.maker.age
        \\function age = cards.moth.maker.age
        \\function foe(card: .Card) = [cards.moth.foe, .owl.foe, card.foe]
        \\function sizes = @count(cards.moth.sizes)
        \\function prey = [cards.moth.prey, .owl.prey]
        \\
        },
    },
        \\cards.moth.cost is null until the game gives it a value at story.krt:1:17
        \\.moth.cost is null until the game gives it a value at story.krt:2:18
        \\cards.moth.maker.age is null until the game gives it a value at story.krt:3:16
        \\
    );
}

test "a summary counts each kind, worst first" {
    var notes: [32]story_notes.Note = undefined;
    const kinds = std.enums.values(story_notes.Kind);
    for (notes[0 .. 2 * kinds.len], 0..) |*note, index| note.* = .{
        .kind = kinds[index % kinds.len],
        .declaration = 0,
        .place = undefined,
    };
    const cases = [_]struct { []const story_notes.Note, []const u8 }{
        .{ notes[0..0], "" },
        .{ notes[4..5], "1 menu can trap the player (--notes lists them)\n" },
        .{
            notes[0..kinds.len],
            "1 path to a null in the data; " ++
                "1 menu can trap the player; 1 event that no line answers; " ++
                "1 event area that no data names; 1 actor that no 'on' line names; " ++
                "1 area where a run can run out; 1 character offstage; " ++
                "2 externs for the host to bind (--notes lists them)\n",
        },
        .{
            notes[0 .. 2 * kinds.len],
            "2 paths to a null in the data; " ++
                "2 menus can trap the player; 2 events that no line answers; " ++
                "2 event areas that no data names; 2 actors that no 'on' line names; " ++
                "2 areas where a run can run out; 2 characters offstage; " ++
                "4 externs for the host to bind (--notes lists them)\n",
        },
    };
    for (cases) |case| {
        var buffer: [512]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try story_notes.write_summary(case[0], &writer);
        try testing.expectEqualStrings(case[1], writer.buffered());
    }
}
