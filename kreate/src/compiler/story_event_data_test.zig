//! Event data at the link (story_event_data.zig, spec §3.6.5, §8.7.7): the areas that
//! answer an item with data, and the fields a setting can hold.

const std = @import("std");
const story_testing = @import("story_testing.zig");

const expect_diagnostics = story_testing.expect_diagnostics;

const game_schema =
    \\$ = Game
    \\
    \\struct Game {
    \\    /// kreate: enum
    \\    union Moment {
    \\        begins,
    \\        sacrificed: Sacrificed,
    \\        lost: Sacrificed,
    \\    }
    \\
    \\    struct Sacrificed {
    \\        /// kreate: item Kind
    \\        spent: any,
    \\        count: int,
    \\        sure: bool,
    \\        /// kreate: text
    \\        note: bytes,
    \\        /// kreate: area
    \\        place: bytes,
    \\        table: {:}int,
    \\    }
    \\
    \\    /// kreate: enum
    \\    union Kind {
    \\        moth,
    \\        owl,
    \\    }
    \\}
    \\
;

test "§8.7.7: every area that answers an item with data declares its fields, of their types" {
    try expect_diagnostics(&.{
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "story.krt", .bytes =
        \\on happen(.begins): good
        \\on happen(.sacrificed): good or poor
        \\on happen(.Moment): other
        \\area good
        \\    var spent = .moth
        \\    var count = 1
        \\    var sure = false
        \\    var note = "x"
        \\cue c
        \\    | A.
        \\end cue
        \\end area
        \\area poor
        \\    var spent = 1
        \\    var sure = .owl
        \\cue c
        \\    | B.
        \\end cue
        \\end area
        \\area other
        \\    var spent = .owl
        \\    var count = 1.5
        \\    var sure = true
        \\    var note = "y"
        \\cue c
        \\    | C.
        \\end cue
        \\end area
        \\
        },
    },
        \\game.ziggy-schema:19:9: a setting holds a number, truth value, text or item, not 'place'
        \\game.ziggy-schema:20:9: a setting holds a number, truth value, text or item, not 'table'
        \\story.krt:14:9: 'spent' starts as a whole number; '.sacrificed' carries items of 'Kind'
        \\story.krt:2:33: '.sacrificed' carries 'count': the area 'poor' declares no such variable
        \\story.krt:15:9: 'sure' starts as items of 'Kind'; '.sacrificed' carries a truth value
        \\story.krt:2:33: '.sacrificed' carries 'note': the area 'poor' declares no such variable
        \\story.krt:22:9: 'count' starts as a decimal; '.sacrificed' carries a whole number
        \\story.krt:22:9: 'count' starts as a decimal; '.lost' carries a whole number
        \\
    );
}

test "§8.7.7: an area that answers 'use' of an item with data declares its fields too" {
    try expect_diagnostics(&.{
        .{ .path = "game.ziggy-schema", .bytes =
        \\$ = Game
        \\
        \\struct Game {
        \\    /// kreate: enum
        \\    union Goods { bun, coins: Coins }
        \\    struct Coins { count: int }
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\actor gate "Gate"
        \\on use(gate): shut
        \\on use(gate, .coins): toll
        \\on use(gate, .Goods): toll or shut
        \\area toll
        \\    var count = 0
        \\cue c
        \\    | Paid {count}.
        \\end cue
        \\end area
        \\area shut
        \\cue c
        \\    | Shut.
        \\end cue
        \\end area
        \\
        },
    },
        \\story.krt:4:31: '.coins' carries 'count': the area 'shut' declares no such variable
        \\
    );
}

test "§13.1: event data holds at most 16 settings" {
    try expect_diagnostics(&.{
        .{ .path = "game.ziggy-schema", .bytes =
        \\$ = Game
        \\
        \\struct Game {
        \\    /// kreate: enum
        \\    union Moment {
        \\        crowded: Crowded,
        \\    }
        \\
        \\    struct Crowded {
        \\        a: int, b: int, c: int, d: int, e: int, f: int, g: int, h: int, i: int,
        \\        j: int, k: int, l: int, m: int, n: int, o: int, p: int, q: int,
        \\    }
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
    },
        \\game.ziggy-schema:9:12: event data holds at most 16 settings
        \\
    );
}
