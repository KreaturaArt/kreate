//! A catalog as an XLIFF file (catalog_xliff.zig): what an export writes. That it imports to the
//! same catalog is src/cli/xliff_read_test.zig's.

const std = @import("std");
const testing = std.testing;
const catalog = @import("catalog.zig");
const catalog_testing = @import("catalog_testing.zig");
const catalog_xliff = @import("catalog_xliff.zig");
const po = @import("po.zig");

const Fixture = catalog_testing.Fixture;

test "an export: notes, codes, plurals, limits and states" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, catalog_testing.ferry, "de", null);
    const own = try catalog_testing.changed(arena, catalog_testing.german, &.{
        .{ "msgctxt \"9HGGF\"\nmsgid \"The gull", "#, fuzzy\nmsgctxt \"9HGGF\"\nmsgid \"A gull" },
    });
    const before = try fixture.entries_of(own);
    const merged = try catalog.merge(arena, &fixture.texts, &fixture.target, before);
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_xliff.write(arena, merged.entries, "en", &fixture.target, &text.writer);
    try testing.expectEqualStrings(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<xliff xmlns="urn:oasis:names:tc:xliff:document:2.0"
        \\    xmlns:slr="urn:oasis:names:tc:xliff:sizerestriction:2.0"
        \\    version="2.0" srcLang="en" trgLang="de">
        \\  <file id="story" canResegment="no" xml:space="preserve">
        \\    <slr:profiles generalProfile="xliff:codepoints"/>
        \\    <unit id="W8QXC">
        \\      <notes>
        \\        <note category="about">pier › ferry · text 1 of 4
        \\the cue plays once a visit
        \\one text for each form of @plural(coins)
        \\fingerprint: b932d4a7</note>
        \\        <note category="file">story.krt</note>
        \\      </notes>
        \\      <segment state="translated">
        \\        <source>{coins, plural, one {# coin.} other {# coins.}}</source>
        \\        <target>{coins, plural, one {# Münze.} other {# Münzen.}}</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="9HGGF" slr:sizeRestriction="20">
        \\      <notes>
        \\        <note category="about">pier › ferry · text 2 of 4
        \\the cue plays once a visit
        \\at most 20 characters</note>
        \\        <note category="file">story.krt</note>
        \\        <note category="previous">A gull cries.</note>
        \\        <note category="translator">Hoarse.</note>
        \\      </notes>
        \\      <segment state="initial" subState="kreate:fuzzy">
        \\        <source>The gull cries.</source>
        \\        <target>Die Möwe schreit.</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="1KG93">
        \\      <notes>
        \\        <note category="about">pier › ferry · text 3 of 4
        \\the cue plays once a visit</note>
        \\        <note category="file">story.krt</note>
        \\      </notes>
        \\      <segment state="initial">
        \\        <source>Rain.</source>
        \\      </segment>
        \\    </unit>
        \\    <unit id="DXE6Q">
        \\      <notes>
        \\        <note category="about">pier › ferry · text 4 of 4
        \\the cue plays once a visit</note>
        \\        <note category="file">story.krt</note>
        \\      </notes>
        \\      <originalData>
        \\        <data id="d1">{tide}</data>
        \\      </originalData>
        \\      <segment state="translated">
        \\        <source>It is <ph id="1" dataRef="d1" disp="{tide}"/>.</source>
        \\        <target>Es ist <ph id="1" dataRef="d1" disp="{tide}"/>.</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="TPEAJ" slr:sizeRestriction="9">
        \\      <notes>
        \\        <note category="about">wares · data 1 of 2 · sign
        \\at most 9 characters</note>
        \\        <note category="file">wares.ziggy</note>
        \\      </notes>
        \\      <segment state="translated">
        \\        <source>Spice</source>
        \\        <target>Gewürz</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="GDS7F">
        \\      <notes>
        \\        <note category="about">wares · plural 2 of 2 · hare
        \\fingerprint: 490bce90</note>
        \\        <note category="file">wares.ziggy</note>
        \\      </notes>
        \\      <segment state="translated">
        \\        <source>{n, plural, one {hare} other {hares}}</source>
        \\        <target>{n, plural, one {Hase} other {Hasen}}</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="item.Tide.high">
        \\      <notes>
        \\        <note category="about">an item of Tide, as it prints in a text
        \\printed by DXE6Q</note>
        \\        <note category="file">story.krt</note>
        \\      </notes>
        \\      <segment state="translated">
        \\        <source>high</source>
        \\        <target>Flut</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="item.Tide.low">
        \\      <notes>
        \\        <note category="about">an item of Tide, as it prints in a text
        \\printed by DXE6Q</note>
        \\        <note category="file">story.krt</note>
        \\      </notes>
        \\      <segment state="translated">
        \\        <source>low</source>
        \\        <target>Ebbe</target>
        \\      </segment>
        \\    </unit>
        \\  </file>
        \\</xliff>
        \\
    , text.written());
}

test "an export: nested code, a code of the translation's own, and what XML can't have" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = [_]po.Entry{
        .{ .source = .{ .text = "" }, .forms = &.{""} },
        .{
            .source = .{ .context = "K7Q2M", .text = "{if a > 1: {@em: {n}} & {n} / \"<\\{>\"}\\" },
            .forms = &.{"{n} {if a > 1: {n} / {@em: {n}}}{b}"},
            .details = .{ .has_code = true, .length_max = 9 },
        },
        .{
            .source = .{ .context = "item.Tide.low tide", .text = "{n}\x01\r\n\u{ffff}" },
            .forms = &.{"\x02"},
            .comments = &.{ "a\x01\"", "<b>" },
            .details = .{ .length_max = 9 },
        },
    };
    const target: catalog.Target = .{ .code = "de_AT", .language = try .find("de_AT") };
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_xliff.write(arena, &entries, "en", &target, &text.writer);
    // A code to a line, and what it shows, for this test's lines.
    const by_code = try std.mem.replaceOwned(u8, arena, text.written(), "><", ">\n<");
    const shown = try std.mem.replaceOwned(u8, arena, by_code, " disp", "\n disp");
    try testing.expectEqualStrings(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<xliff xmlns="urn:oasis:names:tc:xliff:document:2.0"
        \\    xmlns:slr="urn:oasis:names:tc:xliff:sizerestriction:2.0"
        \\    version="2.0" srcLang="en" trgLang="de-AT">
        \\  <file id="story" canResegment="no" xml:space="preserve">
        \\    <slr:profiles generalProfile="xliff:codepoints"/>
        \\    <unit id="K7Q2M">
        \\      <originalData>
        \\        <data id="d1">{if a &gt; 1: </data>
        \\        <data id="d2">{@em: </data>
        \\        <data id="d3">{n}</data>
        \\        <data id="d4">}</data>
        \\        <data id="d5">\</data>
        \\        <data id="d6">{b}</data>
        \\      </originalData>
        \\      <segment state="translated">
        \\        <source>
        \\<pc id="1" dataRefStart="d1" dataRefEnd="d4"
        \\ dispStart="{if a &gt; 1: "
        \\ dispEnd="}">
        \\<pc id="2" dataRefStart="d2" dataRefEnd="d4"
        \\ dispStart="{@em: "
        \\ dispEnd="}">
        \\<ph id="3" dataRef="d3"
        \\ disp="{n}"/>
        \\</pc> &amp; <ph id="4" dataRef="d3"
        \\ disp="{n}"/> / "&lt;\{&gt;"</pc>
        \\<ph id="5" dataRef="d5"
        \\ disp="\"/>
        \\</source>
        \\        <target>
        \\<ph id="3" dataRef="d3"
        \\ disp="{n}"/> <pc id="1" dataRefStart="d1" dataRefEnd="d4"
        \\ dispStart="{if a &gt; 1: "
        \\ dispEnd="}">
        \\<ph id="4" dataRef="d3"
        \\ disp="{n}"/> / <pc id="2" dataRefStart="d2" dataRefEnd="d4"
        \\ dispStart="{@em: "
        \\ dispEnd="}">
        \\<ph id="6" dataRef="d3"
        \\ disp="{n}"/>
        \\</pc>
        \\</pc>
        \\<ph id="7" dataRef="d6"
        \\ disp="{b}"/>
        \\</target>
        \\      </segment>
        \\    </unit>
        \\    <unit id="unit-2" name="item.Tide.low tide" slr:sizeRestriction="9">
        \\      <notes>
        \\        <note category="translator">a�"
        \\&lt;b&gt;</note>
        \\      </notes>
        \\      <segment state="translated">
        \\        <source>{n}<cp hex="0001"/>&#13;
        \\<cp hex="FFFF"/>
        \\</source>
        \\        <target>
        \\<cp hex="0002"/>
        \\</target>
        \\      </segment>
        \\    </unit>
        \\  </file>
        \\</xliff>
        \\
    , shown);
}
