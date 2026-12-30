//! What diagnostics offer (story_suggestions.zig): each suggestion in a Ziggy file, and that
//! the edits mend the story.

const std = @import("std");
const testing = std.testing;
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    power: int,
    \\    /// kreate: item CardKind
    \\    grows_into: any,
    \\    /// kreate: character
    \\    voice: bytes,
    \\
    \\    struct Unused {
    \\        /// kreate: item CardKid
    \\        a: any,
    \\        /// kreate: item Thing
    \\        b: any,
    \\    }
    \\}
    \\
;

fn entries(comptime script: []const u8, comptime cards: []const u8) [4]Entry {
    return .{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "port/port.krt", .bytes = "character wren\n    | Wren\nend character\n" },
        .{ .path = "cards.ziggy", .bytes = cards },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
    };
}

/// Follows each suggestion, then expects the files that changed and what is still told.
fn expect_mended(story: []const Entry, expected: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var mended = story;
    const mends_max = 32;
    for (0..mends_max) |_| {
        mended = try story_testing.mend(arena.allocator(), mended) orelse break;
    } else return error.TestUnexpectedResult;
    var text: std.Io.Writer.Allocating = .init(arena.allocator());
    for (story, mended) |before, after| {
        if (std.mem.eql(u8, before.bytes, after.bytes)) continue;
        try text.writer.print("{s}:\n{s}", .{ after.path, after.bytes });
    }
    try text.writer.writeAll(try story_testing.check_text(mended));
    try testing.expectEqualStrings(expected, text.written());
}

const typos = entries(
    \\function here = 1
    \\var a = her + cards.moth.pwoer
    \\var b = .CardKid.moth
    \\function power_of(kind: .CardKnid) = kind.powr
    \\
,
    \\{
    \\    "moth": .{ .power = 1, .grows_into = .addre, .voice = "port.wrne" },
    \\    "adder": .{ .power = 2, .grows_into = .none, .voice = "prot.wren" },
    \\}
    \\
);

test "a name in a data file suggests the closest that would stand there" {
    try expect_diagnostics(&typos,
        \\cards.ziggy:2:42: '.addre' is no item of 'CardKind'
        \\cards.ziggy:2:42: note: did you mean 'adder'?
        \\cards.ziggy:3:43: '.none' is no item of 'CardKind'
        \\cards.ziggy-schema:12:9: 'CardKid' names no enum
        \\cards.ziggy-schema:12:9: note: did you mean 'CardKind'?
        \\cards.ziggy-schema:14:9: 'Thing' names no enum
        \\story.krt:2:9: 'her' is not declared
        \\story.krt:2:9: note: did you mean 'here'?
        \\story.krt:3:9: '.CardKid' is no item or enum
        \\story.krt:3:9: note: did you mean 'CardKind'?
        \\story.krt:4:25: '.CardKnid' is no item or enum
        \\story.krt:4:25: note: did you mean 'CardKind'?
        \\story.krt:2:15: 'pwoer' is not a field of 'Card'
        \\story.krt:2:15: note: did you mean 'power'?
        \\cards.ziggy:2:59: 'port.wrne' names no character: 'wrne' is not declared in folder 'port'
        \\cards.ziggy:2:59: note: did you mean 'wren'?
        \\cards.ziggy:3:59: 'prot.wren' names no character: 'prot' is not declared
        \\cards.ziggy:3:59: note: did you mean 'port'?
        \\
    );
}

test "the edits mend the story" {
    try expect_mended(&typos,
        \\story.krt:
        \\function here = 1
        \\var a = here + cards.moth.power
        \\var b = .CardKind.moth
        \\function power_of(kind: .CardKind) = kind.power
        \\cards.ziggy:
        \\{
        \\    "moth": .{ .power = 1, .grows_into = .adder, .voice = "port.wren" },
        \\    "adder": .{ .power = 2, .grows_into = .none, .voice = "port.wren" },
        \\}
        \\cards.ziggy-schema:
        \\/// kreate: enum CardKind
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    power: int,
        \\    /// kreate: item CardKind
        \\    grows_into: any,
        \\    /// kreate: character
        \\    voice: bytes,
        \\
        \\    struct Unused {
        \\        /// kreate: item CardKind
        \\        a: any,
        \\        /// kreate: item Thing
        \\        b: any,
        \\    }
        \\}
        \\cards.ziggy:3:43: '.none' is no item of 'CardKind'
        \\cards.ziggy-schema:14:9: 'Thing' names no enum
        \\
    );
}

