//! The catalogs of a story (catalog.zig, spec §10.3, §10.4): the template with all it tells a
//! translator, and a language's catalog merged with a story that changed.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const languages = @import("core").languages;
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const line_testing = @import("line_testing.zig");
const po = @import("po.zig");
const po_read = @import("po_read.zig");
const printed_items = @import("printed_items.zig");
const story_files = @import("story_files.zig");
const translation_units = @import("translation_units.zig");
const unit_lines = @import("unit_lines.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Line = line_lock.Line;

/// A story's texts with their lines, after a run of `kreate lines`.
const Texts = struct {
    units: translation_units.Units,
    lock: line_lock.Lock,
    lines: []const *const Line,

    fn of(
        arena: Allocator,
        entries: []const Entry,
        before: []const line_lock.Lock,
        minor: []const line_lock.Id,
    ) !Texts {
        var texts: Texts = undefined;
        texts.units = try line_testing.units_of(arena, entries);
        const result = try line_match.match(arena, &texts.units, .{
            .versions = before,
            .minor = minor,
        });
        texts.lock = result.lock;
        const found = try unit_lines.of(arena, texts.units.list, &result.lock);
        const lines = try arena.alloc(*const Line, found.len);
        for (lines, found, result.unit_ids) |*line, maybe_line, id| {
            line.* = maybe_line.?;
            try testing.expectEqualStrings(id.text(), line.*.id.text());
        }
        texts.lines = lines;
        return texts;
    }

    fn all(texts: *const Texts, arena: Allocator) !catalog.Texts {
        const printed = try printed_items.collect(arena, &texts.units);
        return .{ .units = &texts.units, .lines = texts.lines, .items = printed.items };
    }

    fn template(texts: *const Texts, arena: Allocator) ![]const po.Entry {
        return catalog.template(arena, &try texts.all(arena));
    }
};

fn text_of(arena: Allocator, entries: []const po.Entry) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    try po.write(entries, &text.writer);
    // What was written is read, and written the same again.
    var diagnostic: kreate_data.Diagnostic = .{};
    const again = try po_read.read(arena, "l10n/x.po", text.written(), &diagnostic);
    var second: std.Io.Writer.Allocating = .init(arena);
    try po.write(again, &second.writer);
    try testing.expectEqualStrings(text.written(), second.written());
    return text.written();
}

const fair = [_]Entry{
    .{ .path = "story.krt", .bytes =
    \\extern routine wave(times: int)
    \\/// The game waves.
    \\    | A wave.
    \\end routine
    \\
    \\character wren
    \\    | Wren
    \\    /// She sells spices,
    \\    /// and knows it.
    \\end character
    \\
    \\character crow
    \\    |
    \\end character
    \\
    \\var coins = 3
    \\function purse(n) = | {n} {@plural(n): coin / coins}
    \\
    \\area pier
    \\cue ferry again
    \\    /// At dusk.
    \\    needs coins > 0
    \\    /// She shouts.
    \\    wren: (sharp) | {coins} {@plural(coins): coin / coins}, "then".
    \\    # length_max: 24
    \\    crow: | Kraa.
    \\    @cycle: | {@cycle: A / The} gull.
    \\    else: | Rain.
    \\    if coins == 1: | One left.
    \\    else: | {purse(coins)} left.
    \\    ask
    \\        do pay ? Pay
    \\            wants coins > 2
    \\            else: | You can't.
    \\            | You pay.
    \\    end ask
    \\end cue
    \\end area
    \\
    },
    .{ .path = "wares.ziggy-schema", .bytes =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: text 40
    \\    /// On the sign.
    \\    sign: bytes,
    \\    /// kreate: plural
    \\    hare: []bytes,
    \\}
    \\
    },
    .{ .path = "wares.ziggy", .bytes =
    \\.sign = "Spice:\n\"hot\"",
    \\.hare = ["hare", "hares"],
    \\
    },
};

