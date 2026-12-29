//! The plural texts of data (story_plurals.zig, story_keys.zig): their forms against the
//! source language's, and their uses in scripts, through the whole link.

const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    name: bytes,
    \\    /// kreate: plural
    \\    plural: ?[]bytes,
    \\}
;

const cards =
    \\{
    \\    "moth": .{ .name = "Moth", .plural = ["moth", "moths"] },
    \\    "owl": .{ .name = "Owl", .plural = null },
    \\}
;

const short_cards =
    \\{
    \\    "moth": .{ .name = "Moth", .plural = ["moth"] },
    \\    "owl": .{ .name = "Owl", .plural = ["owl", "owls"] },
    \\    "hare": .{ .name = "Hare", .plural = [] },
    \\    "ox": .{ .name = "Ox", .plural = ["a", "b", "c", "d"] },
    \\}
;

const pier =
    \\area pier
    \\    cue look
    \\        | Look.
    \\    end cue
    \\end area
    \\
;

fn data_entries(comptime data: []const u8, comptime script: []const u8) [3]Entry {
    return .{
        .{ .path = "cards.ziggy", .bytes = data },
        .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
        .{ .path = "story.krt", .bytes = script },
    };
}

fn manifest(comptime languages: []const u8) [2]Entry {
    return .{
        .{ .path = "story.ziggy", .bytes = ".languages = [" ++ languages ++ "],\n" },
        .{ .path = "story.ziggy-schema", .bytes = @import("story_templates.zig").manifest.schema },
    };
}

test "a plural text has the source language's forms, English without a manifest" {
    try expect_diagnostics(&data_entries(cards, pier), "");
    try expect_diagnostics(&data_entries(short_cards, pier),
        \\cards.ziggy:2:42: 1 plural form, and the source language has 2: one, other
        \\cards.ziggy:4:42: 0 plural forms, and the source language has 2: one, other
        \\cards.ziggy:5:38: 4 plural forms, and the source language has 2: one, other
        \\
    );
}

test "a plural text has the forms of the manifest's first language" {
    try expect_diagnostics(&(data_entries(short_cards, pier) ++ manifest("\"pl\", \"en\"")),
        \\cards.ziggy:2:42: 1 plural form, and the source language has 4: one, few, many, other
        \\cards.ziggy:3:40: 2 plural forms, and the source language has 4: one, few, many, other
        \\cards.ziggy:4:42: 0 plural forms, and the source language has 4: one, few, many, other
        \\
    );
    try expect_diagnostics(&(data_entries(cards, pier) ++ manifest("\"ja\"")),
        \\cards.ziggy:2:42: 2 plural forms, and the source language has 1: other
        \\
    );
}

test "without a known source language, no plural text is judged" {
    try expect_diagnostics(&(data_entries(short_cards, pier) ++ manifest("\"xx\", \"en\"")),
        \\story.ziggy:1:15: 'xx' is a language kreate has no plural rules for
        \\
    );
}

test "a plural text in the cast has the source language's forms" {
    const cast = [_]Entry{
        .{ .path = "cast.ziggy", .bytes = "{ \"wren\": .{ .tones = [], .many = [\"wren\"] } }\n" },
        .{ .path = "cast.ziggy-schema", .bytes =
        \\/// kreate: character
        \\$ = {:}Character
        \\
        \\struct Character {
        \\    portrait: ?bytes,
        \\    color: ?bytes,
        \\    voice: ?bytes,
        \\    tones: []bytes,
        \\    /// kreate: plural
        \\    many: []bytes,
        \\}
        },
    };
    const script = "character wren\n    | Wren\nend character\n" ++ pier;
    try expect_diagnostics(&(data_entries(cards, script) ++ cast),
        \\cast.ziggy:1:35: 1 plural form, and the source language has 2: one, other
        \\
    );
}

test "'@plural_of' reads a plural text, also through a variable and a parameter" {
    try expect_diagnostics(&data_entries(cards,
        \\var many = cards.moth.plural
        \\function count(kind: .CardKind, n) = | {n} {@plural_of(n, kind.plural)}
        \\function given(forms, n) = | {n} {@plural_of(n, forms)}
        \\area pier
        \\    cue look
        \\        | {count(.moth, 2)}, {@plural_of(1, many)}, {given(cards.moth.plural, 3)}.
        \\        | {@plural_of(2, @field(cards.moth, "plural")) + "!"}
        \\        # owls: {@plural_of(2, .moth.plural)}
        \\    end cue
        \\end area
        \\
    ), "");
}

test "a plural text is neither printed, joined nor compared" {
    try expect_diagnostics(&data_entries(cards,
        \\var many = cards.moth.plural
        \\var shout = "Two " + cards.moth.plural
        \\function all = cards.moth.plural
        \\function line(kind: .CardKind) = | {kind.name}: {kind.plural}
        \\function same = many == "moths"
        \\area pier
        \\    cue look
        \\        needs many != cards.moth.plural
        \\        | {many} {all} {if many == "moth": a / {many}} {@em: {many}}
        \\        # moths: {.moth.plural}
        \\        do pick again ? Pick {@field(cards.moth, "plural")}
        \\            | {@field(@random_item(.CardKind), "plural")}
        \\    end cue
        \\end area
        \\
    ),
        \\story.krt:2:22: 'cards.moth.plural' is a plural text, not joined: use '@plural_of'
        \\story.krt:4:50: 'kind.plural' is a plural text, not printed: use '@plural_of'
        \\story.krt:5:17: 'many' is a plural text, not compared: use '@plural_of'
        \\story.krt:9:12: 'many' is a plural text, not printed: use '@plural_of'
        \\story.krt:9:19: 'all' is a plural text, not printed: use '@plural_of'
        \\story.krt:9:28: 'many' is a plural text, not compared: use '@plural_of'
        \\story.krt:9:49: 'many' is a plural text, not printed: use '@plural_of'
        \\story.krt:9:63: 'many' is a plural text, not printed: use '@plural_of'
        \\story.krt:10:19: 'moth.plural' is a plural text, not printed: use '@plural_of'
        \\story.krt:11:38: '@field' gives a plural text, not printed: use '@plural_of'
        \\story.krt:12:36: '@field' gives a plural text, not printed: use '@plural_of'
        \\story.krt:8:15: 'many' is a plural text, not compared: use '@plural_of'
        \\story.krt:8:23: 'cards.moth.plural' is a plural text, not compared: use '@plural_of'
        \\
    );
}
