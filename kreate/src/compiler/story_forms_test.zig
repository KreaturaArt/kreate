//! The form and placement checks against resolved names (story_forms.zig) and the routines'
//! uses (story_routines.zig): each diagnostic, and every sample story without one.

const std = @import("std");
const testing = std.testing;
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");
const story_routines = @import("story_routines.zig");
const story_tree_test = @import("story_tree_test.zig");
const story_walk = @import("story_walk.zig");

const Entry = story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

var diagnostics_buffer: [64 * 1024]u8 = undefined;

fn aligned(bytes: u64) ![]align(memory_carver.alignment_max) u8 {
    return testing.allocator.alignedAlloc(u8, alignment, @intCast(bytes));
}

/// Imports `entries`, builds their tree, resolves it and checks it: every diagnostic.
fn check_text(entries: []const Entry) ![]const u8 {
    const allocator = testing.allocator;
    const import_memory = try aligned(story_import.memory_bytes(entries));
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var writer: std.Io.Writer = .fixed(&diagnostics_buffer);
    if (!imported.failed()) {
        const tree_memory = try aligned(story_tree.memory_bytes(&imported));
        defer allocator.free(tree_memory);
        const tree = story_tree.build(&imported, tree_memory, &imported.sink);
        const resolve_memory = try aligned(story_resolve.memory_bytes(&imported));
        defer allocator.free(resolve_memory);
        const resolved = story_resolve.resolve(&imported, &tree, resolve_memory, &imported.sink);
        const forms_memory = try aligned(story_forms.memory_bytes(&tree));
        defer allocator.free(forms_memory);
        _ = story_forms.check(&imported, &tree, &resolved, forms_memory, &imported.sink);
        const routines_memory = try aligned(story_routines.memory_bytes(&tree, &resolved));
        defer allocator.free(routines_memory);
        story_routines.check(&imported, &tree, &resolved, routines_memory, &imported.sink);
    }
    try imported.sink.write(&writer);
    return writer.buffered();
}

fn expect_diagnostics(entries: []const Entry, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, try check_text(entries));
}

test "a value is a variable, a parameter, a function without inputs, a history or data" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\function profit = coins
        \\function price(n) = n
        \\routine weigh
        \\    | Weighed.
        \\end routine
        \\character mara
        \\    | Mara
        \\end character
        \\var a = profit + price + weigh + mara + market + pier + pier.look + cards
        \\area pier
        \\    cue look
        \\        | Look.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "market/market.krt", .bytes = "var stock = 1\n" },
        .{ .path = "cards.ziggy", .bytes = "{}\n" },
        .{ .path = "cards.ziggy-schema", .bytes = "$ = {:}int\n" },
    },
        \\story.krt:10:18: 'price' is a function, which takes inputs: call it with '( … )'
        \\story.krt:10:26: 'weigh' is a routine, which is used as a row, with '( … )'
        \\story.krt:10:34: 'mara' is a character, which isn't read as a value
        \\story.krt:10:41: 'market' is a folder, which isn't read as a value
        \\
    );
}

test "a call takes a function with inputs and its arguments; a routine isn't called" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\var a = profit() + price(1, 2) + price(3) + weigh() + coins(1)
        \\
        },
        .{ .path = "more.krt", .bytes =
        \\function profit = 1
        \\function price(n) = n
        \\function none() = 0
        \\var b = none()
        \\routine weigh
        \\    | Weighed.
        \\end routine
        \\
        },
    },
        \\story.krt:2:9: 'profit' is a function, which takes no inputs: read it without '( … )'
        \\story.krt:2:20: 'price' takes 1 argument, not 2
        \\story.krt:2:45: 'weigh' is a routine, which is used as a row, not inside an expression
        \\story.krt:2:55: 'coins' is a variable, which isn't called
        \\
    );
}

test "a use takes a routine and its arguments, and a waiting one stands in a cue or an option" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\area pier
        \\    cue look
        \\        price(1)
        \\        coins()
        \\        weigh()
        \\        fight()
        \\        if coins > 0: fight()
        \\    end cue
        \\end area
        \\routine rest
        \\    fight()
        \\end routine
        \\
        },
        .{ .path = "more.krt", .bytes =
        \\function price(n) = n
        \\routine weigh(n)
        \\    | Weighed {n}.
        \\end routine
        \\extern routine fight @wait
        \\
        },
    },
        \\story.krt:4:9: 'price' is a function, which changes nothing, so it isn't used as a row
        \\story.krt:5:9: 'coins' is a variable, which isn't used as a row
        \\story.krt:6:9: 'weigh' takes 1 argument, not 0
        \\story.krt:8:23: a waiting use stands in a cue or an option, not in a routine or a branch
        \\story.krt:12:5: a waiting use stands in a cue or an option, not in a routine or a branch
        \\
    );
}

test "an effect sets a variable: not a function, a history, data or a field of one" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\function profit = 1
        \\routine pay
        \\    profit + 1
        \\    pier = true
        \\    cards = 1
        \\    coins.x = 1
        \\    coins = 2
        \\end routine
        \\area pier
        \\end area
        \\
        },
        .{ .path = "cards.ziggy", .bytes = "{}\n" },
        .{ .path = "cards.ziggy-schema", .bytes = "$ = {:}int\n" },
    },
        \\story.krt:4:5: 'profit' is a function: an effect sets a variable
        \\story.krt:5:5: 'pier' is an area: an effect sets a variable
        \\story.krt:6:5: 'cards' is a data file: an effect sets a variable
        \\story.krt:7:5: 'coins' is a variable: an effect sets the variable, not a field of it
        \\
    );
}