test "story.pot: a text of each kind, and what a translator is told of it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const texts: Texts = try .of(arena, &fair, &.{}, &.{});
    try testing.expectEqualStrings(
        \\#. The story's texts, written by `kreate lines`: never edit them.
        \\msgid ""
        \\msgstr ""
        \\"Language: \n"
        \\"MIME-Version: 1.0\n"
        \\"Content-Type: text/plain; charset=UTF-8\n"
        \\"Content-Transfer-Encoding: 8bit\n"
        \\"X-Source-Language: en\n"
        \\
        \\#. pier › ferry · text 1 of 6
        \\#. the cue plays again and again
        \\#. spoken by Wren (sharp)
        \\#. note on Wren: She sells spices,
        \\#.   and knows it.
        \\#. shows if coins > 0
        \\#. at most 24 characters
        \\#. note on the cue: At dusk.
        \\#. one text for each form of @plural(coins)
        \\#. fingerprint: 318fdb6a
        \\#: story.krt
        \\msgctxt "K1FN7"
        \\msgid "{coins} coin, \"then\"."
        \\msgid_plural "{coins} coins, \"then\"."
        \\msgstr[0] ""
        \\msgstr[1] ""
        \\
        \\#. pier › ferry · text 2 of 6
        \\#. the cue plays again and again
        \\#. spoken by crow
        \\#. shows if coins > 0
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "B93SS"
        \\msgid "Kraa."
        \\msgstr ""
        \\
        \\#. pier › ferry · text 3 of 6
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. one of several, in turn (@cycle)
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "7XCPJ"
        \\msgid "{@cycle: A / The} gull."
        \\msgstr ""
        \\
        \\#. pier › ferry · text 4 of 6
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. one of several, in turn (@cycle)
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "1KG93"
        \\msgid "Rain."
        \\msgstr ""
        \\
        \\#. pier › ferry · text 5 of 6
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows if coins == 1
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "8CNZD"
        \\msgid "One left."
        \\msgstr ""
        \\
        \\#. pier › ferry · text 6 of 6
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows unless coins == 1
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "Y4NPC"
        \\msgid "{purse(coins)} left."
        \\msgstr ""
        \\
        \\#. pier › pay · title 1 of 3
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "2NA3Y"
        \\msgid "Pay"
        \\msgstr ""
        \\
        \\#. pier › pay · text 2 of 3
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows when the option is refused, as it wants coins > 2
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "ZEZ70"
        \\msgid "You can't."
        \\msgstr ""
        \\
        \\#. pier › pay · text 3 of 3
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows if coins > 2
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "SHD5R"
        \\msgid "You pay."
        \\msgstr ""
        \\
        \\#. purse · text 1 of 1
        \\#. one text for each form of @plural(n)
        \\#. fingerprint: b51ed163
        \\#: story.krt
        \\msgctxt "KGFS1"
        \\msgid "{n} coin"
        \\msgid_plural "{n} coins"
        \\msgstr[0] ""
        \\msgstr[1] ""
        \\
        \\#. wares · data 1 of 2 · sign
        \\#. at most 40 characters
        \\#. note: On the sign.
        \\#: wares.ziggy
        \\msgctxt "ZQ1A0"
        \\msgid ""
        \\"Spice:\n"
        \\"\"hot\""
        \\msgstr ""
        \\
        \\#. wares · plural 2 of 2 · hare
        \\#. fingerprint: 490bce90
        \\#: wares.ziggy
        \\msgctxt "GDS7F"
        \\msgid "hare"
        \\msgid_plural "hares"
        \\msgstr[0] ""
        \\msgstr[1] ""
        \\
        \\#. wave · text 1 of 1
        \\#. note on the routine: The game waves.
        \\#: story.krt
        \\msgctxt "G6GWT"
        \\msgid "A wave."
        \\msgstr ""
        \\
        \\#. wren · name 1 of 1
        \\#. note: She sells spices,
        \\#.   and knows it.
        \\#: story.krt
        \\msgctxt "2M6T6"
        \\msgid "Wren"
        \\msgstr ""
        \\
    , try text_of(arena, try texts.template(arena)));
}

/// `fair`, its first file's text with each of `changes` in the place of the text before it.
fn changed(arena: Allocator, changes: []const [2][]const u8) ![]const Entry {
    const entries = try arena.dupe(Entry, &fair);
    for (changes) |change| {
        const text = entries[0].bytes;
        const start = std.mem.indexOf(u8, text, change[0]) orelse return error.TestUnexpectedResult;
        assert(std.mem.count(u8, text, change[0]) == 1);
        entries[0].bytes = try std.mem.concat(arena, u8, &.{
            text[0..start], change[1], text[start + change[0].len ..],
        });
    }
    return entries;
}

