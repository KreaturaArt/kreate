//! XLIFF files (xliff_read.zig): that an export imports to the same catalog, what is read of a
//! file that a translation tool worked in, and what is refused.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const xliff_read = @import("xliff_read.zig");

const catalog = compiler.catalog;
const catalog_testing = compiler.catalog_testing;
const catalog_xliff = compiler.catalog_xliff;
const po = compiler.po;
const sample_testing = compiler.sample_testing;

const Allocator = std.mem.Allocator;
const Fixture = catalog_testing.Fixture;
const german = catalog_testing.german;

/// What `kreate export --format xliff` writes with the catalog `own`.
fn exported(fixture: *const Fixture, own: []const u8) ![]const u8 {
    const arena = fixture.arena;
    const before = try fixture.entries_of(own);
    const merged = try catalog.merge(arena, &fixture.texts, &fixture.target, before);
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_xliff.write(arena, merged.entries, "en", &fixture.target, &text.writer);
    return text.written();
}

fn read(
    arena: Allocator,
    source: []const u8,
    diagnostic: *kreate_data.Diagnostic,
) !compiler.catalog_import.Returned {
    const target: catalog.Target = .{ .code = "de", .language = try .find("de") };
    return xliff_read.read(testing.allocator, arena, "de.xlf", source, &target, diagnostic);
}

fn import(fixture: *const Fixture, own: []const u8, given: []const u8) !catalog_testing.Imported {
    var diagnostic: kreate_data.Diagnostic = .{};
    return fixture.import_returned(own, &try read(fixture.arena, given, &diagnostic));
}

test "an export imports to the same bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, catalog_testing.ferry, "de", null);
    const file = try exported(&fixture, german);
    const again = try import(&fixture, german, file);
    try testing.expectEqualStrings("taken 0, same 7, older 0, fuzzy 0, gone 0\n", again.said);
    try testing.expectEqualStrings(german, again.text);
    const crlf = try std.mem.replaceOwned(u8, arena, file, "\n", "\r\n");
    const marked = try std.mem.concat(arena, u8, &.{ "\xef\xbb\xbf", crlf });
    try testing.expectEqualStrings(german, (try import(&fixture, german, marked)).text);
    const nothing = try import(&fixture, german, try exported(&fixture, ""));
    try testing.expectEqualStrings("taken 0, same 0, older 0, fuzzy 0, gone 0\n", nothing.said);
    try testing.expectEqualStrings(german, nothing.text);
}

test "nested code, line breaks and what XML can't have are read as they were" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = [_]po.Entry{
        .{ .source = .{ .text = "" }, .forms = &.{""} },
        .{
            .source = .{ .context = "K7Q2M", .text = "{if a > 1: {@em: {n}} & {n} / \"<\\{>\"}\\" },
            .forms = &.{" {n}  {if a > 1: {n} / {@em:  {n}}}{b} "},
            .details = .{ .has_code = true },
        },
        .{
            .source = .{ .context = "item.Tide.low tide", .text = "{n}\x01\r\n\t]]>\u{ffff}" },
            .forms = &.{"\x02\n\n"},
        },
        .{ .source = .{ .context = "GDS7F", .text = "}" }, .forms = &.{""} },
    };
    const target: catalog.Target = .{ .code = "de", .language = try .find("de") };
    var text: std.Io.Writer.Allocating = .init(arena);
    try catalog_xliff.write(arena, &entries, "en", &target, &text.writer);
    var diagnostic: kreate_data.Diagnostic = .{};
    const returned = try read(arena, text.written(), &diagnostic);
    try testing.expectEqual(0, returned.faults.len);
    try testing.expectEqual(entries.len - 1, returned.entries.len);
    for (entries[1..], returned.entries) |*entry, *again| {
        try testing.expectEqualStrings(entry.source.context.?, again.source.context.?);
        try testing.expectEqualStrings(entry.source.text, again.source.text);
        try testing.expectEqualStrings(entry.forms[0], again.forms[0]);
    }
}

/// `units` in a file, whose names have the prefix `x`.
fn file_of(comptime units: []const u8) []const u8 {
    return "<?xml version='1.0'?>\n<x:xliff xmlns:x='" ++ catalog_xliff.namespace ++
        "' version='2.1' trgLang='de-DE'>\n<x:file id='f'><x:group id='g'>\n" ++ units ++
        "</x:group></x:file></x:xliff>\n";
}

