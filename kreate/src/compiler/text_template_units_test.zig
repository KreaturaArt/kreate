//! Text templates in a translator's hands (spec §10.1.10, §10.4): the units of a story with
//! some, their line IDs, and what a catalog of each format says of them.

const std = @import("std");
const testing = std.testing;
const catalog = @import("catalog.zig");
const catalog_csv = @import("catalog_csv.zig");
const catalog_xliff = @import("catalog_xliff.zig");
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const line_testing = @import("line_testing.zig");
const po = @import("po.zig");
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");
const translation_units = @import("translation_units.zig");
const unit_lines = @import("unit_lines.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Units = translation_units.Units;

const card =
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: template CardText 60
    \\    /// What the card does,
    \\    /// in its box.
    \\    rules: ?bytes,
    \\    struct CardText {
    \\        /// The damage the card deals now,
    \\        /// with its upgrades.
    \\        damage: int,
    \\        burns: bool,
    \\        weight: ?float,
    \\        /// Who plays it.
    \\        player: ?bytes,
    \\        /// kreate: item CardKind
    \\        /// The card it brings.
    \\        summons: any,
    \\    }
    \\}
    \\
;

const cards = [_]Entry{
    .{ .path = "cards.ziggy", .bytes =
    \\{
    \\    "owl": .{ .name = "Owl", .rules = "Deal {damage} {@plural(damage): hit / hits}.\nRest." },
    \\    "moth": .{ .name = "Moth", .rules = "Bring {summons.name}." },
    \\    "hare": .{ .name = "Hare", .rules = "" },
    \\    "toad": .{ .name = "Toad", .rules = null },
    \\}
    \\
    },
    .{ .path = "cards.ziggy-schema", .bytes = "/// kreate: enum CardKind\n$ = {:}Card\n" ++ card },
    .{ .path = "story.krt", .bytes = "" },
};

test "§10.1.10: a template is a unit with its struct's slots, an empty one is none" {
    try testing.expectEqualStrings(
        \\cards.hare · data 1 of 1 · b139902c · name at cards.ziggy:4:24
        \\    Hare
        \\cards.moth · data 1 of 2 · 6e9a9c80 · name at cards.ziggy:3:24
        \\    Moth
        \\cards.moth · template 2 of 2 · a95b02a7 · rules at cards.ziggy:3:41
        \\    Bring {summons.name}.
        \\    note What the card does,
        \\    note in its box.
        \\    slot damage: int
        \\    slot's note The damage the card deals now,
        \\    slot's note with its upgrades.
        \\    slot burns: bool
        \\    slot weight: ?float
        \\    slot player: ?bytes
        \\    slot's note Who plays it.
        \\    slot summons: item of CardKind
        \\    slot's note The card it brings.
        \\    at most 60
        \\cards.owl · data 1 of 2 · 0883d3df · name at cards.ziggy:2:23
        \\    Owl
        \\cards.owl · template 2 of 2 · 228e6717 · rules at cards.ziggy:2:39
        \\    Deal {damage} {@plural(damage): hit / hits}.
        \\    Rest.
        \\    note What the card does,
        \\    note in its box.
        \\    slot damage: int
        \\    slot's note The damage the card deals now,
        \\    slot's note with its upgrades.
        \\    slot burns: bool
        \\    slot weight: ?float
        \\    slot player: ?bytes
        \\    slot's note Who plays it.
        \\    slot summons: item of CardKind
        \\    slot's note The card it brings.
        \\    at most 60
        \\cards.toad · data 1 of 1 · 4a97dc95 · name at cards.ziggy:5:24
        \\    Toad
        \\
    , try story_testing.units_text(&cards));
}

const Catalog = struct {
    entries: []const po.Entry,
    target: catalog.Target,

    fn of(arena: Allocator) !Catalog {
        const units = try arena.create(Units);
        units.* = try line_testing.units_of(arena, &cards);
        const result = try line_match.match(arena, units, .{ .versions = &.{} });
        const found = try unit_lines.of(arena, units.list, &result.lock);
        const lines = try arena.alloc(*const line_lock.Line, found.len);
        for (lines, found) |*line, maybe_line| line.* = maybe_line.?;
        const target: catalog.Target = .{ .code = "de", .language = try .find("de") };
        const texts: catalog.Texts = .{ .units = units, .lines = lines, .items = &.{} };
        const merged = try catalog.merge(arena, &texts, &target, &.{});
        return .{ .entries = merged.entries, .target = target };
    }
};

