//! The tool files at the link (story_tools.zig, spec §3.7, §13.2.8): each with its schema,
//! read against it, and the schema against kreate's template.

const std = @import("std");
const story_testing = @import("story_testing.zig");
const story_templates = @import("story_templates.zig");

const Entry = @import("story_files.zig").Entry;
const expect_diagnostics = story_testing.expect_diagnostics;

const script =
    \\area a
    \\    cue c
    \\        | A.
    \\    end cue
    \\end area
    \\character hollis
    \\    | Hollis
    \\end character
    \\
;

test "§3.7: the templates' own files link" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "story.ziggy", .bytes = ".{ .start = \"a\", .languages = [\"en\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
        .{ .path = "cast.ziggy", .bytes = "{ \"hollis\": .{ .tones = [] } }\n" },
        .{ .path = "cast.ziggy-schema", .bytes = story_templates.cast.schema },
        .{ .path = "snippets.ziggy", .bytes =
        \\[ .{ .title = "Greeting", .group = "Talk", .text =
        \\    \\\\cue greeting
        \\    \\\\    | Hello.
        \\    \\\\end cue
        \\} ]
        \\
        },
        .{ .path = "snippets.ziggy-schema", .bytes = story_templates.snippets.schema },
    }, "");
}

test "§3.7.5: a snippet has a title and a text, and no script reads it" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script ++ "var a_count = @count(snippets)\n" },
        .{ .path = "snippets.ziggy", .bytes = "[ .{ .title = \"Greeting\" } ]\n" },
        .{ .path = "snippets.ziggy-schema", .bytes = story_templates.snippets.schema },
    },
        \\story.krt:9:22: 'snippets' is not declared
        \\snippets.ziggy:1:3: missing field 'text'
        \\
    );
}

test "§13.2.8: a tool file has its schema beside it, and reads against it" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "story.ziggy", .bytes = ".{ .start = \"a\", .languages = [\"en\"] }\n" },
        .{ .path = "cast.ziggy", .bytes = "{ \"hollis\": .{ .tone = [] } }\n" },
        .{ .path = "cast.ziggy-schema", .bytes = story_templates.cast.schema },
    },
        \\story.ziggy: a tool file has its schema beside it: 'story.ziggy-schema'
        \\cast.ziggy:1:16: Member has no field 'tone'
        \\
    );
}

test "§13.2.8: a tool file's schema holds the template's fields, types and markers" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "story.ziggy", .bytes = ".{ .start = \"a\", .cooldown = 3 }\n" },
        .{ .path = "story.ziggy-schema", .bytes =
        \\$ = Story
        \\
        \\struct Story {
        \\    start: ?bytes,
        \\    option_length_max: ?bytes,
        \\    cooldown: int,
        \\}
        \\
        },
        .{ .path = "cast.ziggy", .bytes = "{ \"hollis\": .{ .tones = [] } }\n" },
        .{ .path = "cast.ziggy-schema", .bytes =
        \\$ = {:}Member
        \\
        \\struct Member {
        \\    tones: []bytes,
        \\}
        \\
        },
    },
        \\story.ziggy-schema:4:5: 'start' is marked 'kreate: area' in kreate's template
        \\story.ziggy-schema:3:8: 'languages' is missing: kreate's template has it
        \\story.ziggy-schema:5:5: 'option_length_max' holds '?int' in kreate's template
        \\cast.ziggy-schema: kreate's template has the root '{:}Member', marked 'kreate: character'
        \\
    );
}

test "§13.2.8: a tool file holds no text template" {
    const schema = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        story_templates.cast.schema,
        "struct Member {",
        "struct Member {\n    /// kreate: template Slots\n    motto: ?bytes,",
    );
    defer std.testing.allocator.free(schema);
    const with_slots = try std.mem.concat(std.testing.allocator, u8, &.{
        schema[0..std.mem.lastIndexOfScalar(u8, schema, '}').?],
        "    struct Slots { left: int }\n}\n",
    });
    defer std.testing.allocator.free(with_slots);
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "cast.ziggy", .bytes = "{ \"hollis\": .{ .tones = [] } }\n" },
        .{ .path = "cast.ziggy-schema", .bytes = with_slots },
    },
        \\cast.ziggy-schema:10:5: a text template stands in a data file, not in a tool file
        \\
    );
}