test "a file that a tool worked in" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, catalog_testing.ferry, "de", null);
    const result = try import(&fixture, german, file_of(
        \\<x:unit id='9HGGF'><t:memory xmlns:t='urn:tool'><t:source>No.</t:source></t:memory>
        \\<x:notes><x:note>Loud.
        \\Twice.</x:note><x:note category='query'>Which gull?</x:note></x:notes>
        \\<!-- As the segment says. --><x:segment state='reviewed' subState='kreate:fuzzy'>
        \\<x:source>The <x:mrk id='m' type='term'>gull</x:mrk> cries.</x:source>
        \\<x:target><![CDATA[Die Möwe]]> &#114;uft.</x:target></x:segment></x:unit>
        \\<x:unit id='DXE6Q'><x:originalData><x:data id='a'>{tide}</x:data></x:originalData>
        \\<x:segment><x:source>It is <x:ph id='1' dataRef='a'/>.</x:source>
        \\<x:target>Es sei <x:sc id='1' dataRef='a'/>.</x:target></x:segment></x:unit>
        \\<x:unit id='TPEAJ'><x:segment subState='kreate:fuzzy'><x:source>Spice</x:source>
        \\<x:target>Würze</x:target></x:segment></x:unit>
        \\
    ));
    try testing.expectEqualStrings("taken 2, same 0, older 0, fuzzy 1, gone 0\n", result.said);
    try testing.expectEqualStrings(try catalog_testing.changed(arena, german, &.{
        .{ "# Hoarse.", "# Loud.\n# Twice." },
        .{ "Die Möwe schreit.", "Die Möwe ruft." },
        .{ "Es ist {tide}.", "Es sei {tide}." },
    }), result.text);
}

test "a unit that can't be read is told at its line, and the others are taken" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture: Fixture = undefined;
    try fixture.init(arena, catalog_testing.ferry, "de", null);
    const result = try import(&fixture, "", file_of(
        \\<x:unit id='DXE6Q'><x:segment><x:source>It is <x:ph id='1' dataRef='a'/>.</x:source>
        \\</x:segment></x:unit>
        \\<x:unit id='DXE6Q'><x:segment><x:source><x:pc id='1'>It</x:pc></x:source></x:segment>
        \\</x:unit>
        \\<x:unit id='DXE6Q'><x:segment><x:source><x:cp hex='D800'/></x:source></x:segment>
        \\</x:unit>
        \\<x:unit id='DXE6Q'><x:segment><x:source>It</x:source></x:segment><x:ignorable>
        \\<x:source> </x:source></x:ignorable></x:unit>
        \\<x:unit id='DXE6Q'/>
        \\<x:unit><x:segment><x:source>It</x:source></x:segment></x:unit>
        \\<x:unit id='GDS7F'><x:segment><x:source>{n, plural, one {hare} other {hares}}</x:source>
        \\<x:target>Hasen</x:target></x:segment></x:unit>
        \\<x:unit id='TPEAJ'><x:segment><x:source>Spice</x:source><x:target>Gewürz</x:target>
        \\</x:segment></x:unit>
        \\
    ));
    try testing.expectEqualStrings(
        \\4: DXE6Q: its code '<ph>' names the data 'a', which its unit doesn't have
        \\6: DXE6Q: its code '<pc>' has no 'dataRefStart'
        \\8: DXE6Q: 'D800' is no character's number
        \\10: DXE6Q: the unit has 2 segments, and a text is one
        \\12: DXE6Q: the unit has 0 segments, and a text is one
        \\13: : no line ID
        \\14: GDS7F: the text is a plural: write '{n, plural, …}' with each of the language's forms
        \\taken 1, same 0, older 0, fuzzy 0, gone 0
        \\
    , result.said);
}