test "@reset takes folders, but not one it is written in" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "a/b/c/c.krt", .bytes =
        \\area here
        \\    cue look
        \\        @reset(b.c)
        \\        @reset(coins)
        \\        @reset(d)
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "a/b/c/d/d.krt", .bytes = "var depth = 1\n" },
    },
        \\a/b/c/c.krt:3:16: '@reset' can't name a folder it is written in
        \\a/b/c/c.krt:4:16: 'coins' is a variable: '@reset' takes folders
        \\
    );
}

test "go takes an area, and its settings name the area's variables" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\area pier
        \\    var who = 1
        \\    cue look
        \\        if coins > 1: go coins
        \\        go pier(look = 2)
        \\    end cue
        \\end area
        \\
        },
    },
        \\story.krt:5:26: 'coins' is a variable: 'go' takes an area
        \\story.krt:6:17: 'look' is a cue: a 'go' setting names a variable of its area
        \\
    );
}

test "with names side cues, and every side cue is named" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\area pier
        \\    cue look
        \\        | Look.
        \\        with gull, coins, mara.aside
        \\    end cue
        \\    cue gull
        \\        | Gull.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "mara.krt", .bytes =
        \\character mara
        \\    | Mara
        \\    cue aside side
        \\        | Aside.
        \\    end cue
        \\    cue lonely side
        \\        | Lonely.
        \\    end cue
        \\end character
        \\
        },
    },
        \\story.krt:5:14: 'gull' is a cue without 'side': 'with' names side cues
        \\story.krt:5:20: 'coins' is a variable: 'with' names side cues
        \\mara.krt:6:9: no 'with' names the side cue 'lonely'
        \\
    );
}

test "a speaker is a character, an on line's areas are areas and its key an actor" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\actor gate "Gate"
        \\on enter(pier): pier.look
        \\on talk(gate): pier
        \\area pier
        \\    cue look
        \\        pier: | Who speaks?
        \\        gate: | The gate creaks.
        \\    end cue
        \\end area
        \\
        },
    },
        \\story.krt:2:10: 'pier' is an area: an 'on' line's key is a character or a prop
        \\story.krt:2:17: 'look' is a cue: an 'on' line answers with areas
        \\story.krt:6:9: 'pier' is an area: a speaker is a character
        \\story.krt:7:9: 'gate' is a prop: a speaker is a character
        \\
    );
}

test "a typed parameter's type is an enum, and an item argument is one of its items" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Outcome: .pay_toll, .wade
        \\enum Room: .kitchen
        \\function cost(outcome: .Outcome, n) = n
        \\function odd(r: .kitchen) = 1
        \\var a = cost(.pay_toll, 1) + cost(.kitchen, 2) + cost(.Outcome, 3)
        \\area pier
        \\    cue look
        \\        apply(1, .wade)
        \\        apply(1, .kitchen)
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "more.krt", .bytes =
        \\extern routine apply(n, outcome: .Outcome)
        \\
        },
    },
        \\story.krt:4:17: '.kitchen' is an item: a parameter's type names an enum
        \\story.krt:5:35: '.kitchen' is no item of 'Outcome', the type of 'outcome'
        \\story.krt:5:55: '.Outcome' is no item of 'Outcome', the type of 'outcome'
        \\story.krt:9:18: '.kitchen' is no item of 'Outcome', the type of 'outcome'
        \\
    );
}

test "no routine uses itself, through others either" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\routine a
        \\    b()
        \\end routine
        \\routine solo
        \\    solo()
        \\end routine
        \\
        },
        .{ .path = "more.krt", .bytes =
        \\routine b
        \\    c()
        \\    c()
        \\end routine
        \\routine c
        \\    a()
        \\end routine
        \\
        },
    },
        \\more.krt:1:9: 'b' uses itself, directly or through the routines it uses
        \\story.krt:4:9: 'solo' uses itself, directly or through the routines it uses
        \\
    );
}

test "routines nest 8 deep at most" {
    const chain = "routine r1\n    r2()\nend routine\n" ++
        "routine r2\n    r3()\nend routine\n" ++
        "routine r3\n    r4()\nend routine\n" ++
        "routine r4\n    r5()\nend routine\n" ++
        "routine r5\n    r6()\nend routine\n" ++
        "routine r6\n    r7()\nend routine\n" ++
        "routine r7\n    r8()\nend routine\n" ++
        "routine r8\n    | Deep.\nend routine\n";
    try expect_diagnostics(&.{.{ .path = "story.krt", .bytes = chain }}, "");
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = chain },
        .{ .path = "more.krt", .bytes = "routine r0\n    r1()\nend routine\n" },
    },
        \\more.krt:1:9: 'r0' starts a chain of 9 routines, and routines nest 8 deep at most
        \\
    );
}

test "every sample story passes the form and placement checks" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    for (story_tree_test.sample_stories) |sample| {
        const path, _ = sample;
        const entries = try story_walk.walk(io, arena_state.allocator(), samples, path);
        const text = try check_text(entries);
        if (text.len > 0) std.debug.print("{s}:\n{s}", .{ path, text });
        try testing.expectEqualStrings("", text);
    }
}
