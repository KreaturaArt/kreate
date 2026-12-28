//! What a starting value may reach (story_reach.zig): each thing it may not, directly and
//! through functions, through the whole link.

const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

const pier =
    \\area pier
    \\    var visitors = @turns()
    \\    cue look
    \\        | Look.
    \\    end cue
    \\end area
    \\
;

test "a starting value reads literals, items, sets, data and functions" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Spice: .saffron, .clove
        \\function base_price(spice)
        \\    if spice == .saffron: 3
        \\    else: base_price(.saffron) - 1
        \\end function
        \\function days = 3
        \\function line = | Day {days}.
        \\var coins = base_price(.saffron) * days + market.start + @max(1, 2)
        \\var known = .Spice - [.clove]
        \\var title = line
        \\character mara
        \\    | Mara
        \\    var trust = 1
        \\end character
        \\
        },
        .{ .path = "story2.krt", .bytes = pier },
        .{ .path = "market.ziggy", .bytes = ".{ .start = 7 }\n" },
        .{ .path = "market.ziggy-schema", .bytes = "$ = Market\n\nstruct Market { start: int }\n" },
    }, "");
}

test "a starting value reaches no variable, history, extern function or run built-in" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var day = 1
        \\var a = day + 1
        \\var b = pier.look
        \\extern function weather = 2
        \\var c = weather
        \\var d = @random(1, 6)
        \\var e = @turns()
        \\character mara
        \\    | Mara
        \\    var trust = mara.mood
        \\    var mood = 1
        \\end character
        \\
        },
        .{ .path = "story2.krt", .bytes = pier },
    },
        \\story.krt:2:5: 'a' reads the variable 'day' (story.krt:1)
        \\story.krt:3:5: 'b' reads the history of the cue 'look' (story2.krt:3)
        \\story.krt:5:5: 'c' calls the extern function 'weather' (story.krt:4)
        \\story.krt:6:5: 'd' uses the run built-in '@random'
        \\story.krt:7:5: 'e' uses the run built-in '@turns'
        \\story.krt:10:9: 'trust' reads the variable 'mood' (story.krt:11)
        \\
    );
}

test "nor through the functions it calls, however deep" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var t = 1
        \\function cost = t * 2
        \\function sum = cost + 1
        \\function all = sum + 1
        \\function line = | {@cycle: dawn / dusk}
        \\function summary = | Hour {t}.
        \\function luck(n)
        \\    if n > 0: luck(n - 1)
        \\    else: @random(1, 6)
        \\end function
        \\var a = cost
        \\var b = sum
        \\var c = all
        \\var d = line
        \\var e = luck(3)
        \\var f = summary
        \\
        },
        .{ .path = "story2.krt", .bytes = pier },
    },
        \\story.krt:11:5: 'a' calls 'cost', which reads the variable 't' (story.krt:1)
        \\story.krt:12:5: 'b' calls 'sum', and so 'cost', which reads the variable 't' (story.krt:1)
        \\story.krt:13:5: 'c' calls 'all', and so 'cost', which reads the variable 't' (story.krt:1)
        \\story.krt:14:5: 'd' calls 'line', which uses the variation '@cycle'
        \\story.krt:15:5: 'e' calls 'luck', which uses the run built-in '@random'
        \\story.krt:16:5: 'f' calls 'summary', which reads the variable 't' (story.krt:1)
        \\
    );
}
