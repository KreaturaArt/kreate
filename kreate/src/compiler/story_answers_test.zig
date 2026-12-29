//! The `on` line and handle checks at the link (story_answers.zig, spec §13.2.5): each
//! diagnostic, at its line's or its actor's place.

const std = @import("std");
const testing = std.testing;
const story_testing = @import("story_testing.zig");

const expect_diagnostics = story_testing.expect_diagnostics;

const areas =
    \\area a
    \\    cue c
    \\        | A.
    \\    end cue
    \\end area
    \\area b
    \\    cue c
    \\        | B.
    \\    end cue
    \\end area
    \\
;

test "§8.7.1: each event takes its own key, at folder scope and in a character" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" ++
            \\enum Moment: .fireworks
            \\actor gate "Gate"
            \\on happen(gate): a
            \\on talk: a
            \\on enter(.fireworks): a
            \\on near(gate): a
            \\on talk(gate, .fireworks): a
            \\on use(gate, .fireworks): a
            \\on happen(.fireworks): a
            \\on happen: b
            \\
        ++ areas },
        .{ .path = "harbour/harbour.krt", .bytes =
        \\character wren
        \\    | Wren
        \\    actor "Wren"
        \\    on happen(.fireworks): a
        \\    on enter: a
        \\    on talk(gate): a
        \\    on near(.fireworks): a
        \\    on use(.fireworks): a
        \\    on use(.Moment): b
        \\    on talk: a
        \\end character
        \\
        },
    },
        \\harbour/harbour.krt:4:8: 'happen' takes an item, not an actor: write it in a folder
        \\harbour/harbour.krt:5:8: 'enter' takes a prop, not a character
        \\harbour/harbour.krt:6:8: 'talk' in a character names no actor: it is the character's
        \\harbour/harbour.krt:7:8: 'near' takes no item
        \\story.krt:3:4: 'happen' takes an item: 'on happen(.fireworks)'
        \\story.krt:4:4: 'talk' at folder scope takes an actor: 'on talk(gate)'
        \\story.krt:5:4: 'enter' at folder scope takes an actor: 'on enter(gate)'
        \\story.krt:6:4: 'near' takes a character, not a prop
        \\story.krt:7:4: 'talk' takes no item after its actor
        \\
    );
}

test "§4.11.2: a folder's line names another level's character, and the root's none" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "on talk(fair.fenn): a\n" ++ areas },
        .{ .path = "fair/fair.krt", .bytes =
        \\character fenn
        \\    | Fenn
        \\    actor "Fenn"
        \\end character
        \\on talk(fenn): stall
        \\on near(harbour.pip): stall
        \\area stall
        \\    cue c
        \\        | Stall.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "harbour/harbour.krt", .bytes =
        \\character pip
        \\    | Pip
        \\    actor "Pip"
        \\end character
        \\
        },
    },
        \\fair/fair.krt:5:4: 'fenn' is this folder's character: write the line in it
        \\story.krt:1:4: a line at the root can't name a character: write it in 'fenn'
        \\
    );
}

test "§4.11.3: one line per event and key in a level's folders, and for a prop in the story" {
    const show = "area show\n    cue c\n        | Show.\n    end cue\nend area\n";
    const more = "area more\n    cue c\n        | More.\n    end cue\nend area\n";
    try expect_diagnostics(&.{
        // The root's line answers when the level has none, so it doesn't repeat.
        .{ .path = "story.krt", .bytes = "enum Moment: .fireworks\n" ++
            "on happen(.fireworks): a\n" ++ areas },
        .{ .path = "fair/fair.krt", .bytes = "actor gate \"FairGate\"\n" ++
            "on happen(.fireworks): show\non enter(gate): show\non use(gate): show\n" ++ show },
        .{ .path = "fair/stalls/stalls.krt", .bytes = "on happen(.fireworks): more\n" ++
            "on use(gate, .fireworks): more\n" ++ more },
        .{ .path = "market/market.krt", .bytes = "on happen(.fireworks): show\n" ++
            "on enter(fair.gate): show\n" ++ show },
    },
        \\fair/stalls/stalls.krt:1:4: one line per event and key: this one repeats (fair/fair.krt:2)
        \\market/market.krt:2:4: one line per event and key: this one repeats (fair/fair.krt:3)
        \\
    );
}

test "§4.11.3–4: one line per event and key, each area once, barks apart" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" ++
            \\enum Moment: .fireworks, .bells
            \\on happen(.fireworks): a
            \\on happen(.bells): a or b or a
            \\on happen(.Moment): a or crowd
            \\on happen(.fireworks): b
            \\area crowd bark
            \\    cue call
            \\        | Fresh saffron!
            \\    end cue
            \\end area
            \\
        ++ areas },
        .{ .path = "fair/fair.krt", .bytes =
        \\on happen(.fireworks): show
        \\character fenn
        \\    | Fenn
        \\    actor "Fenn"
        \\    on talk: show
        \\    on talk: show
        \\end character
        \\character tam
        \\    | Tam
        \\    actor "Tam"
        \\    on talk: show
        \\end character
        \\area show
        \\    cue c
        \\        | Show.
        \\    end cue
        \\end area
        \\
        },
    },
        \\fair/fair.krt:6:8: one line per event and key: this one repeats (fair/fair.krt:5)
        \\story.krt:3:30: the area 'a' is in this line twice
        \\story.krt:4:4: a line names only bark areas or only other areas
        \\story.krt:5:4: one line per event and key: this one repeats (story.krt:2)
        \\
    );
}

test "§13.1: at most 2048 'on' lines in a story" {
    var source: std.Io.Writer.Allocating = .init(testing.allocator);
    defer source.deinit();
    const writer = &source.writer;
    // Three enums of 700 items, a line for each of 2049 of them.
    for (0..3) |enum_index| {
        try writer.print("enum E{d}: .e{d}_0", .{ enum_index, enum_index });
        for (1..700) |item| try writer.print(", .e{d}_{d}", .{ enum_index, item });
        try writer.writeAll("\n");
    }
    for (0..2049) |line| try writer.print("on happen(.e{d}_{d}): a\n", .{ line / 700, line % 700 });
    try writer.writeAll(areas);
    try expect_diagnostics(&.{.{ .path = "story.krt", .bytes = source.written() }},
        \\story.krt:2052:4: more than 2048 'on' lines in the story
        \\
    );
}

test "§13.2.5: two actors with one handle, in a folder or across the story" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "actor gate \"Gate\"\nactor door \"Gate\"\n" ++ areas },
        .{ .path = "fair/fair.krt", .bytes =
        \\character fenn
        \\    | Fenn
        \\    actor "Gate"
        \\end character
        \\character tam
        \\    | Tam
        \\    actor "Tam"
        \\end character
        \\
        },
    },
        \\story.krt:1:7: the handle 'Gate' is another actor's too (fair/fair.krt:3)
        \\story.krt:2:7: the handle 'Gate' is another actor's too (fair/fair.krt:3)
        \\
    );
}