/// The header and the entries of `contexts`, without what they say of the text.
fn shortened(
    arena: Allocator,
    entries: []const po.Entry,
    contexts: []const []const u8,
) ![]const po.Entry {
    var kept: std.ArrayList(po.Entry) = .empty;
    try kept.append(arena, entries[0]);
    for (entries[1..]) |entry| {
        const is_kept = for (contexts) |context| {
            if (std.mem.eql(u8, context, entry.source.context.?)) break true;
        } else false;
        if (!is_kept) continue;
        var short = entry;
        short.extracted = &.{};
        short.references = &.{};
        try kept.append(arena, short);
    }
    try testing.expectEqual(contexts.len + 1, kept.items.len);
    return kept.items;
}

const czech: catalog.Target = .{ .code = "cs", .language = languages.Language.find("cs") catch
    unreachable };

/// What an import would have written while the story was `fair`.
const before_text =
    \\# The fair, in Czech.
    \\msgid ""
    \\msgstr ""
    \\"Language: xx\n"
    \\"Last-Translator: a translator\n"
    \\
    \\#. fingerprint: 318fdb6a
    \\msgctxt "K1FN7"
    \\msgid "{coins} coin, \"then\"."
    \\msgid_plural "{coins} coins, \"then\"."
    \\msgstr[0] "{coins} mince"
    \\msgstr[1] "{coins} mince"
    \\msgstr[2] "{coins} mince"
    \\msgstr[3] "{coins} mincí"
    \\
    \\# Hoarse.
    \\msgctxt "B93SS"
    \\msgid "Kraa."
    \\msgstr "Krá."
    \\
    \\msgctxt "8CNZD"
    \\msgid "One left."
    \\msgstr "Jedna."
    \\
    \\msgctxt "2NA3Y"
    \\msgid "Pay"
    \\msgstr ""
    \\
    \\#. fingerprint: b51ed163
    \\msgctxt "KGFS1"
    \\msgid "{n} coin"
    \\msgid_plural "{n} coins"
    \\msgstr[0] "{n} mince"
    \\msgstr[1] "{n} mince"
    \\msgstr[2] "{n} mince"
    \\msgstr[3] "{n} mincí"
    \\
    \\msgctxt "G6GWT"
    \\msgid "A wave."
    \\msgstr "Vlna."
    \\
;

fn merged(
    arena: Allocator,
    texts: *const Texts,
    before: []const u8,
) !catalog.Catalog {
    var diagnostic: kreate_data.Diagnostic = .{};
    const read = try po_read.read(arena, "l10n/cs.po", before, &diagnostic);
    return catalog.merge(arena, &try texts.all(arena), &czech, read);
}

test "an export of the story it was translated from: what isn't translated is empty" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const texts: Texts = try .of(arena, &fair, &.{}, &.{});
    const result = try merged(arena, &texts, before_text);
    try testing.expectEqual(catalog.Counts{ .texts = 14, .empty = 9, .fuzzy = 0 }, result.counts);
    const kept = try shortened(arena, result.entries, &.{ "K1FN7", "B93SS", "2NA3Y", "GDS7F" });
    try testing.expectEqualStrings(
        \\# The fair, in Czech.
        \\#. msgstr[0] is the form of CLDR's 'one'
        \\#. msgstr[1] is the form of CLDR's 'few'
        \\#. msgstr[2] is the form of CLDR's 'many'
        \\#. msgstr[3] is the form of CLDR's 'other'
        \\msgid ""
        \\msgstr ""
        \\"Language: cs\n"
        \\"MIME-Version: 1.0\n"
        \\"Content-Type: text/plain; charset=UTF-8\n"
        \\"Content-Transfer-Encoding: 8bit\n"
        \\"Plural-Forms: nplurals=4; plural=(n == 1) ? 0 : ((n >= 2 && n <= 4)) ? 1 : 3;\n"
        \\"X-Source-Language: en\n"
        \\"Last-Translator: a translator\n"
        \\
        \\msgctxt "K1FN7"
        \\msgid "{coins} coin, \"then\"."
        \\msgid_plural "{coins} coins, \"then\"."
        \\msgstr[0] "{coins} mince"
        \\msgstr[1] "{coins} mince"
        \\msgstr[2] "{coins} mince"
        \\msgstr[3] "{coins} mincí"
        \\
        \\# Hoarse.
        \\msgctxt "B93SS"
        \\msgid "Kraa."
        \\msgstr "Krá."
        \\
        \\msgctxt "2NA3Y"
        \\msgid "Pay"
        \\msgstr ""
        \\
        \\msgctxt "GDS7F"
        \\msgid "hare"
        \\msgid_plural "hares"
        \\msgstr[0] ""
        \\msgstr[1] ""
        \\msgstr[2] ""
        \\msgstr[3] ""
        \\
    , try text_of(arena, kept));
}

