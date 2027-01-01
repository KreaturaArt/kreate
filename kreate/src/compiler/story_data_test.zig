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

test "a default item is an item of its enum, at the schema" {
    const defaults_schema =
        \\$ = {:}Entry
        \\
        \\struct Entry {
        \\    /// kreate: item Moment
        \\    when: any = .begins,
        \\    /// kreate: item Moment
        \\    then: ?any = .later,
        \\}
    ;
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
        .{ .path = "log.ziggy", .bytes = "{ \"a\": .{}, \"b\": .{ .then = .ended } }" },
        .{ .path = "log.ziggy-schema", .bytes = defaults_schema },
    },
        \\log.ziggy-schema:7:18: '.later' is no item of 'Moment'
        \\
    );
}

test "§13.2.7: a text template's item slot is an item of a keyed map's enum" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "cards.ziggy", .bytes = "{ \"moth\": .{ .rules = \"Hello.\" } }\n" },
        .{ .path = "cards.ziggy-schema", .bytes =
        \\/// kreate: enum CardKind
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    /// kreate: template Slots 80
        \\    rules: bytes,
        \\
        \\    struct Slots {
        \\        /// kreate: item CardKind
        \\        summons: any,
        \\        /// kreate: item Moment
        \\        when: any,
        \\        /// kreate: item Nothing
        \\        other: any,
        \\    }
        \\}
        },
        .{ .path = "game.ziggy-schema", .bytes = game_schema },
    },
        \\cards.ziggy-schema:13:9: 'Nothing' names no enum
        \\cards.ziggy-schema:11:9: a slot's item has an entry, but 'Moment' is no keyed map's enum
        \\
    );
}

test "§13.2.7: a text template's marker, and a slot, that break a rule" {
    const cases = [_][]const u8{
        "/// kreate: template\n    rules: bytes,\n    struct Slots { left: int }",
        "/// kreate: template Slots 8x\n    rules: bytes,\n    struct Slots { left: int }",
        "/// kreate: template Slots\n    rules: int,\n    struct Slots { left: int }",
        "/// kreate: template Slot\n    rules: bytes,\n    struct Slots { left: int }",
        "/// kreate: template Slots\n    rules: bytes,\n    struct Slots { left: []int }",
        "/// kreate template Slots\n    rules: bytes,\n    struct Slots { left: int }",
    };
    const expected = [_][]const u8{
        "2:5: 'kreate: item' needs an enum's name, and 'kreate: template' a struct's",
        "2:5: a marker is exactly '/// kreate: KIND', with one argument at most, or " ++
            "'template NAME LIMIT' or 'range 1 100'",
        "2:5: 'kreate: template' can't stand on this field",
        "2:5: 'Slot' names no struct declared in the root struct or around this field\n" ++
            "card.ziggy-schema:2:5: note: did you mean 'Slots'?",
        "4:20: the slot 'left' is a bool, int, float or bytes without a marker, or an any " ++
            "marked 'kreate: item'",
        "2:5: this doc line comes close to a marker: write '/// kreate: KIND'\n" ++
            "card.ziggy-schema:2:5: note: did you mean 'kreate:'?",
    };
    for (cases, expected) |case, message| {
        var schema: [256]u8 = undefined;
        var told: [256]u8 = undefined;
        try expect_diagnostics(&.{
            .{ .path = "story.krt", .bytes = "" },
            .{ .path = "card.ziggy", .bytes = ".rules = \"Hello.\"\n" },
            .{ .path = "card.ziggy-schema", .bytes = try std.fmt.bufPrint(
                &schema,
                "$ = Card struct Card {{\n    {s}\n}}\n",
                .{case},
            ) },
        }, try std.fmt.bufPrint(&told, "card.ziggy-schema:{s}\n", .{message}));
    }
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
        \\.: a story holds at most 256 data files
        \\
    );
    try expect_diagnostics(data_entries[0 .. data_entries.len - 2], "");
}

test "§13.2.7: an enum schema names no value: no field, and only marked unions" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "game.ziggy-schema", .bytes =
        \\$ = Game
        \\
        \\struct Game {
        \\    gold: int,
        \\    /// kreate: enum
        \\    union Moment { begins, ended }
        \\    union Weather { rain, sun }
        \\}
        \\
        },
        .{ .path = "odd.ziggy-schema", .bytes = "$ = {:}int\n" },
    },
        \\game.ziggy-schema:4:5: an enum schema's root has no fields: it names no value
        \\game.ziggy-schema:7:11: an enum schema's unions are marked 'kreate: enum'
        \\odd.ziggy-schema: an enum schema's root is a struct without fields
        \\
    );
}

test "§13.2.7: a case's event data is a struct, in an enum schema only" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "game.ziggy-schema", .bytes =
        \\$ = Game
        \\
        \\struct Game {
        \\    /// kreate: enum
        \\    union Moment { begins: int, ended }
        \\}
        \\
        },
        .{ .path = "cards.ziggy", .bytes = "{}\n" },
        .{ .path = "cards.ziggy-schema", .bytes =
        \\/// kreate: enum CardKind
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    kind: Kind,
        \\
        \\    /// kreate: enum
        \\    union Kind { beast: Card, bird }
        \\}
        \\
        },
        .{ .path = "names.ziggy", .bytes = "{}\n" },
        .{ .path = "names.ziggy-schema", .bytes =
        \\$ = {:}Name
        \\
        \\struct Name {
        \\    /// kreate: text
        \\    /// kreate: text
        \\    name: bytes,
        \\}
        \\
        },
    },
        \\cards.ziggy-schema:8:18: a case carries data only in an enum schema
        \\names.ziggy-schema:5:5: a marker must be the first doc line
        \\game.ziggy-schema:5:20: a marked union's case carries a struct
        \\
    );
}

var long_text: [1100]u8 = undefined;
var many_entries: [4200 * 12]u8 = undefined;

test "§13.2.7: a text value over 1024 bytes, a key that isn't a name, a map over 4096" {
    var text: std.Io.Writer = .fixed(&long_text);
    try text.writeAll("{ \"moth\": \"");
    for (0..1025) |_| try text.writeAll("x");
    try text.writeAll("\" }\n");
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "names.ziggy", .bytes = text.buffered() },
        .{ .path = "names.ziggy-schema", .bytes = "$ = {:}bytes\n" },
        .{ .path = "kinds.ziggy", .bytes = "{ \"my-kind\": 1 }\n" },
        .{ .path = "kinds.ziggy-schema", .bytes = "/// kreate: enum Kind\n$ = {:}int\n" },
    },
        \\kinds.ziggy:1:3: a key of Kind names an item: an identifier, not a keyword
        \\names.ziggy:1:11: longer than 1024 bytes
        \\
    );
    var entries: std.Io.Writer = .fixed(&many_entries);
    try entries.writeAll("{\n");
    for (0..limits.data_entries_per_container_max + 1) |index| {
        try entries.print("\"k{d}\": 1,\n", .{index});
    }
    try entries.writeAll("}\n");
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "counts.ziggy", .bytes = entries.buffered() },
        .{ .path = "counts.ziggy-schema", .bytes = "$ = {:}int\n" },
    },
        \\counts.ziggy:4098:1: more than 4096 entries
        \\
    );
}
