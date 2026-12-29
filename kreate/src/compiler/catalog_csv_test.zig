//! A catalog as a CSV file (catalog_csv.zig): what an export writes, that it imports to the same
//! catalog, and what is read of a sheet that somebody worked in.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const catalog_csv = @import("catalog_csv.zig");
const catalog_testing = @import("catalog_testing.zig");
const sample_testing = @import("sample_testing.zig");

const Fixture = catalog_testing.Fixture;
const changed = catalog_testing.changed;
const ferry = catalog_testing.ferry;
const german = catalog_testing.german;

/// What `kreate export --format csv` writes with the catalog `own`.
fn exported(fixture: *const Fixture, own: []const u8) ![]const u8 {
    const arena = fixture.arena;
    const before = try fixture.entries_of(own);
    const merged = try catalog.merge(arena, &fixture.texts, &fixture.target, before);
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_csv.write(arena, merged.entries, "en", &fixture.target, &text.writer);
    return text.written();
}

fn import(fixture: *const Fixture, own: []const u8, given: []const u8) !catalog_testing.Imported {
    var diagnostic: kreate_data.Diagnostic = .{};
    const arena = fixture.arena;
    const returned = try catalog_csv.read(arena, "de.csv", given, &fixture.target, &diagnostic);
    return fixture.import_returned(own, &returned);
}

const german_sheet = "\xef\xbb\xbf" ++
    \\id,source (en),translation (de),state,previous,comments,about,file
    \\
++ "W8QXC,\"{coins, plural, one {# coin.} other {# coins.}}\"" ++
    ",\"{coins, plural, one {# Münze.} other {# Münzen.}}\",translated,,," ++
    \\"pier › ferry · text 1 of 4
    \\the cue plays once a visit
    \\one text for each form of @plural(coins)
    \\fingerprint: b932d4a7",story.krt
    \\9HGGF,The gull cries.,Die Möwe schreit.,translated,,Hoarse.,"pier › ferry · text 2 of 4
    \\the cue plays once a visit
    \\at most 20 characters",story.krt
    \\1KG93,Rain.,,new,,,"pier › ferry · text 3 of 4
    \\the cue plays once a visit",story.krt
    \\DXE6Q,It is {tide}.,Es ist {tide}.,translated,,,"pier › ferry · text 4 of 4
    \\the cue plays once a visit",story.krt
    \\TPEAJ,Spice,Gewürz,translated,,,"wares · data 1 of 2 · sign
    \\at most 9 characters",wares.ziggy
    \\
++ "GDS7F,\"{n, plural, one {hare} other {hares}}\"" ++
    ",\"{n, plural, one {Hase} other {Hasen}}\",translated,,," ++
    \\"wares · plural 2 of 2 · hare
    \\fingerprint: 490bce90",wares.ziggy
    \\item.Tide.high,high,Flut,translated,,,"an item of Tide, as it prints in a text
    \\printed by DXE6Q",story.krt
    \\item.Tide.low,low,Ebbe,translated,,,"an item of Tide, as it prints in a text
    \\printed by DXE6Q",story.krt
    \\
;

test "an export imports to the same bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    const sheet = try exported(&fixture, german);
    try testing.expectEqualStrings(german_sheet, try std.mem.replaceOwned(
        u8,
        arena,
        sheet,
        "\r\n",
        "\n",
    ));
    const again = try import(&fixture, german, sheet);
    try testing.expectEqualStrings("taken 0, same 7, older 0, fuzzy 0, gone 0\n", again.said);
    try testing.expectEqualStrings(german, again.text);
    // A first import has all but what a sheet has no place for, the file's own header.
    const first = try import(&fixture, "", sheet);
    try testing.expectEqualStrings("taken 7, same 0, older 0, fuzzy 0, gone 0\n", first.said);
    const translator = "\"Last-Translator: a translator\\n\"\n";
    const bare = try changed(arena, german, &.{.{ translator, "" }});
    try testing.expectEqualStrings(bare["# Two of us.\n".len..], first.text);
    const nothing = try import(&fixture, german, try exported(&fixture, ""));
    try testing.expectEqualStrings("taken 0, same 0, older 0, fuzzy 0, gone 0\n", nothing.said);
    try testing.expectEqualStrings(german, nothing.text);
}