test "of two fields, entries or items as close in data none is suggested" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var a = cards.moths.power
        \\var b = cards.adder.pose
        \\var c = cards.thirt
        \\var d = cards.adder.powerful
        \\
        },
        .{ .path = "cards.ziggy", .bytes =
        \\{
        \\    "mothy": .{ .power = 1, .post = .mothz, .posy = 1 },
        \\    "mothe": .{ .power = 1, .post = .xyz, .posy = 1 },
        \\    "adder": .{ .power = 1, .post = .adder, .posy = 1 },
        \\    "third": .{ .power = 1, .post = .addr, .posy = 1 },
        \\}
        \\
        },
        .{ .path = "cards.ziggy-schema", .bytes =
        \\/// kreate: enum CardKind
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    power: int,
        \\    /// kreate: item CardKind
        \\    post: any,
        \\    posy: int,
        \\}
        \\
        },
    },
        \\cards.ziggy:2:37: '.mothz' is no item of 'CardKind'
        \\cards.ziggy:3:37: '.xyz' is no item of 'CardKind'
        \\cards.ziggy:5:37: '.addr' is no item of 'CardKind'
        \\cards.ziggy:5:37: note: did you mean 'adder'?
        \\story.krt:1:9: 'cards' has no entry 'moths'
        \\story.krt:2:9: 'pose' is not a field of 'Card'
        \\story.krt:3:9: 'cards' has no entry 'thirt'
        \\story.krt:3:9: note: did you mean 'third'?
        \\story.krt:4:9: 'powerful' is not a field of 'Card'
        \\
    );
}

test "a path in a string with an escape has no suggestion" {
    try expect_diagnostics(&entries("",
        \\{
        \\    "moth": .{ .power = 1, .grows_into = .moth, .voice = "p\u{6f}rt.wrne" },
        \\}
        \\
    ),
        \\cards.ziggy-schema:12:9: 'CardKid' names no enum
        \\cards.ziggy-schema:12:9: note: did you mean 'CardKind'?
        \\cards.ziggy-schema:14:9: 'Thing' names no enum
        \\cards.ziggy:2:58: 'port.wrne' names no character: 'wrne' is not declared in folder 'port'
        \\
    );
}

test "a broken marker is mended a word at a time" {
    const schema =
        \\$ = Card
        \\
        \\struct Card {
        \\    /// kraete: tmplate Slot 80
        \\    rules: bytes,
        \\
        \\    struct Slots { left: int }
        \\}
        \\
    ;
    const story = [_]Entry{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "card.ziggy", .bytes = ".rules = \"Hello.\"\n" },
        .{ .path = "card.ziggy-schema", .bytes = schema },
    };
    try expect_mended(&story, "card.ziggy-schema:\n" ++
        \\$ = Card
        \\
        \\struct Card {
        \\    /// kreate: template Slots 80
        \\    rules: bytes,
        \\
        \\    struct Slots { left: int }
        \\}
        \\
    );
}

test "a marker without a close kind, or with two close structs, has no suggestion" {
    const cases = [_][2][]const u8{
        .{ "number", "unknown marker kind: the kinds are text, area, character, plural, enum, " ++
            "item and template" },
        .{ "template Sloty", "'Sloty' names no struct declared in the root struct or around " ++
            "this field" },
    };
    for (cases) |case| {
        const marker, const message = case;
        var schema: [256]u8 = undefined;
        var told: [256]u8 = undefined;
        try expect_diagnostics(&.{
            .{ .path = "story.krt", .bytes = "" },
            .{ .path = "card.ziggy", .bytes = ".rules = \"Hello.\"\n" },
            .{ .path = "card.ziggy-schema", .bytes = try std.fmt.bufPrint(&schema,
                \\$ = Card
                \\struct Card {{
                \\    /// kreate: {s}
                \\    rules: bytes,
                \\    struct Slots {{ left: int }}
                \\    struct Slott {{ left: int }}
                \\}}
                \\
            , .{marker}) },
        }, try std.fmt.bufPrint(&told, "card.ziggy-schema:3:5: {s}\n", .{message}));
    }
}
