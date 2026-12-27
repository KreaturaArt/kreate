//! The story's data files, as far as names go (story_data.zig): each rule, through the tree.

const std = @import("std");
const testing = std.testing;
const limits = @import("core").limits;
const story_files = @import("story_files.zig");
const story_tree_test = @import("story_tree_test.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_tree_test.expect_diagnostics;

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    power: int,
    \\    /// kreate: item CardKind
    \\    grows_into: any,
    \\}
;

const cards = "{\n    \"moth\": .{ .power = 1, .grows_into = .adder },\n" ++
    "    \"adder\": .{ .power = 2, .grows_into = .adder },\n}\n";

test "a data file is a name of its folder, and a keyed map declares an enum" {
    const text = try story_tree_test.tree_text(&.{
        .{ .path = "story.krt", .bytes = "var strong = .adder\n" },
        .{ .path = "cards.ziggy", .bytes = cards },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
    });
    try testing.expect(std.mem.indexOf(u8, text,
        \\  1 enum 'CardKind' in folder 0 at cards.ziggy:2:5
        \\  2 item 'moth' in 1 at cards.ziggy:2:5
        \\  3 item 'adder' in 1 at cards.ziggy:3:5
        \\data files 1
        \\  0 'cards' in folder 0 at cards.ziggy
        \\
    ) != null);
    try testing.expectEqualStrings("", story_tree_test.diagnostics_of(text));
}

test "a data file has its schema beside it, and a name" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "lonely.ziggy", .bytes = "{}" },
        .{ .path = "my-cards.ziggy", .bytes = "{}" },
        .{ .path = "my-cards.ziggy-schema", .bytes = "$ = {:}int" },
        .{ .path = "cue.ziggy", .bytes = "{}" },
        .{ .path = "cue.ziggy-schema", .bytes = "$ = {:}int" },
    },
        \\cue.ziggy: a data file's name is a name of its folder: an identifier, and no keyword
        \\lonely.ziggy: a data file has its schema beside it: 'NAME.ziggy-schema'
        \\my-cards.ziggy: a data file's name is a name of its folder: an identifier, and no keyword
        \\
    );
}

test "a data file's name clashes with a declaration or a folder of its folder" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "var relics = 1\n" },
        .{ .path = "relics.ziggy", .bytes = "{}" },
        .{ .path = "relics.ziggy-schema", .bytes = "$ = {:}int" },
        .{ .path = "fair/fair.krt", .bytes = "" },
        .{ .path = "fair.ziggy", .bytes = "{}" },
        .{ .path = "fair.ziggy-schema", .bytes = "$ = {:}int" },
    },
        \\fair.ziggy: 'fair' is already a folder in this folder
        \\relics.ziggy: 'relics' is already declared in this folder, at story.krt:1:5
        \\
    );
}

test "a document that fails its schema says where" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "cards.ziggy", .bytes = "{\n    \"moth\": .{ .power = \"one\" },\n}\n" },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
    },
        \\cards.ziggy:2:13: missing field 'grows_into'
        \\
    );
}

const game_schema =
    \\$ = Game
    \\
    \\struct Game {
    \\    /// kreate: enum
    \\    union Moment { begins, ended }
    \\}
;

test "a marked union in several schemas is one enum, if its cases are the same" {
    const text = try story_tree_test.tree_text(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "more.ziggy-schema", .bytes = game_schema },
    });
    try testing.expect(std.mem.indexOf(u8, text, "declarations 3\n") != null);
    try testing.expectEqualStrings("", story_tree_test.diagnostics_of(text));
    const other =
        \\$ = Game
        \\
        \\struct Game {
        \\    /// kreate: enum
        \\    union Moment { ended, begins }
        \\}
    ;
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "more.ziggy-schema", .bytes = other },
    },
        \\more.ziggy-schema:5:11: the enum 'Moment' has other cases than at game.ziggy-schema:5:11
        \\game.ziggy-schema:5:11: the enum 'Moment' has other cases than at more.ziggy-schema:5:11
        \\
    );
}

test "data enums share the story's namespace with the scripts' enums" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "enum CardKind: .moth\nenum Moments: .begins\n" },
        .{ .path = "cards.ziggy", .bytes = cards },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
    },
        \\cards.ziggy:2:5: '.CardKind' is already an enum, at story.krt:1:6
        \\game.ziggy-schema:5:20: '.begins' is already an item of enum 'Moments', at story.krt:2:15
        \\cards.ziggy:2:42: '.adder' is no item of 'CardKind'
        \\cards.ziggy:3:43: '.adder' is no item of 'CardKind'
        \\
    );
}

const log = "{\n    \"a\": .{ .when = .begins },\n    \"b\": .{ .when = .later },\n}\n";

test "an item value is an item of its enum, and an item marker names an enum" {
    const loose_schema =
        \\$ = {:}Entry
        \\
        \\struct Entry {
        \\    /// kreate: item Moment
        \\    when: any,
        \\
        \\    struct Unused {
        \\        /// kreate: item Nothing
        \\        other: any,
        \\    }
        \\}
    ;
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "log.ziggy", .bytes = log },
        .{ .path = "log.ziggy-schema", .bytes = loose_schema },
    },
        \\log.ziggy:3:21: '.later' is no item of 'Moment'
        \\log.ziggy-schema:8:9: 'Nothing' names no enum
        \\
    );
}

test "the tool files' schemas are no enum schemas" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "tags.ziggy-schema", .bytes = "$ = Tags\n\nstruct Tags { title: bytes }\n" },
        .{ .path = "cast.ziggy", .bytes = "{}" },
    }, "");
}

var data_entries: [1 + 2 * (limits.data_files_per_story_max + 1)]Entry = undefined;
var data_paths: [2 * (limits.data_files_per_story_max + 1)][32]u8 = undefined;

test "a story holds 256 data files at most" {
    data_entries[0] = .{ .path = "story.krt", .bytes = "var coins = 1\n" };
    for (0..limits.data_files_per_story_max + 1) |index| {
        const document = &data_paths[2 * index];
        const schema = &data_paths[2 * index + 1];
        data_entries[1 + 2 * index] = .{
            .path = try std.fmt.bufPrint(document, "d{d}.ziggy", .{index}),
            .bytes = "{}\n",
        };
        data_entries[2 + 2 * index] = .{
            .path = try std.fmt.bufPrint(schema, "d{d}.ziggy-schema", .{index}),
            .bytes = "$ = {:}int\n",
        };
    }
    try expect_diagnostics(&data_entries,
        \\.: a story declares at most 256 data files
        \\
    );
    try expect_diagnostics(data_entries[0 .. data_entries.len - 2], "");
}
