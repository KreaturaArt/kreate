//! Name resolution (story_resolve.zig): each lookup rule and diagnostic, and every sample
//! story's resolutions against its golden dump under `test/stories/`.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_dump = @import("story_dump.zig");
const story_tree_test = @import("story_tree_test.zig");

const Entry = story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

var dump_buffer: [256 * 1024]u8 = undefined;
var diagnostics_buffer: [64 * 1024]u8 = undefined;

const Text = struct {
    dump: []const u8,
    diagnostics: []const u8,
};

/// Imports `entries`, builds their tree and resolves its references: the resolutions' dump,
/// and every diagnostic.
fn resolve_text(entries: []const Entry) !Text {
    const allocator = testing.allocator;
    const import_memory = try allocator.alignedAlloc(
        u8,
        alignment,
        @intCast(story_import.memory_bytes(entries)),
    );
    defer allocator.free(import_memory);
    var imported = story_import.import(entries, import_memory);
    var dump: std.Io.Writer = .fixed(&dump_buffer);
    var diagnostics: std.Io.Writer = .fixed(&diagnostics_buffer);
    if (!imported.failed()) {
        const tree_memory = try allocator.alignedAlloc(
            u8,
            alignment,
            @intCast(story_tree.memory_bytes(&imported)),
        );
        defer allocator.free(tree_memory);
        const tree = story_tree.build(&imported, tree_memory, &imported.sink);
        const resolve_memory = try allocator.alignedAlloc(
            u8,
            alignment,
            @intCast(story_resolve.memory_bytes(&imported)),
        );
        defer allocator.free(resolve_memory);
        const total_before = imported.sink.total();
        const resolved = story_resolve.resolve(&imported, &tree, resolve_memory, &imported.sink);
        try testing.expectEqual(imported.sink.total() > total_before, resolved.failed);
        try story_dump.write_resolutions(&imported, &tree, &resolved, &dump);
    }
    try imported.sink.write(&diagnostics);
    return .{ .dump = dump.buffered(), .diagnostics = diagnostics.buffered() };
}

/// The dump, then the diagnostics: what a golden file holds.
fn golden_text(entries: []const Entry) anyerror![]const u8 {
    const text = try resolve_text(entries);
    assert(text.dump.ptr == &dump_buffer);
    const end = text.dump.len + text.diagnostics.len;
    @memcpy(dump_buffer[text.dump.len..end], text.diagnostics);
    return dump_buffer[0..end];
}

fn expect_dump(entries: []const Entry, expected: []const u8) !void {
    const text = try resolve_text(entries);
    try testing.expectEqualStrings("", text.diagnostics);
    try testing.expectEqualStrings(expected, text.dump);
}

fn expect_diagnostics(entries: []const Entry, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try resolve_text(entries)).diagnostics);
}

test "a name is found from the inside out: parameters, its area, its folders, the root" {
    try expect_dump(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\function price(n) = n + coins
        \\area pier
        \\    var gulls = coins
        \\    cue look
        \\        | {gulls} {price(2)}
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "harbour/harbour.krt", .bytes =
        \\var tide = coins
        \\area dock
        \\    cue wait
        \\        | {tide} {pier.gulls}
        \\    end cue
        \\end area
        \\
        },
    },
        \\references 8
        \\  harbour/harbour.krt
        \\    1:12 value coins -> variable 3
        \\    4:12 value tide -> variable 0
        \\    4:19 value pier.gulls -> variable 7
        \\  story.krt
        \\    2:21 value n -> parameter 5
        \\    2:25 value coins -> variable 3
        \\    4:17 value coins -> variable 3
        \\    6:12 value gulls -> variable 7
        \\    6:20 call price -> function 4
        \\
    );
}

test "a path steps into folders, areas and characters" {
    try expect_dump(&.{
        .{ .path = "story.krt", .bytes =
        \\area pier
        \\    cue look
        \\        | {@times(harbour.dock.wait)}
        \\        go harbour.dock
        \\        with harbour.pip.aside
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "harbour/harbour.krt", .bytes =
        \\area dock
        \\    cue wait
        \\        | {@times(harbour.pip.wave)}
        \\    end cue
        \\end area
        \\character pip
        \\    | Pip
        \\    cue aside side
        \\        ask
        \\            do wave ? Wave
        \\                | Pip waves.
        \\        end ask
        \\    end cue
        \\end character
        \\
        },
    },
        \\references 4
        \\  harbour/harbour.krt
        \\    3:19 history harbour.pip.wave -> option 4
        \\  story.krt
        \\    3:19 history harbour.dock.wait -> cue 1
        \\    4:12 go harbour.dock -> area 0
        \\    5:14 with harbour.pip.aside -> cue 3
        \\
    );
}