test "a catalog tells a template's slots" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const found: Catalog = try .of(arena);
    var text: std.Io.Writer.Allocating = .init(arena);
    try po.write(found.entries[1..], &text.writer);
    try testing.expectEqualStrings(
        \\#. cards › hare · data 1 of 1 · name
        \\#: cards.ziggy
        \\msgctxt "CC4AH"
        \\msgid "Hare"
        \\msgstr ""
        \\
        \\#. cards › moth · data 1 of 2 · name
        \\#: cards.ziggy
        \\msgctxt "C90SB"
        \\msgid "Moth"
        \\msgstr ""
        \\
        \\#. cards › moth · template 2 of 2 · rules
        \\#. at most 60 characters
        \\#. note: What the card does,
        \\#.   in its box.
        \\#. slot damage (int): The damage the card deals now,
        \\#.   with its upgrades.
        \\#. slot burns (bool)
        \\#. slot weight (?float)
        \\#. slot player (?bytes): Who plays it.
        \\#. slot summons (item of CardKind): The card it brings.
        \\#: cards.ziggy
        \\msgctxt "NZP5B"
        \\msgid "Bring {summons.name}."
        \\msgstr ""
        \\
        \\#. cards › owl · data 1 of 2 · name
        \\#: cards.ziggy
        \\msgctxt "4BJKG"
        \\msgid "Owl"
        \\msgstr ""
        \\
        \\#. cards › owl · template 2 of 2 · rules
        \\#. at most 60 characters
        \\#. note: What the card does,
        \\#.   in its box.
        \\#. slot damage (int): The damage the card deals now,
        \\#.   with its upgrades.
        \\#. slot burns (bool)
        \\#. slot weight (?float)
        \\#. slot player (?bytes): Who plays it.
        \\#. slot summons (item of CardKind): The card it brings.
        \\#. one text for each form of @plural(damage)
        \\#. fingerprint: 228e6717
        \\#: cards.ziggy
        \\msgctxt "C2ZHE"
        \\msgid ""
        \\"Deal {damage} hit.\n"
        \\"Rest."
        \\msgid_plural ""
        \\"Deal {damage} hits.\n"
        \\"Rest."
        \\msgstr[0] ""
        \\msgstr[1] ""
        \\
        \\#. cards › toad · data 1 of 1 · name
        \\#: cards.ziggy
        \\msgctxt "TKAYD"
        \\msgid "Toad"
        \\msgstr ""
        \\
    , text.written());
}

test "a sheet has a template's slots in its column 'about'" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const found: Catalog = try .of(arena);
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_csv.write(arena, found.entries, "en", &found.target, &text.writer);
    const line = "\nslot damage (int): The damage the card deals now,\n  with its upgrades.\n";
    try testing.expectEqual(2, std.mem.count(u8, text.written(), line));
    const forms = " other {Deal # hits.\nRest.}}";
    try testing.expectEqual(1, std.mem.count(u8, text.written(), forms));
}

test "an XLIFF file has a template's slots as codes, and its limit only in words" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const found: Catalog = try .of(arena);
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_xliff.write(arena, found.entries, "en", &found.target, &text.writer);
    const start = std.mem.indexOf(u8, text.written(), "    <unit id=\"NZP5B\"").?;
    const end = std.mem.indexOfPos(u8, text.written(), start, "    </unit>").?;
    try testing.expectEqualStrings(
        \\    <unit id="NZP5B">
        \\      <notes>
        \\        <note category="about">cards › moth · template 2 of 2 · rules
        \\at most 60 characters
        \\note: What the card does,
        \\  in its box.
        \\slot damage (int): The damage the card deals now,
        \\  with its upgrades.
        \\slot burns (bool)
        \\slot weight (?float)
        \\slot player (?bytes): Who plays it.
        \\slot summons (item of CardKind): The card it brings.</note>
        \\        <note category="file">cards.ziggy</note>
        \\      </notes>
        \\      <originalData>
        \\        <data id="d1">{summons.name}</data>
        \\      </originalData>
        \\      <segment state="initial">
        \\        <source>Bring <ph id="1" dataRef="d1" disp="{summons.name}"/>.</source>
        \\      </segment>
        \\
    , text.written()[start..end]);
}

/// The ID of the unit of `entries` whose text starts with `start`, after the run `before`.
fn id_after(
    arena: Allocator,
    entries: []const Entry,
    lock: *line_lock.Lock,
    start: []const u8,
) !line_lock.Id {
    const units = try line_testing.units_of(arena, entries);
    const result = try line_match.match(arena, &units, .{ .versions = &.{lock.*} });
    lock.* = result.lock;
    for (units.list, result.unit_ids) |*unit, id| {
        if (unit.kind == .template and std.mem.startsWith(u8, unit.forms[0], start)) return id;
    }
    return error.TestUnexpectedResult;
}

test "§10.2: a template's ID stays through an edit in place and a move to another file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const plain = "$ = {:}Card\n" ++ card;
    const kinds = [_]Entry{
        .{ .path = "kinds.ziggy", .bytes = "{ \"owl\": 1 }\n" },
        .{ .path = "kinds.ziggy-schema", .bytes = "/// kreate: enum CardKind\n$ = {:}int\n" },
    };
    const moth = "\"moth\": .{ .name = \"Moth\", .rules = \"Fly.\" }, ";
    const before = "\"owl\": .{ .name = \"Owl\", .rules = \"Deal {damage}.\" }, ";
    const after = "\"owl\": .{ .name = \"Owl\", .rules = \"Deal {damage} now.\" }, ";
    const birds: Entry = .{ .path = "birds.ziggy-schema", .bytes = plain };
    const beasts: Entry = .{ .path = "beasts.ziggy-schema", .bytes = plain };
    var lock: line_lock.Lock = .{};
    var ids: [3]line_lock.Id = undefined;
    for (&ids, [_][2][]const u8{
        .{ "{ " ++ moth ++ before ++ "}", "{}" },
        .{ "{ " ++ moth ++ after ++ "}", "{}" },
        .{ "{ " ++ moth ++ "}", "{ " ++ after ++ "}" },
    }) |*id, files| {
        id.* = try id_after(arena, &.{
            beasts,
            .{ .path = "beasts.ziggy", .bytes = files[0] },
            birds,
            .{ .path = "birds.ziggy", .bytes = files[1] },
            kinds[0],
            kinds[1],
            .{ .path = "story.krt", .bytes = "" },
        }, &lock, "Deal");
    }
    try testing.expectEqualStrings(ids[0].text(), ids[1].text());
    try testing.expectEqualStrings(ids[0].text(), ids[2].text());
}
