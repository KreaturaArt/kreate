//! What a story with a cast offers (story_cast.zig, story_cast_edits.zig): a tone that was
//! meant, and the entry or tone the cast lacks, in every layout a cast may have.

const std = @import("std");
const story_files = @import("story_files.zig");
const story_templates = @import("story_templates.zig");
const story_testing = @import("story_testing.zig");

const Entry = story_files.Entry;
const expect_mended = story_testing.expect_mended;

const script =
    \\area pier
    \\    cue look
    \\        kit: (glad) | A.
    \\        bay.wren: (@"end") | B.
    \\    end cue
    \\end area
    \\character kit
    \\    | Kit
    \\end character
    \\
;

const bay = "character wren\n    | Wren\nend character\n";

fn entries(cast: []const u8, schema: []const u8) [4]Entry {
    return .{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "bay/bay.krt", .bytes = bay },
        .{ .path = "cast.ziggy", .bytes = cast },
        .{ .path = "cast.ziggy-schema", .bytes = schema },
    };
}

test "an entry or a tone that is missing is added, in any layout of the cast" {
    const cases = [_][2][]const u8{
        .{
            "{}\n",
            \\{
            \\    "bay.wren": .{ .tones = ["end"] },
            \\    "kit": .{ .tones = ["glad"] },
            \\}
            \\
        },
        .{
            "// The cast.\n{\n    // Nobody yet.\n}\n",
            \\// The cast.
            \\{
            \\    "bay.wren": .{ .tones = ["end"] },
            \\    "kit": .{ .tones = ["glad"] },
            \\    // Nobody yet.
            \\}
            \\
        },
        .{
            "{ \"kit\": .{ .tones = [] } }\n",
            \\{ "kit": .{ .tones = ["glad"] },
            \\    "bay.wren": .{ .tones = ["end"] } }
            \\
        },
        .{
            "{ \"kit\": .{}, \"bay.wren\": .{ .color = \"red\", } }\n",
            \\{ "kit": .{ .tones = ["glad"] }, "bay.wren": .{ .color = "red", .tones = ["end"], } }
            \\
        },
        .{
            "{\n    \"kit\": .{\n        // Shy.\n    },\n}\n",
            \\{
            \\    "kit": .{ .tones = ["glad"]
            \\        // Shy.
            \\    },
            \\    "bay.wren": .{ .tones = ["end"] },
            \\}
            \\
        },
        .{
            "{\n    \"kit\": .{ .tones = [\"dry\", \"wry\"] }, // Kit.\n    // Done.\n}\n",
            \\{
            \\    "kit": .{ .tones = ["dry", "wry", "glad"] }, // Kit.
            \\    "bay.wren": .{ .tones = ["end"] },
            \\    // Done.
            \\}
            \\
        },
        .{
            "{\n    \"kit\": .{\n        .tones = [\n            \"dry\",\n        ],\n    },\n}\n",
            \\{
            \\    "kit": .{
            \\        .tones = [
            \\            "dry", "glad",
            \\        ],
            \\    },
            \\    "bay.wren": .{ .tones = ["end"] },
            \\}
            \\
        },
    };
    for (cases) |case| {
        const cast, const mended = case;
        var expected: [512]u8 = undefined;
        const text = try std.fmt.bufPrint(&expected, "cast.ziggy:\n{s}", .{mended});
        try expect_mended(&entries(cast, story_templates.cast.schema), text);
    }
}

const Schema = struct { fields: []const u8, entry: ?[]const u8 };