test "a sheet with other columns in another order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    const plural = "\"{coins, plural, one {# coin.} other {# coins.}}\"";
    const result = try import(&fixture, german,
        \\State;Who;Translation (de-DE);ID;Source
        \\;B;Die Möwe ruft.;9HGGF;The gull cries.
        \\new;B;{n, plural, other {{coins} Münzen!} one {{coins} Münze!}};W8QXC;
    ++ plural ++ "\n" ++
        \\;;;;
        \\;note
        \\new;B;Ja.;;Yes.
        \\Fuzzy;;Es sei {tide}.;DXE6Q;It is {tide}.
        \\
    );
    try testing.expectEqualStrings(
        \\6: : no line ID
        \\taken 2, same 0, older 0, fuzzy 1, gone 0
        \\
    , result.said);
    // The comment on the gull is still there.
    try testing.expectEqualStrings(try changed(arena, german, &.{
        .{ "Die Möwe schreit.", "Die Möwe ruft." },
        .{ "Münze.", "Münze!" },
        .{ "Münzen.", "Münzen!" },
    }), result.text);
}

test "a row that breaks a rule is told at its line, and the others are taken" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, ferry, "de", null);
    const plural = "\"{coins, plural, one {# coin.} other {# coins.}}\"";
    const hares = "\"{n, plural, one {hare} other {hares}}\"";
    const rows = [_][]const u8{
        "W8QXC," ++ plural ++ ",{coins} Münzen.,",
        "GDS7F," ++ hares ++ ",\"{n, plural, other {Hasen}}\",",
        "9HGGF,The gull cries.,Die Möwe schreit.,done",
        "GDS7F," ++ hares ++ ",\"{n, plural, one {Hase} few {Hasen} other {Hasen}}\",",
        "GDS7F," ++ hares ++ ",\"{n, plural, one {Hase} other {Hasen}\",",
        "GDS7F,\"{n, plural, one {hare}}\",x,",
        "\"TPEAJ\",Spice,\"Gewürzwaren\",",
        "DXE6Q,It is {tide}.,Es ist {tide}.,translated",
    };
    const sheet = try std.mem.join(arena, "\n", &rows);
    const result = try import(&fixture, "", try std.mem.concat(arena, u8, &.{
        "id,source,translation,state\n", sheet,
    }));
    try testing.expectEqualStrings(
        \\2: W8QXC: the text is a plural: write '{n, plural, …}' with each of the language's forms
        \\3: GDS7F: the form of 'one' is empty
        \\4: 9HGGF: its state is none of 'new', 'translated' and 'fuzzy'
        \\5: GDS7F: the language has no form 'few'
        \\6: GDS7F: the plural doesn't end: a '}' is missing
        \\7: GDS7F: its source: the plural has no 'other'
        \\8: TPEAJ: 11 characters: the text may have 9
        \\taken 1, same 0, older 0, fuzzy 0, gone 0
        \\
    , result.said);
}

test "a file that is no such sheet is refused whole" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const target: catalog.Target = .{ .code = "de", .language = try .find("de") };
    var said: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const u8{
        "",
        "id,source,state\n",
        "id,source,translation,state,ID\n",
        "id,source (en),translation (fr),state\n",
        "id,source,translation,state\n9HGGF,The gull cries.,Die Möwe, die schreit.,new\n",
        "id,source,translation,state\n9HGGF,\"The gull cries.\n",
        "id,source,translation,state\n9HGGF,The gull cries.,M\xf6we,\n",
        "\xff\xfei\x00d\x00",
    }) |sheet| {
        var diagnostic: kreate_data.Diagnostic = .{};
        const result = catalog_csv.read(arena, "de.csv", sheet, &target, &diagnostic);
        try testing.expectError(error.CatalogInvalid, result);
        try said.writer.print("{d}:{d}: {s}\n", .{
            diagnostic.line, diagnostic.column, diagnostic.message(),
        });
    }
    try testing.expectEqualStrings(
        \\1:1: no column of the first row is named 'id'
        \\1:1: no column of the first row is named 'translation'
        \\1:1: two columns are named 'id'
        \\1:1: a catalog of 'fr', not of 'de'
        \\2:1: a row of 5 cells, where the first has 4: a ',' of a text needs quotes around the cell
        \\2:7: a cell that doesn't end: no '"' closes it
        \\2:24: this isn't UTF-8
        \\1:1: this isn't UTF-8
        \\
    , said.written());
}

fn read_mutated(_: void, smith: *testing.Smith) anyerror!void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const target: catalog.Target = .{ .code = "de", .language = try .find("de") };
    var buffer: [german_sheet.len + sample_testing.mutations_max]u8 = undefined;
    @memcpy(buffer[0..german_sheet.len], german_sheet);
    const length = sample_testing.mutate(smith, &buffer, german_sheet.len);
    var diagnostic: kreate_data.Diagnostic = .{};
    const arena = arena_state.allocator();
    _ = catalog_csv.read(arena, "de.csv", buffer[0..length], &target, &diagnostic) catch |failure| {
        try testing.expectEqual(error.CatalogInvalid, failure);
        try testing.expect(diagnostic.line >= 1 and diagnostic.message().len > 0);
    };
}

test "fuzz: a mutated sheet is refused, or read" {
    try testing.fuzz({}, read_mutated, .{});
}