test "what holds a value ends a path: the rest of it are fields" {
    try expect_dump(&.{
        .{ .path = "story.krt", .bytes =
        \\var strong = cards.moth.power
        \\var kind = .moth
        \\function first = .moth
        \\var more = kind.power + first.power + .moth.power + .CardKind.adder.power
        \\
        },
        .{ .path = "cards.ziggy", .bytes = "{\n    \"moth\": .{ .power = 1 },\n" ++
            "    \"adder\": .{ .power = 2 },\n}\n" },
        .{ .path = "cards.ziggy-schema", .bytes = "/// kreate: enum CardKind\n" ++
            "$ = {:}Card\n\nstruct Card {\n    power: int,\n}\n" },
    },
        \\references 7
        \\  story.krt
        \\    1:14 value cards.moth.power -> data file 0, fields moth.power
        \\    2:12 item .moth -> item 5
        \\    3:18 item .moth -> item 5
        \\    4:12 value kind.power -> variable 1, fields power
        \\    4:25 value first.power -> function 2, fields power
        \\    4:39 item .moth.power -> item 5, fields power
        \\    4:53 item .CardKind.adder.power -> item 6, fields power
        \\
    );
}

test "an item is found in the story's items, and an enum's item in its enum" {
    try expect_dump(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Room: .kitchen, .stairs
        \\var here = .kitchen
        \\var rooms = .Room
        \\var up = .Room.stairs
        \\function at(place: .Room) = place == .fair_ground
        \\
        },
        .{ .path = "fair/fair.krt", .bytes = "enum Ground: .fair_ground\n" },
    },
        \\references 6
        \\  fair/fair.krt
        \\  story.krt
        \\    2:12 item .kitchen -> item 3
        \\    3:13 item .Room -> enum 2
        \\    4:10 item .Room.stairs -> item 4
        \\    5:20 parameter_type .Room -> enum 2
        \\    5:29 value place -> parameter 9
        \\    5:38 item .fair_ground -> item 1
        \\
    );
}

test "events, and a go's settings in its area" {
    try expect_dump(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Moment: .dusk
        \\actor gate "Gate"
        \\on enter(gate): square
        \\on happen(.dusk): square
        \\area square
        \\    var who = 1
        \\    cue noise
        \\        go square(who = 2)
        \\    end cue
        \\end area
        \\
        },
    },
        \\references 8
        \\  story.krt
        \\    3:10 answer_key gate -> prop 2
        \\    3:17 answer_area square -> area 5
        \\    3:4 event enter -> event enter
        \\    4:11 item .dusk -> item 1
        \\    4:19 answer_area square -> area 5
        \\    4:4 event happen -> event happen
        \\    8:12 go square -> area 5
        \\    8:19 setting who -> variable 6
        \\
    );
}

test "a name or path that finds nothing is an error, at the name it stops at" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Room: .kitchen
        \\var a = cions
        \\var b = market.squar
        \\var c = pier.look.x
        \\var d = .attic
        \\var e = .Room.attic
        \\on talks: pier
        \\area pier
        \\    var who = 1
        \\    cue look
        \\        go pier(whom = 2)
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "market/market.krt", .bytes = "area square\nend area\n" },
    },
        \\story.krt:2:9: 'cions' is not declared
        \\story.krt:3:9: 'squar' is not declared in folder 'market'
        \\story.krt:3:9: note: did you mean 'square'?
        \\story.krt:4:9: 'x' is not declared in cue 'look'
        \\story.krt:5:9: '.attic' is no item or enum
        \\story.krt:6:9: '.attic' is no item of 'Room'
        \\story.krt:7:4: 'talks' is no event: talk, near, enter, use or happen
        \\story.krt:7:4: note: did you mean 'talk'?
        \\story.krt:11:17: 'whom' is not declared in area 'pier'
        \\story.krt:11:17: note: did you mean 'who'?
        \\
    );
}

