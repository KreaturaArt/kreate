//! The preview of a story in another language (story_preview.zig, spec §10.3.4).

const std = @import("std");
const testing = std.testing;
const data_printers = @import("data_printers.zig");
const language_packs = @import("language_packs.zig");
const line_testing = @import("line_testing.zig");
const pack_testing = @import("pack_testing.zig");
const story_files = @import("story_files.zig");
const story_preview = @import("story_preview.zig");
const story_templates = @import("story_templates.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Pair = pack_testing.Pair;

const files = [_]Entry{
    .{ .path = "story.krt", .bytes =
    \\var card = .moth
    \\area pier
    \\    cue look
    \\        // The first line.
    \\        | Ä gull.   
    \\            # voice: low
    \\        | One {card.name}.
    \\        do ? Leave
    \\    end cue
    \\end area
    \\
    },
    .{ .path = "cards.ziggy-schema", .bytes =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: plural
    \\    many: []bytes,
    \\    /// kreate: text
    \\    story: ?bytes,
    \\}
    \\
    },
    .{ .path = "cards.ziggy", .bytes =
    \\{
    \\    "hare": .{ .name = "Häre", .many = ["hare", "hares"], .story = null },
    \\    "moth": .{
    \\        .name = "Moth",
    \\        .many = [
    \\            "moth",
    \\            "moths",
    \\        ], .story =
    \\            \\It flies.
    \\            \\It burns.
    \\        ,
    \\    },
    \\}
    \\
    },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"de_AT\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
};

const german = [_]Pair{
    .{ "Ä gull.", &.{"Eine Möwe."} },
    .{ "One {card.name}.", &.{"Ein {card.name}."} },
    .{ "Moth", &.{"\"Motte\""} },
    .{ "moth", &.{ "Motte", "Motten" } },
    .{ "It flies.\nIt burns.", &.{"Sie fliegt.\nSie brennt.\nSie fällt."} },
};

const Fixture = struct {
    arena: Allocator,
    packs: pack_testing.Fixture,

    fn init(arena: Allocator) !Fixture {
        return .{ .arena = arena, .packs = try .init_files(arena, &files) };
    }

    /// The previews of the story's files in language `place`, one after the other.
    fn preview(fixture: *Fixture, place: u32) ![]const u8 {
        const arena = fixture.arena;
        const packs = &fixture.packs;
        const story: language_packs.Story = .{
            .files = packs.listed,
            .linked = packs.linked,
            .lock = line_testing.lock_of(packs.entries),
            .entries = packs.catalogs.items,
        };
        var builder: language_packs.Builder =
            try .init(testing.allocator, arena, &story, &packs.remarks);
        const shown = try builder.shown(place);
        const printers = try data_printers.collect(arena, builder.texts.units);
        var all: std.ArrayList(u8) = .empty;
        const entries = try arena.dupe(Entry, &files);
        for (packs.listed, 0..) |file, index| {
            const found = try story_preview.of_file(arena, &.{
                .files = packs.listed,
                .units = builder.texts.units,
                .lines = builder.texts.lines,
                .shown = shown,
                .printers = &printers,
                .code = packs.linked.languages[place].text(),
            }, @intCast(index)) orelse continue;
            try all.print(arena, "== {s}\n{s}", .{ file.path, found });
            for (entries) |*entry| {
                if (std.mem.eql(u8, entry.path, file.path)) entry.bytes = found;
            }
        }
        // German has as many forms as English, so what is written links as the story does.
        _ = try line_testing.link(arena, entries);
        return all.items;
    }
};

test "§10.3.4: a preview has each text in its place, and what it is of above it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture: Fixture = try .init(arena_state.allocator());
    try fixture.packs.translate("de", &german);
    try testing.expectEqualStrings(
        \\== cards.ziggy
        \\// Written by `kreate preview de`, which writes it anew: change nothing here.
        \\{
        \\    // J24XY, not translated
        \\    // printed by story.krt:7
        \\    // 3F41G, not translated
        \\    "hare": .{ .name = "Häre", .many = ["hare", "hares"], .story = null },
        \\    "moth": .{
        \\        // C90SB: Moth
        \\        // printed by story.krt:7
        \\        .name = "\"Motte\"",
        \\        // DB5H1: moth / moths
        \\        .many = ["Motte", "Motten"], .story =
        \\            // G9T4C: It flies.
        \\            //   It burns.
        \\            \\Sie fliegt.
        \\            \\Sie brennt.
        \\            \\Sie fällt.
        \\        ,
        \\    },
        \\}
        \\== story.krt
        \\// Written by `kreate preview de`, which writes it anew: change nothing here.
        \\var card = .moth
        \\area pier
        \\    cue look
        \\        // The first line.
        \\        // 0Y9WV: Ä gull.
        \\        | Eine Möwe.   
        \\            # voice: low
        \\        // P68ZC: One {card.name}.
        \\        | Ein {card.name}.
        \\        // CETGN, not translated
        \\        do ? Leave
        \\    end cue
        \\end area
        \\
    , try fixture.preview(1));
    // A language in a region has its own texts, and those of its language.
    try fixture.packs.translate("de_AT", &.{
        .{ "Go away", &.{"Pfiat di"} },
        .{ "One {card.name}.", &.{"A {card.name}."} },
    });
    const austrian = try fixture.preview(2);
    for ([_][]const u8{
        "        // CETGN, changed since: Leave\n        do ? Pfiat di\n",
        "        // P68ZC: One {card.name}.\n        | A {card.name}.\n",
        "        // 0Y9WV, in de: Ä gull.\n        | Eine Möwe.   \n",
    }) |expected| try testing.expect(std.mem.indexOf(u8, austrian, expected) != null);
}