test "an export of a story that changed: new, changed, minor and retired lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const first: Texts = try .of(arena, &fair, &.{}, &.{});
    const entries = try changed(arena, &.{
        .{ "}, \"then\".", "}." },
        .{ "Kraa.", "Kraa!" },
        .{ "    if coins == 1: | One left.\n    else: |", "    |" },
        .{ "| {n} {@plural(n): coin / coins}", "| {n} pence" },
        .{ "A wave.", "A {@plural(times): wave / big wave}." },
        .{ "            | You pay.\n", "            | You pay.\n            | It rings.\n" },
    });
    const minor = [_]line_lock.Id{line_lock.Id.of("B93SS").?};
    const texts: Texts = try .of(arena, entries, &.{first.lock}, &minor);
    const result = try merged(arena, &texts, before_text);
    try testing.expectEqualStrings(
        \\# The fair, in Czech.
        \\#. msgstr[0] is the form of CLDR's 'one'
        \\#. msgstr[1] is the form of CLDR's 'few'
        \\#. msgstr[2] is the form of CLDR's 'many'
        \\#. msgstr[3] is the form of CLDR's 'other'
        \\msgid ""
        \\msgstr ""
        \\"Language: cs\n"
        \\"MIME-Version: 1.0\n"
        \\"Content-Type: text/plain; charset=UTF-8\n"
        \\"Content-Transfer-Encoding: 8bit\n"
        \\"Plural-Forms: nplurals=4; plural=(n == 1) ? 0 : ((n >= 2 && n <= 4)) ? 1 : 3;\n"
        \\"X-Source-Language: en\n"
        \\"Last-Translator: a translator\n"
        \\
        \\#. pier › ferry · text 1 of 5
        \\#. the cue plays again and again
        \\#. spoken by Wren (sharp)
        \\#. note on Wren: She sells spices,
        \\#.   and knows it.
        \\#. shows if coins > 0
        \\#. at most 24 characters
        \\#. note on the cue: At dusk.
        \\#. one text for each form of @plural(coins)
        \\#. fingerprint: b932d4a7
        \\#: story.krt
        \\#, fuzzy
        \\#| msgid "{coins} coin, \"then\"."
        \\#| msgid_plural "{coins} coins, \"then\"."
        \\msgctxt "K1FN7"
        \\msgid "{coins} coin."
        \\msgid_plural "{coins} coins."
        \\msgstr[0] "{coins} mince"
        \\msgstr[1] "{coins} mince"
        \\msgstr[2] "{coins} mince"
        \\msgstr[3] "{coins} mincí"
        \\
        \\# Hoarse.
        \\#. pier › ferry · text 2 of 5
        \\#. the cue plays again and again
        \\#. spoken by crow
        \\#. shows if coins > 0
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "B93SS"
        \\msgid "Kraa!"
        \\msgstr "Krá."
        \\
        \\#. pier › ferry · text 3 of 5
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. one of several, in turn (@cycle)
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "7XCPJ"
        \\msgid "{@cycle: A / The} gull."
        \\msgstr ""
        \\
        \\#. pier › ferry · text 4 of 5
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. one of several, in turn (@cycle)
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "1KG93"
        \\msgid "Rain."
        \\msgstr ""
        \\
        \\#. pier › ferry · text 5 of 5
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "Y4NPC"
        \\msgid "{purse(coins)} left."
        \\msgstr ""
        \\
        \\#. pier › pay · title 1 of 4
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "2NA3Y"
        \\msgid "Pay"
        \\msgstr ""
        \\
        \\#. pier › pay · text 2 of 4
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows when the option is refused, as it wants coins > 2
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "ZEZ70"
        \\msgid "You can't."
        \\msgstr ""
        \\
        \\#. pier › pay · text 3 of 4
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows if coins > 2
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "SHD5R"
        \\msgid "You pay."
        \\msgstr ""
        \\
        \\#. pier › pay · text 4 of 4
        \\#. the cue plays again and again
        \\#. shows if coins > 0
        \\#. shows if coins > 2
        \\#. note on the cue: At dusk.
        \\#: story.krt
        \\msgctxt "8ZB1A"
        \\msgid "It rings."
        \\msgstr ""
        \\
        \\#. purse · text 1 of 1
        \\#: story.krt
        \\#, fuzzy
        \\#| msgid "{n} coin"
        \\#| msgid_plural "{n} coins"
        \\msgctxt "KGFS1"
        \\msgid "{n} pence"
        \\msgstr "{n} mincí"
        \\
        \\#. wares · data 1 of 2 · sign
        \\#. at most 40 characters
        \\#. note: On the sign.
        \\#: wares.ziggy
        \\msgctxt "ZQ1A0"
        \\msgid ""
        \\"Spice:\n"
        \\"\"hot\""
        \\msgstr ""
        \\
        \\#. wares · plural 2 of 2 · hare
        \\#. fingerprint: 490bce90
        \\#: wares.ziggy
        \\msgctxt "GDS7F"
        \\msgid "hare"
        \\msgid_plural "hares"
        \\msgstr[0] ""
        \\msgstr[1] ""
        \\msgstr[2] ""
        \\msgstr[3] ""
        \\
        \\#. wave · text 1 of 1
        \\#. note on the routine: The game waves.
        \\#. one text for each form of @plural(times)
        \\#. fingerprint: 1f1a3527
        \\#: story.krt
        \\#, fuzzy
        \\#| msgid "A wave."
        \\msgctxt "G6GWT"
        \\msgid "A wave."
        \\msgid_plural "A big wave."
        \\msgstr[0] "Vlna."
        \\msgstr[1] "Vlna."
        \\msgstr[2] "Vlna."
        \\msgstr[3] "Vlna."
        \\
        \\#. wren · name 1 of 1
        \\#. note: She sells spices,
        \\#.   and knows it.
        \\#: story.krt
        \\msgctxt "2M6T6"
        \\msgid "Wren"
        \\msgstr ""
        \\
    , try text_of(arena, result.entries));
}