test "a name that finds nothing suggests the closest that would, if it is alone and close" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\enum Room: .kitchen, .stairs
        \\enum Tide: .rising, .risen
        \\var harbour = 1
        \\var a = harbor
        \\var b = .kichten
        \\var c = .Rom.stairs
        \\var d = .Room.stair
        \\var e = .Tide.risem
        \\var f = .Tide.kitchens
        \\var g = market.fishes
        \\area pier
        \\    var gulls = 1
        \\    cue look
        \\        gull + 1
        \\        go peir
        \\    end cue
        \\end area
        \\
        },
        // A name out of sight isn't suggested, nor one out of reach by its kind.
        .{ .path = "market/market.krt", .bytes = "var harbors = 1\nvar fish = 2\n" },
    },
        \\story.krt:4:9: 'harbor' is not declared
        \\story.krt:4:9: note: did you mean 'harbour'?
        \\story.krt:5:9: '.kichten' is no item or enum
        \\story.krt:5:9: note: did you mean 'kitchen'?
        \\story.krt:6:9: '.Rom' is no item or enum
        \\story.krt:6:9: note: did you mean 'Room'?
        \\story.krt:7:9: '.stair' is no item of 'Room'
        \\story.krt:7:9: note: did you mean 'stairs'?
        \\story.krt:8:9: '.risem' is no item of 'Tide'
        \\story.krt:8:9: note: did you mean 'risen'?
        \\story.krt:9:9: '.kitchens' is no item of 'Tide'
        \\story.krt:10:9: 'fishes' is not declared in folder 'market'
        \\story.krt:14:9: 'gull' is not declared
        \\story.krt:14:9: note: did you mean 'gulls'?
        \\story.krt:15:12: 'peir' is not declared
        \\story.krt:15:12: note: did you mean 'pier'?
        \\
    );
}

test "of two names as close none is suggested, nor one that stands in quotes" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var stall = 1
        \\var stale = 2
        \\var a = stal
        \\var b = stalls
        \\enum Room: .stairs, .stair
        \\var c = .stairz
        \\var d = .Room.stai
        \\enum Word: .@"end"
        \\var f = .Word.ende
        \\
        },
    },
        \\story.krt:3:9: 'stal' is not declared
        \\story.krt:4:9: 'stalls' is not declared
        \\story.krt:4:9: note: did you mean 'stall'?
        \\story.krt:6:9: '.stairz' is no item or enum
        \\story.krt:7:9: '.stai' is no item of 'Room'
        \\story.krt:7:9: note: did you mean 'stair'?
        \\story.krt:9:9: '.ende' is no item of 'Word'
        \\
    );
}

test "lookup is lexical: a routine doesn't see the area it is used from, nor a folder its levels" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var x = tide
        \\routine count
        \\    gulls + 1
        \\end routine
        \\area pier
        \\    var gulls = 1
        \\    cue look
        \\        count()
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "harbour/harbour.krt", .bytes = "var tide = 1\n" },
    },
        \\story.krt:1:9: 'tide' is not declared
        \\story.krt:3:5: 'gulls' is not declared
        \\
    );
}

test "a name that a scope around its own has shadows it" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 1
        \\var gulls = 2
        \\var tide = 3
        \\function price(coins) = coins
        \\area pier
        \\    var coins = 2
        \\end area
        \\
        },
        .{ .path = "harbour/harbour.krt", .bytes = "var coins = 3\narea pier\nend area\n" },
        .{ .path = "harbour/gulls/gulls.krt", .bytes = "var harbour = 4\n" },
        .{ .path = "harbour/tide.ziggy", .bytes = "{}\n" },
        .{ .path = "harbour/tide.ziggy-schema", .bytes = "$ = {:}int\n" },
    },
        \\harbour/gulls/gulls.krt:1:5: 'harbour' shadows a folder, at harbour
        \\harbour/harbour.krt:1:5: 'coins' shadows a variable, at story.krt:1:5
        \\harbour/harbour.krt:2:6: 'pier' shadows an area, at story.krt:5:6
        \\story.krt:4:16: 'coins' shadows a variable, at story.krt:1:5
        \\story.krt:6:9: 'coins' shadows a variable, at story.krt:1:5
        \\harbour/tide.ziggy: 'tide' shadows a variable, at story.krt:3:5
        \\harbour/gulls: 'gulls' shadows a variable, at story.krt:2:5
        \\
    );
}

test "an ambiguous bare item can't occur: an item name twice in the story is the tree's error" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "enum Room: .kitchen\nvar here = .kitchen\n" },
        .{ .path = "fair/fair.krt", .bytes = "enum Stall: .kitchen\n" },
    },
        \\story.krt:1:12: '.kitchen' is already an item of enum 'Stall', at fair/fair.krt:1:13
        \\
    );
}

test "every sample story resolves without diagnostics, as its golden dump" {
    try story_tree_test.expect_golden_dumps("names", golden_text);
}