test "an entry has every field its schema asks for, if each has an empty value" {
    const cases = [_]Schema{
        .{
            .fields = "    plate: bytes,\n    height: int,\n    speed: float,\n    " ++
                "is_shy: bool,\n    lines: {:}int,\n    nick: ?bytes,\n" ++
                "    /// kreate: range 1 9\n    age: int,\n",
            .entry = ".tones = [], .plate = \"\", .height = 0, .speed = 0.0, .is_shy = false, " ++
                ".lines = {}, .age = 1",
        },
        .{ .fields = "    extra: any,\n", .entry = null },
    };
    for (cases) |case| {
        var schema: [2048]u8 = undefined;
        const template = story_templates.cast.schema;
        const end = std.mem.lastIndexOfScalar(u8, template, '}').?;
        const story = [_]Entry{
            .{ .path = "story.krt", .bytes = "character kit\n    | Kit\nend character\n" },
            .{ .path = "cast.ziggy", .bytes = "{\n}\n" },
            .{ .path = "cast.ziggy-schema", .bytes = try std.fmt.bufPrint(&schema, "{s}{s}}}\n", .{
                template[0..end], case.fields,
            }) },
        };
        var expected: [512]u8 = undefined;
        try expect_mended(&story, if (case.entry) |entry|
            try std.fmt.bufPrint(&expected, "cast.ziggy:\n{{\n    \"kit\": .{{ {s} }},\n}}\n", .{
                entry,
            })
        else
            "story.krt:1:11: 'kit' has no entry in cast.ziggy\n");
    }
}

test "a tone close to one the cast lists is a slip" {
    const cast =
        \\{
        \\    "kit": .{ .tones = ["gald", "dry"] },
        \\    "bay.wren": .{ .tones = ["ende", "emd", "a \"b\""] },
        \\}
        \\
    ;
    try story_testing.expect_diagnostics(&entries(cast, story_templates.cast.schema),
        \\story.krt:3:15: the cast lists no tone 'glad' for 'kit'
        \\story.krt:3:15: note: did you mean 'gald'?
        \\story.krt:4:20: the cast lists no tone 'end' for 'wren'
        \\
    );
    const story = entries(cast, story_templates.cast.schema);
    var expected: [1024]u8 = undefined;
    try expect_mended(&story, try std.fmt.bufPrint(&expected,
        \\story.krt:
        \\area pier
        \\    cue look
        \\        kit: (gald) | A.
        \\{s}cast.ziggy:
        \\{{
        \\    "kit": .{{ .tones = ["gald", "dry"] }},
        \\    "bay.wren": .{{ .tones = ["ende", "emd", "a \"b\"", "end"] }},
        \\}}
        \\
    , .{script[std.mem.indexOf(u8, script, "        bay.wren").?..]}));
}

test "a full array of tones, one that ends in lines of text, and a tone in need of an escape" {
    const tones = [_][]const u8{
        "\"aa\", \"aa\", \"aa\", \"aa\", \"aa\", \"aa\", \"aa\", \"aa\", " ++
            "\"aa\", \"aa\", \"aa\", \"aa\", \"aa\", \"aa\", \"aa\", \"aa\"",
        "\n        \\\\dry\n    ",
        "",
    };
    const spoken = [_][]const u8{ "glad", "glad", "@\"so \\\"so\\\"\"" };
    const told = [_][]const u8{ "glad", "glad", "so \"so\"" };
    for (tones, spoken, told) |list, tone, name| {
        var cast: [256]u8 = undefined;
        var line: [256]u8 = undefined;
        var expected: [256]u8 = undefined;
        try expect_mended(&.{
            .{ .path = "story.krt", .bytes = try std.fmt.bufPrint(&line, "area pier\n" ++
                "    cue look\n        kit: ({s}) | A.\n    end cue\nend area\n" ++
                "character kit\n    | Kit\nend character\n", .{tone}) },
            .{ .path = "cast.ziggy", .bytes = try std.fmt.bufPrint(
                &cast,
                "{{ \"kit\": .{{ .tones = [{s}] }} }}\n",
                .{list},
            ) },
            .{ .path = "cast.ziggy-schema", .bytes = story_templates.cast.schema },
        }, try std.fmt.bufPrint(&expected, "story.krt:3:15: the cast lists no tone '{s}' for " ++
            "'kit'\n", .{name}));
    }
}
