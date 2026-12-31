//! What a translation of a text template may change, and what it keeps (translated_template.zig,
//! spec §10.1.10): each rule kept, and broken; and an import of some.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const kreate_data = @import("kreate_data");
const catalog_import = @import("catalog_import.zig");
const catalog_testing = @import("catalog_testing.zig");
const grammar_catalog = @import("grammar_catalog.zig");
const grammar_units = @import("grammar_units.zig");
const language_overlays = @import("language_overlays.zig");
const line_testing = @import("line_testing.zig");
const story_files = @import("story_files.zig");
const story_templates = @import("story_templates.zig");
const translated_template = @import("translated_template.zig");
const translated_text = @import("translated_text.zig");
const translation_units = @import("translation_units.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Fixture = catalog_testing.Fixture;

const schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: plural
    \\    plural: []bytes,
    \\    /// kreate: text
    \\    gone: ?bytes,
    \\    /// kreate: template CardText 45
    \\    rules: bytes,
    \\    struct CardText {
    \\        damage: int,
    \\        draws: int,
    \\        burns: bool,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

fn cards(arena: Allocator, rules: []const u8) ![]const Entry {
    const owl = "{ \"owl\": .{ .name = \"Owl\", .plural = [\"owl\", \"owls\"], .rules =\n\\\\";
    const text = try std.mem.replaceOwned(u8, arena, rules, "\n", "\n\\\\");
    return arena.dupe(Entry, &.{
        .{ .path = "cards.ziggy", .bytes = try std.mem.concat(arena, u8, &.{
            owl, text, "\n} }\n",
        }) },
        .{ .path = "cards.ziggy-schema", .bytes = schema },
        .{ .path = "mood.krt", .bytes = "enum Mood: .loud, .soft\n" },
        .{ .path = "story.krt", .bytes = "" },
    });
}

const Case = struct {
    text: []const u8,
    target: []const u8 = "de",
    forms: []const []const u8,
    is_plural: bool = false,

    fn check(case: *const Case, arena: Allocator) !translated_template.Checked {
        const units = try line_testing.units_of(arena, try cards(arena, case.text));
        const unit = for (units.list) |*unit| {
            if (unit.kind == .template) break unit;
        } else return error.TestUnexpectedResult;
        try testing.expectEqualStrings(case.text, unit.forms[0]);
        const target: core.Language = try .find(case.target);
        const given: translated_text.Given = .{ .forms = case.forms, .is_plural = case.is_plural };
        const languages: translated_text.Languages = .{ .source = .english, .target = target };
        const linked = units.linked;
        return translated_template.check(arena, linked, languages, unit, &given, &.empty, &.{});
    }
};

/// The template a translation makes, and the values it drops, each after a `-`.
fn expect_text(case: Case, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var said: std.Io.Writer.Allocating = .init(arena);
    switch (try case.check(arena)) {
        .text => |found| {
            try said.writer.writeAll(found.text);
            for (found.dropped) |code| try said.writer.print(" -{s}", .{code});
        },
        .fault => |fault| try said.writer.print("refused: {s}", .{fault}),
    }
    try testing.expectEqualStrings(expected, said.written());
}

fn expect_same(text: []const u8, translation: []const u8) !void {
    try expect_text(.{ .text = text, .forms = &.{translation} }, translation);
}

fn expect_refused(text: []const u8, translation: []const u8, expected: []const u8) !void {
    try expect_text(.{ .text = text, .forms = &.{translation} }, expected);
}

test "§10.1.10: slots move, any may be used, and a dropped one is told" {
    const text = "Deal {damage} damage.\nBring {summons.name}.";
    try expect_same(text, "{summons.name} kommt, {damage} Schaden, {draws}.");
    try expect_same(text, "{damage}: {@plural_of(damage, summons.plural)}");
    try expect_same(text, "{damage} {summons.gone}\n\n{damage}");
    try expect_text(.{ .text = text, .forms = &.{"Nur {damage}."} },
        \\Nur {damage}. -summons.name
    );
}

test "§10.1.10: a number is never dropped" {
    const text = "Deal {damage} damage.\nBring {summons.name}.";
    try expect_refused(text, "Nur {draws}.", "refused: '{damage}' isn't in the translation, " ++
        "and a number can't be left out");
    try expect_refused("{draws}", "{@plural(draws): Eine / Viele}", "refused: '{draws}' " ++
        "isn't in the translation, and a number can't be left out");
    // One form or choice that prints it is enough.
    try expect_same("{draws}", "{@plural(draws): Eine / {draws}}");
    try expect_same("{draws}", "{if burns: Alle / {draws}}");
}

test "§10.1.10: an 'if' may be new, move or go, and marks stay" {
    try expect_same("Hit.", "{if burns: Brennt. / Trifft.}");
    try expect_same("{if burns: Burns.} Hit.", "Trifft.{if not burns: Nicht.}");
    try expect_same("{@em: Hit} {@style(.loud): now}", "{@style(.loud): Jetzt} {@em: treffen}");
    try expect_refused("{@em: Hit}.", "Treffer.", "refused: '{@em: …}' is missing");
    try expect_refused("Hit.", "{@em: Treffer}.", "refused: the text has no '{@em: …}'");
    try expect_refused(
        "{@style(.loud): Hit}",
        "{@style(.soft): Treffer}",
        "refused: '{@style(.loud): …}' is missing",
    );
}

test "§10.1.10: a form that no template holds, a slot its struct lacks and one over its LIMIT" {
    const text = "Deal {damage}.";
    try expect_refused(text, "{damage + 1}", "refused: a text template holds only '{slot}', " ++
        "'{slot.field}', and the forms 'if', '@plural', '@plural_of', '@field', " ++
        "'@em' and '@style'");
    try expect_refused(text, "{schaden}", "refused: 'schaden' is no slot of 'CardText'");
    try expect_refused(text, "{summons.power}", "refused: 'power' is not a field of 'Card'");
    try expect_refused(text, "{damage", "refused: inline logic isn't closed with '}' on its line");
    try expect_refused(text, "{: a}", "refused: empty inline logic: '{}' or '{:'");
    try expect_refused(text, "{damage}\t", "refused: a tab or another control character in a " ++
        "text template");
    try expect_refused(text, " \n ", "refused: only spaces");
    try expect_refused(text, &@as([1025]u8, @splat('a')), "refused: more than 1024 bytes");
    const longest = "{damage}äääääääääääääääääääääääääääääääääääääääää";
    try expect_same(text, longest);
    try expect_refused(text, longest ++ "ä", "refused: 46 code points at its longest, the " ++
        "limit is 45");
}

test "§10.1.10: a plural has the language's forms, each in its line" {
    const text = "Draw {draws} {@plural(draws): card / cards}.\nRest.";
    try expect_same(text, "Ziehe {draws} {@plural(draws): Karte / Karten}.");
    try expect_text(.{
        .text = text,
        .forms = &.{ "Ziehe {draws} Karte.\nRuhe.", "Ziehe {draws} Karten.\nRuhe." },
        .is_plural = true,
    },
        \\{@plural(draws): Ziehe {draws} Karte. / Ziehe {draws} Karten.}
        \\Ruhe.
    );
    try expect_text(.{
        .text = text,
        .forms = &.{ "Eine / keine.", "\\{{draws}" },
        .is_plural = true,
    }, "{@plural(draws): Eine \\/ keine. / \\{{draws}}");
    try expect_text(.{
        .text = text,
        .target = "ja",
        .forms = &.{"{draws}\nX"},
        .is_plural = true,
    }, "{draws}\nX");
    try expect_text(.{
        .text = text,
        .forms = &.{ "Eine.\nRuhe.", "Viele." },
        .is_plural = true,
    }, "refused: a line break in one form and not in another");
    try expect_text(.{
        .text = text,
        .target = "cs",
        .forms = &.{"{@plural(draws): a / b}"},
    }, "refused: '{@plural(draws): …}' has 2 forms, and the language has 4: " ++
        "one, few, many, other");
    try expect_text(.{
        .text = "Hit.",
        .forms = &.{ "Eine.", "Viele." },
        .is_plural = true,
    }, "refused: the story's text is no plural any more: export the catalog again");
}

test "an import of text templates: the good ones, the others told, and the items' own lengths" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = "Deal {damage} damage. Draw {draws} {@plural(draws): card / cards}.";
    var fixture: Fixture = undefined;
    try fixture.init_story(arena, try cards(arena, text), "de", null);
    const translations =
        \\msgctxt "1WD1V"
        \\msgid "Deal {damage} damage. Draw {draws} card."
        \\msgid_plural "Deal {damage} damage. Draw {draws} cards."
        \\msgstr[0] "Verursache {damage} Schaden. Ziehe {draws} Karte."
        \\msgstr[1] "Verursache {damage} Schaden. Ziehe {draws} Karten."
        \\
    ;
    const plural = try fixture.import("", translations);
    try testing.expectEqualStrings(
        "taken 1, same 0, older 0, fuzzy 0, gone 0\n",
        plural.said,
    );
    // An export with nothing changed is all there, and one form that breaks a rule is told.
    const again = try fixture.import(plural.text, try fixture.exported(plural.text));
    try testing.expectEqualStrings("taken 0, same 1, older 0, fuzzy 0, gone 0\n", again.said);
    const broken = try fixture.import("", try catalog_testing.changed(arena, translations, &.{
        .{ "{draws} Karten", "{ziehe} Karten" },
    }));
    try testing.expectEqualStrings(
        \\2: 1WD1V: 'ziehe' is no slot of 'CardText'
        \\taken 0, same 0, older 0, fuzzy 0, gone 0
        \\
    , broken.said);

    try fixture.init_story(arena, try cards(arena, "Bring {summons.name}."), "de", null);
    const owl = "Waldohreule vom alten Moor hinter dem Wald";
    const long = "msgctxt \"4BJKG\"\nmsgid \"Owl\"\nmsgstr \"" ++ owl ++ "\"\n";
    const id = fixture.texts.lines[2].id.text();
    const brings = try std.fmt.allocPrint(arena, "\nmsgctxt \"{s}\"\n" ++
        "msgid \"Bring {{summons.name}}.\"\nmsgstr \"Bringt {{summons.name}}.\"\n", .{id});
    const alone = try fixture.import("", brings);
    try testing.expectEqualStrings("taken 1, same 0, older 0, fuzzy 0, gone 0\n", alone.said);
    const told = try fixture.import("", try std.mem.concat(arena, u8, &.{ brings, "\n", long }));
    try testing.expectEqualStrings(
        \\3: JG3ST: 50 code points at its longest, the limit is 45
        \\taken 1, same 0, older 0, fuzzy 0, gone 0
        \\
    , told.said);
}

/// What an import of `given` says, for a language whose data `data` is, or that has `overlays`.
fn faults_of(
    fixture: *const Fixture,
    data: ?*const grammar_catalog.Data,
    overlays: []const language_overlays.Overlay,
    given: []const u8,
) ![]const u8 {
    const arena = fixture.arena;
    var story = fixture.story_of();
    story.data = data;
    story.overlays = overlays;
    const returned: catalog_import.Returned = .{ .entries = try fixture.entries_of(given) };
    const options: catalog_import.Options = .{ .is_own = data == null };
    const reading = try catalog_import.read(testing.allocator, arena, &story, &returned, options);
    var said: std.Io.Writer.Allocating = .init(arena);
    for (reading.faults) |*fault| {
        try said.writer.print("{s}: {s}\n", .{ fault.context, fault.message });
    }
    return said.written();
}

/// The data of German with `accusative` for the owl in its own table.
fn data_with(fixture: *const Fixture, accusative: []const u8) !grammar_catalog.Data {
    const arena = fixture.arena;
    const format = "{{ \"owl\": .{{ .accusative = \"{s}\" }} }}\n";
    const entries = try arena.dupe(Entry, &.{.{
        .path = forms_path,
        .bytes = try std.fmt.allocPrint(arena, format, .{accusative}),
    }});
    const language: language_overlays.Language = .{
        .linked = fixture.texts.units.linked,
        .code = "de",
        .entries = entries,
        .under = &.{},
    };
    var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
    const overlays = try language_overlays.read(testing.allocator, arena, &language, &faults);
    return .{ .language = language, .overlays = overlays };
}

const forms_path = "l10n/de/forms.ziggy";
const forms_files = [_]Entry{
    .{ .path = "forms.ziggy", .bytes = "{ \"owl\": .{ .accusative = \"the Owl\" } }\n" },
    .{
        .path = "forms.ziggy-schema",
        .bytes = "$ = {:}Forms\nstruct Forms { accusative: bytes }\n",
    },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
};

test "§3.6.11: a template's LIMIT counts the language's own grammar table, as an import has it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try cards(arena, "Bring {summons.name}.");
    var fixture: Fixture = undefined;
    const entries = try std.mem.concat(arena, Entry, &.{ story, &forms_files });
    try fixture.init_story(arena, entries, "de", null);
    const linked = fixture.texts.units.linked;
    fixture.texts.grammar = try grammar_units.collect(arena, linked, &.{forms_path});
    const brings = try std.fmt.allocPrint(arena, "msgctxt \"{s}\"\n" ++
        "msgid \"Bring {{summons.name}}.\"\n" ++
        "msgstr \"Bringt {{@field(forms, summons, \\\"accusative\\\")}} aus dem Moor.\"\n\n", .{
        fixture.texts.lines[2].id.text(),
    });
    const short = "die Eule";
    const long = "die uralte und weise Waldohreule";
    const too_long = "JG3ST: 53 code points at its longest, the limit is 45\n";
    // The word of the language's file, and one that comes back with the template and takes its
    // place.
    const cases = [_]struct { []const u8, ?[]const u8, []const u8 }{
        .{ short, null, "" },  .{ long, null, too_long },
        .{ short, short, "" }, .{ short, long, too_long },
        .{ long, short, "" },  .{ long, long, too_long },
    };
    for (cases) |case| {
        const own, const maybe_returned, const expected = case;
        const data = try data_with(&fixture, own);
        const returned = maybe_returned orelse {
            const said = try faults_of(&fixture, null, data.overlays, brings);
            try testing.expectEqualStrings(expected, said);
            try testing.expectEqualStrings(expected, try faults_of(&fixture, &data, &.{}, brings));
            continue;
        };
        const given = try std.fmt.allocPrint(arena, "{s}msgctxt \"data.forms.owl.accusative\"\n" ++
            "msgid \"the Owl\"\nmsgstr \"{s}\"\n", .{ brings, returned });
        try testing.expectEqualStrings(expected, try faults_of(&fixture, &data, &.{}, given));
    }
}