test "§3.7.1: the manifest's start names an area" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "story.ziggy", .bytes = ".{ .start = \"hollis\", .languages = [\"en\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
    },
        \\story.ziggy:1:13: 'hollis' names no area: 'hollis' is a character, at story.krt:6:11
        \\story.krt:6:11: 'hollis' is a character, and story.ziggy:1:13 names it as an area
        \\
    );
}

test "§3.7.1: the manifest's option_length_max limits every option title" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\var coins = 3
        \\area a
        \\    cue c
        \\        | A.
        \\        do ? Short.
        \\        do ? Twelve chars
        \\        do ? Ünïcödé ok12
        \\        do ? {coins} coins, {if coins > 1: a long choice / no}
        \\        do ? {@em: Thirteen char}
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "story.ziggy", .bytes =
        \\.{ .languages = ["en"], .option_length_max = 12 }
        \\
        },
        .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
    },
        \\story.krt:8:9: a title of 21 code points or more: the manifest allows 12
        \\story.krt:9:9: a title of 13 code points or more: the manifest allows 12
        \\
    );
}

test "§3.7.1: the manifest's languages are ones kreate knows, each once" {
    const story: Entry = .{ .path = "story.krt", .bytes = "area a\n    cue c\n        | A.\n" ++
        "    end cue\nend area\n" };
    const schema: Entry = .{
        .path = "story.ziggy-schema",
        .bytes = story_templates.manifest.schema,
    };
    try expect_diagnostics(&.{
        story,
        .{ .path = "story.ziggy", .bytes =
        \\.{
        \\    .languages = [
        \\        "en",
        \\        "de-AT",
        \\        "tlh",
        \\        "en",
        \\        "zh_Hant_HK",
        \\        "",
        \\    ],
        \\}
        \\
        },
        schema,
    },
        \\story.ziggy:4:9: 'de-AT' is no language code: write one as "de" or "de_AT"
        \\story.ziggy:5:9: 'tlh' is a language kreate has no plural rules for
        \\story.ziggy:6:9: 'en' is there twice
        \\story.ziggy:8:9: '' is no language code: write one as "de" or "de_AT"
        \\
    );
    const named = try story_testing.linked_text(&.{
        story,
        .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"de_AT\", \"en\"] }\n" },
        schema,
    });
    const expected = "\nlanguages de_AT en\n";
    try std.testing.expect(std.mem.indexOf(u8, named, expected) != null);
}

test "§3.7.2: with a cast, every character has an entry that lists its tones" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\area a
        \\    cue c
        \\        hollis: (grim) | A.
        \\        hollis: (glad) | B.
        \\        wren: (glad) | C.
        \\        hollis: | D.
        \\    end cue
        \\end area
        \\character hollis
        \\    | Hollis
        \\end character
        \\character wren
        \\    | Wren
        \\end character
        \\
        },
        .{ .path = "cast.ziggy", .bytes =
        \\{
        \\    "hollis": .{ .tones = ["grim"] },
        \\    "fenn": .{ .tones = [] },
        \\}
        \\
        },
        .{ .path = "cast.ziggy-schema", .bytes = story_templates.cast.schema },
    },
        \\cast.ziggy:3:5: 'fenn' names no character: 'fenn' is not declared
        \\story.krt:12:11: 'wren' has no entry in cast.ziggy
        \\story.krt:4:18: the cast lists no tone 'glad' for 'hollis'
        \\
    );
}