test "§10.1.5: the items a line prints are texts too, but not those no line prints" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\enum Tide: .low, .high
        \\enum Mood: .calm
        \\function name = .low
        \\area pier
        \\    cue look
        \\        | The tide was {name}.
        \\        | {.Tide}
        \\    end cue
        \\end area
        \\
    ;
    const texts: Texts = try .of(arena, &.{.{ .path = "story.krt", .bytes = text }}, &.{}, &.{});
    const result = try merged(arena, &texts,
        \\msgctxt "item.Tide.low"
        \\msgid "low"
        \\msgstr "odliv"
        \\
        \\msgctxt "item.Tide.ebbing"
        \\msgid "ebbing"
        \\msgstr "odchází"
        \\
    );
    try testing.expectEqual(catalog.Counts{ .texts = 4, .empty = 3, .fuzzy = 0 }, result.counts);
    try testing.expectEqualStrings(
        \\#. pier › look · text 1 of 2
        \\#. the cue plays once a visit
        \\#: story.krt
        \\msgctxt "MGS4D"
        \\msgid "The tide was {name}."
        \\msgstr ""
        \\
        \\#. pier › look · text 2 of 2
        \\#. the cue plays once a visit
        \\#: story.krt
        \\msgctxt "52JKQ"
        \\msgid "{.Tide}"
        \\msgstr ""
        \\
        \\#. an item of Tide, as it prints in a text
        \\#. printed by MGS4D, 52JKQ
        \\#: story.krt
        \\msgctxt "item.Tide.high"
        \\msgid "high"
        \\msgstr ""
        \\
        \\#. an item of Tide, as it prints in a text
        \\#. printed by MGS4D, 52JKQ
        \\#: story.krt
        \\msgctxt "item.Tide.low"
        \\msgid "low"
        \\msgstr "odliv"
        \\
    , try text_of(arena, result.entries[1..]));
}