test "a file that can't be read as the language's is refused whole" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const own = "<xliff xmlns='" ++ catalog_xliff.namespace ++ "' version='2.0'>";
    var deep: std.ArrayList(u8) = .empty;
    try deep.appendSlice(arena, own ++ "<file>");
    for (0..62) |_| try deep.appendSlice(arena, "<group>");
    try deep.appendSlice(arena, "\n<group>");
    var said: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const u8{
        "",
        "id,source\n",
        "<?xml version='1.0'?>\n<!DOCTYPE xliff [<!ENTITY a 'b'>]>\n" ++ own ++ "</xliff>",
        "<?xml version='1.0' encoding='ISO-8859-1'?>\n" ++ own ++ "</xliff>",
        "\xff\xfe<\x00?\x00x\x00m\x00l\x00",
        "<\x00?\x00x\x00m\x00l\x00",
        "<html/>",
        "<xliff xmlns='urn:oasis:names:tc:xliff:document:1.2' version='1.2'/>",
        "<xliff version='2.0'/>",
        own[0 .. own.len - 1] ++ "\ntrgLang='fr'/>",
        own ++ "\n<unit/></xliff>",
        own ++ "\n<file></xliff>",
        own ++ "\n<file>&bomb;</file></xliff>",
        deep.items,
    }) |source| {
        var diagnostic: kreate_data.Diagnostic = .{};
        try testing.expectError(error.CatalogInvalid, read(arena, source, &diagnostic));
        try said.writer.print("{d}:{d}: {s}\n", .{
            diagnostic.line, diagnostic.column, diagnostic.message(),
        });
    }
    try testing.expectEqualStrings(
        \\1:1: this isn't XML: unexpected EndOfStream
        \\1:1: this isn't XML: expected start-tag
        \\2:1: an XLIFF file has no DTD: kreate reads none
        \\1:44: the file names the encoding 'ISO-8859-1': kreate reads UTF-8
        \\1:1: this isn't UTF-8
        \\1:2: this isn't XML: expected start-tag name
        \\1:8: this is no XLIFF file: it starts with '<html>'
        \\1:69: XLIFF of version '1.2': kreate reads 2.0
        \\1:23: the namespace of '<xliff>' isn't 'urn:oasis:names:tc:xliff:document:2.0'
        \\2:15: a catalog of 'fr', not of 'de'
        \\2:8: '<unit>' doesn't stand here
        \\2:15: this isn't XML: end-tag does not match start-tag
        \\2:13: this isn't XML: reference to undeclared entity
        \\2:8: the elements stand deeper than 64
        \\
    , said.written());
}

test "a file that is too large is refused before it is read" {
    const bytes_max = @import("core").limits.catalog_file_bytes_max;
    // Memory that is never touched, but for its first bytes.
    const bytes = try std.heap.page_allocator.alloc(u8, bytes_max + 1);
    defer std.heap.page_allocator.free(bytes);
    var diagnostic: kreate_data.Diagnostic = .{};
    try testing.expectError(error.CatalogInvalid, read(testing.allocator, bytes, &diagnostic));
    try testing.expectEqualStrings(
        "a catalog is at most 268435456 bytes long",
        diagnostic.message(),
    );
}

const sample = file_of(
    \\<x:unit id='9HGGF'><x:notes><x:note>Loud.</x:note></x:notes>
    \\<x:originalData><x:data id='a'>{tide}</x:data><x:data id='b'>}</x:data></x:originalData>
    \\<x:segment state='initial'><x:source>It <x:ph id='1' dataRef='a'/> &lt;</x:source>
    \\<x:target><x:pc id='1' dataRefStart='a' dataRefEnd='b'>a<x:cp hex='1'/></x:pc></x:target>
    \\</x:segment></x:unit>
    \\
);

fn expect_sound(source: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var diagnostic: kreate_data.Diagnostic = .{};
    _ = read(arena_state.allocator(), source, &diagnostic) catch |failure| {
        try testing.expectEqual(error.CatalogInvalid, failure);
        try testing.expect(diagnostic.line >= 1 and diagnostic.message().len > 0);
    };
}

fn read_mutated(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [sample.len + sample_testing.mutations_max]u8 = undefined;
    @memcpy(buffer[0..sample.len], sample);
    try expect_sound(buffer[0..sample_testing.mutate(smith, &buffer, sample.len)]);
}

test "fuzz: a mutated file is refused, or read" {
    try testing.fuzz({}, read_mutated, .{});
}

test "many mutations of a file, without the fuzzer" {
    var random_state: std.Random.DefaultPrng = .init(0);
    const random = random_state.random();
    var buffer: [sample.len]u8 = undefined;
    for (0..3000) |_| {
        @memcpy(&buffer, sample);
        for (0..1 + random.uintLessThan(u32, 3)) |_| {
            const alphabet = "<>/&;'\"= x:-![]?#\n\x00a1";
            const at = random.uintLessThan(usize, buffer.len);
            buffer[at] = alphabet[random.uintLessThan(usize, alphabet.len)];
        }
        try expect_sound(&buffer);
    }
}