test "§8.2.1: the linked story keeps where a stand-alone reader starts" {
    const two_areas =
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
    const first = try story_testing.linked_text(&.{.{ .path = "story.krt", .bytes = two_areas }});
    try std.testing.expect(std.mem.indexOf(u8, first, "\nstart area 0\n") != null);
    const named = try story_testing.linked_text(&.{
        .{ .path = "story.krt", .bytes = two_areas },
        .{ .path = "story.ziggy", .bytes = ".{ .start = \"b\", .languages = [\"en\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
    });
    try std.testing.expect(std.mem.indexOf(u8, named, "\nstart area 1\n") != null);
    const none = try story_testing.linked_text(&.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "harbour/harbour.krt", .bytes = two_areas },
    });
    try std.testing.expect(std.mem.indexOf(u8, none, "\nstart area none\n") != null);
}

const tags_schema =
    \\$ = Tags
    \\
    \\struct Tags {
    \\    /// kreate: text
    \\    title: bytes,
    \\    sound: bytes,
    \\    mood: Mood,
    \\    length_max: int,
    \\    volume: float,
    \\
    \\    union Mood {
    \\        warm,
    \\        dim,
    \\    }
    \\}
    \\
;

test "§9.4.5: with a tag schema, every tag reads KEY: VALUE of the key's type" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\# title: The Table
        \\# author: someone
        \\var coins = 3
        \\area a
        \\    cue c
        \\        | A.
        \\        # mood: dim
        \\        # mood: bright
        \\        # length_max: 24
        \\        # length_max: long
        \\        | B.
        \\        # volume: 0.5
        \\        # volume: -2
        \\        # volume: loud
        \\        # sound: {coins}
        \\        # noise: {coins}
        \\        # {coins}
        \\        # just words
        \\        | C.
        \\        # length_max:
        \\        # volume:
        \\        # mood:
        \\        # : dim
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "tags.ziggy-schema", .bytes = tags_schema },
    },
        \\story.krt:2:3: 'author' is no tag key of tags.ziggy-schema
        \\story.krt:8:17: 'mood' takes a case of 'Mood', not 'bright'
        \\story.krt:10:23: 'length_max' takes a whole number, not 'long'
        \\story.krt:14:19: 'volume' takes a number, not 'loud'
        \\story.krt:16:11: 'noise' is no tag key of tags.ziggy-schema
        \\story.krt:18:9: with a tag schema, a tag reads 'KEY: VALUE'
        \\story.krt:20:11: 'length_max' takes a whole number, not ''
        \\story.krt:21:11: 'volume' takes a number, not ''
        \\story.krt:22:11: 'mood' takes a case of 'Mood', not ''
        \\story.krt:23:9: '' is no tag key of tags.ziggy-schema
        \\
    );
}

test "§13.2.10: a tag's key, or a case, that was nearly right" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes =
        \\area a
        \\    cue c
        \\        #  modo: dim
        \\        # mood:  dimm
        \\        # volume: dimm
        \\        # sonud: {1}
        \\        | A.
        \\    end cue
        \\end area
        \\
        },
        .{ .path = "tags.ziggy-schema", .bytes = tags_schema },
    },
        \\story.krt:3:12: 'modo' is no tag key of tags.ziggy-schema
        \\story.krt:3:12: note: did you mean 'mood'?
        \\story.krt:4:18: 'mood' takes a case of 'Mood', not 'dimm'
        \\story.krt:4:18: note: did you mean 'dim'?
        \\story.krt:5:19: 'volume' takes a number, not 'dimm'
        \\story.krt:6:11: 'sonud' is no tag key of tags.ziggy-schema
        \\story.krt:6:11: note: did you mean 'sound'?
        \\
    );
}

test "§3.7.3: a tag schema is one struct of tag values" {
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "tags.ziggy-schema", .bytes =
        \\$ = Tags
        \\
        \\struct Tags {
        \\    loud: bool,
        \\    cards: []bytes,
        \\}
        \\
        },
    },
        \\tags.ziggy-schema:4:5: 'loud' holds no tag value: a number, a union or text
        \\tags.ziggy-schema:5:5: 'cards' holds no tag value: a number, a union or text
        \\
    );
    try expect_diagnostics(&.{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "tags.ziggy-schema", .bytes = "$ = {:}int\n" },
    },
        \\tags.ziggy-schema: a tag schema is one struct, its fields the tag keys
        \\
    );
}