var fuzz_units: ?translation_units.Units = null;

/// Any translation is one, or is told why not; one of two forms becomes a template too.
fn check_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [1100]u8 = undefined;
    const text = input[0..smith.slice(&input)];
    if (!std.unicode.utf8ValidateSlice(text) or text.len == 0) return;
    if (fuzz_units == null) {
        const allocator = std.heap.page_allocator;
        const source = "{@em: Draw} {draws} {@plural(draws): card / cards}.\nRest.";
        fuzz_units = try line_testing.units_of(allocator, try cards(allocator, source));
    }
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const units = &fuzz_units.?;
    const unit = &units.list[2];
    const languages: translated_text.Languages = .{ .source = .english, .target = .english };
    const half = std.mem.indexOfScalar(u8, text, '|') orelse text.len;
    const is_plural = half > 0 and half + 1 < text.len;
    const forms: []const []const u8 = if (is_plural)
        &.{ text[0..half], text[half + 1 ..] }
    else
        &.{text};
    const given: translated_text.Given = .{ .forms = forms, .is_plural = is_plural };
    const linked = units.linked;
    switch (try translated_template.check(arena, linked, languages, unit, &given, &.empty, &.{})) {
        .fault => |fault| try testing.expect(fault.len > 0),
        .text => |found| {
            // What was taken is taken again as it stands.
            const whole: translated_text.Given = .{ .forms = &.{found.text}, .is_plural = false };
            const again = try translated_template.check(
                arena,
                linked,
                languages,
                unit,
                &whole,
                &.empty,
                &.{},
            );
            try testing.expectEqualStrings(found.text, again.text.text);
        },
    }
}

test "fuzz: any translation of a text template is one, or is told" {
    try testing.fuzz({}, check_any, .{ .corpus = &.{
        "{@em: Ziehe} {draws} Karte.\nRuhe.|{@em: Ziehe} {draws} Karten.\nRuhe.",
        "{@em: a} {@plural(draws): {if burns: a / b} / c}",
        "{@em: a / b}|\\{ / {@em: b}",
        "{: a}",
        "",
    } });
}
