//! PO files (po.zig, po_read.zig, spec §10.3): what GNU gettext writes is read, what kreate
//! writes is written the same again, and what breaks a rule is refused at its line.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const kreate_data = @import("kreate_data");
const po = @import("po.zig");
const po_read = @import("po_read.zig");
const sample_testing = @import("sample_testing.zig");

const Allocator = std.mem.Allocator;

fn read(arena: Allocator, source: []const u8) ![]const po.Entry {
    var diagnostic: kreate_data.Diagnostic = .{};
    return po_read.read(arena, "l10n/de.po", source, &diagnostic) catch |failure| {
        std.debug.print("{d}:{d}: {s}\n", .{
            diagnostic.line,
            diagnostic.column,
            diagnostic.message(),
        });
        return failure;
    };
}

fn bytes_of(arena: Allocator, entries: []const po.Entry) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    try po.write(entries, &text.writer);
    return text.written();
}

/// `source` is written as `expected`, which is then written the same again.
fn expect_written(source: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const first = try bytes_of(arena, try read(arena, source));
    try testing.expectEqualStrings(expected, first);
    try testing.expectEqualStrings(expected, try bytes_of(arena, try read(arena, first)));
}

/// What GNU gettext writes: wrapped at 79 columns, each part of an entry, obsolete entries.
const gettext =
    \\# The fair, in German.
    \\#
    \\msgid ""
    \\msgstr ""
    \\"Language: de\n"
    \\"Content-Type: text/plain; charset=UTF-8\n"
    \\
    \\#   Ada is formal.
    \\#. fair › ada_gate › hello · text 1 of 3
    \\#.
    \\#: fair/fair.krt:12 fair/fair.krt:14
    \\#, fuzzy, no-wrap
    \\#| msgctxt "K7Q2M"
    \\#| msgid ""
    \\#| "The gate is "
    \\#| "shut."
    \\msgctxt "K7Q2M"
    \\msgid ""
    \\"The gate is shut, and the lanterns along the wall are out, one after "
    \\"another."
    \\msgstr "Das Tor ist \"zu\"."
    \\
    \\msgid "{n} hare"
    \\msgid_plural "{n} hares"
    \\msgstr[0] "{n} Hase"
    \\msgstr[1] "{n} Hasen"
    \\
    \\# Gone.
    \\#, fuzzy
    \\#~ msgid "Old"
    \\#~ msgstr "Alt"
    \\
;

test "what gettext writes is read, and written without wrapping" {
    try expect_written(gettext,
        \\# The fair, in German.
        \\#
        \\msgid ""
        \\msgstr ""
        \\"Language: de\n"
        \\"Content-Type: text/plain; charset=UTF-8\n"
        \\
        \\#   Ada is formal.
        \\#. fair › ada_gate › hello · text 1 of 3
        \\#.
        \\#: fair/fair.krt:12 fair/fair.krt:14
        \\#, fuzzy, no-wrap
        \\#| msgctxt "K7Q2M"
        \\#| msgid "The gate is shut."
        \\msgctxt "K7Q2M"
        \\msgid "The gate is shut, and the lanterns along the wall are out, one after another."
        \\msgstr "Das Tor ist \"zu\"."
        \\
        \\msgid "{n} hare"
        \\msgid_plural "{n} hares"
        \\msgstr[0] "{n} Hase"
        \\msgstr[1] "{n} Hasen"
        \\
    );
}

test "an entry's parts, as a caller reads them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const entries = try read(arena_state.allocator(), gettext);
    try testing.expectEqual(3, entries.len);
    try testing.expect(entries[0].is_header());
    const fields = entries[0].forms[0];
    try testing.expectEqualStrings("de", po.header_field(fields, "language").?);
    try testing.expectEqual(null, po.header_field(fields, "Plural-Forms"));
    const line = &entries[1];
    try testing.expect(!line.is_header() and line.is_fuzzy() and line.is_translated());
    try testing.expectEqual(18, line.line);
    try testing.expectEqualStrings("K7Q2M", line.source.context.?);
    try testing.expectEqualStrings("The gate is shut.", line.previous.?.text);
    try testing.expectEqual(null, line.previous.?.plural);
    try testing.expectEqualStrings("  Ada is formal.", line.comments[0]);
    const plural = &entries[2];
    try testing.expect(!plural.is_fuzzy());
    try testing.expectEqual(2, plural.forms.len);
    try testing.expectEqualStrings("{n} hares", plural.source.plural.?);
}

test "escapes, line breaks, a byte order mark and '\\r\\n'" {
    const source =
        \\msgid "a\tb\\n\x21\041\n\"c\"\n"
        \\msgstr "\a\b\f\v\r\303\244"
        \\msgctxt ""
        \\msgid "one break\n"
        \\msgstr ""
        \\
    ;
    const expected =
        \\msgid ""
        \\"a\tb\\n!!\n"
        \\"\"c\"\n"
        \\msgstr "\007\010\014\013\rä"
        \\
        \\msgctxt ""
        \\msgid "one break\n"
        \\msgstr ""
        \\
    ;
    try expect_written(source, expected);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const crlf = try std.mem.replaceOwned(u8, arena, source, "\n", "\r\n");
    try expect_written(try std.mem.concat(arena, u8, &.{ "\xef\xbb\xbf", crlf }), expected);
    try expect_written("", "");
    try expect_written("# Only a comment.\n", "");
}

test "what breaks a rule is refused at its line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_][]const u8{
        "msgid \"a\"\n",
        "msgctxt \"a\"\nmsgstr \"b\"\n",
        "msgctxt \"a\"\n",
        "msgstr \"a\"\n",
        "\"a\"\n",
        "msgid \"a\"\n#| \"b\"\nmsgstr \"\"\n",
        "msgid \"a\"\n# late\nmsgstr \"b\"\n",
        "msgid a\n",
        "msgid \"a\" b\nmsgstr \"\"\n",
        "msgid \"a\nmsgstr \"\"\n",
        "msgid \"a\\\nmsgstr \"\"\n",
        "msgid \"\\q\"\nmsgstr \"\"\n",
        "msgid \"\\0\"\nmsgstr \"\"\n",
        "msgid \"\\777\"\nmsgstr \"\"\n",
        "msgid \"\\xff\"\nmsgstr \"\"\n",
        "msgid \"a\xff\"\nmsgstr \"\"\n",
        "domain \"a\"\n",
        "#| msgstr \"a\"\n",
        "#| msgid_plural \"a\"\n",
        "msgid \"a\"\nmsgid_plural \"b\"\nmsgstr \"c\"\n",
        "msgid \"a\"\nmsgstr[0] \"c\"\n",
        "msgid \"a\"\nmsgid_plural \"b\"\nmsgstr[1] \"c\"\n",
        "msgid \"a\"\nmsgstr \"b\"\nmsgstr \"b\"\n",
        "msgid \"a\"\nmsgstr \"b\"\n\nmsgid \"a\"\nmsgstr \"c\"\n",
        "msgid \"\"\nmsgstr \"Content-Type: text/plain; charset=ISO-8859-1\\n\"\n",
    };
    var text: std.Io.Writer.Allocating = .init(arena);
    for (cases) |source| {
        var diagnostic: kreate_data.Diagnostic = .{};
        const result = po_read.read(arena, "de.po", source, &diagnostic);
        try testing.expectError(error.CatalogInvalid, result);
        try text.writer.print("{d}:{d}: {s}\n", .{
            diagnostic.line,
            diagnostic.column,
            diagnostic.message(),
        });
    }
    try testing.expectEqualStrings(
        \\2:1: an entry without a msgstr
        \\2:1: 'msgstr' doesn't stand here: an entry is msgctxt, msgid, msgid_plural, then msgstr
        \\2:1: an entry without a msgid
        \\1:1: 'msgstr' doesn't stand here: an entry is msgctxt, msgid, msgid_plural, then msgstr
        \\1:1: a string that no keyword starts
        \\2:1: a comment stands before its entry, not in it
        \\2:1: a comment stands before its entry, not in it
        \\1:1: 'msgid a' is no keyword of a catalog
        \\1:1: a string ends its line
        \\1:1: a string that doesn't end: no '"' closes it
        \\1:1: a string that doesn't end: no '"' closes it
        \\1:1: '\q' is no escape
        \\1:1: '\0' is no escape
        \\1:1: '\777' is no escape
        \\2:1: this isn't UTF-8
        \\1:9: this isn't UTF-8
        \\1:1: 'domain' is no keyword of a catalog
        \\1:1: 'msgstr' doesn't stand after '#|' here
        \\1:1: 'msgid_plural' doesn't stand after '#|' here
        \\3:1: 'msgstr' doesn't stand here: an entry is msgctxt, msgid, msgid_plural, then msgstr
        \\2:1: 'msgstr[0]' doesn't stand here: an entry is msgctxt, msgid, msgid_plural, then msgstr
        \\3:1: the forms of a plural are msgstr[0], msgstr[1] and so on, at most 6
        \\3:1: 'msgstr' doesn't stand here: an entry is msgctxt, msgid, msgid_plural, then msgstr
        \\6:1: the entry before is there twice: 'a'
        \\3:1: the header names the encoding 'ISO-8859-1': kreate reads UTF-8
        \\
    , text.written());
}

/// Any bytes are refused with a place in them, or are read, written, and written the same
/// again with the same entries.
fn expect_sound(source: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var diagnostic: kreate_data.Diagnostic = .{};
    const entries = po_read.read(arena, "de.po", source, &diagnostic) catch |failure| {
        try testing.expectEqual(error.CatalogInvalid, failure);
        try testing.expect(diagnostic.line >= 1 and diagnostic.message().len > 0);
        return;
    };
    const first = try bytes_of(arena, entries);
    const again = try read(arena, first);
    try testing.expectEqual(entries.len, again.len);
    for (entries, again) |*left, *right| {
        var moved = right.*;
        moved.line = left.line;
        try testing.expectEqualDeep(left.*, moved);
    }
    try testing.expectEqualStrings(first, try bytes_of(arena, again));
}

fn read_mutated(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [gettext.len + sample_testing.mutations_max]u8 = undefined;
    @memcpy(buffer[0..gettext.len], gettext);
    const length = sample_testing.mutate(smith, &buffer, gettext.len);
    assert(length <= buffer.len);
    try expect_sound(buffer[0..length]);
}

test "fuzz: a mutated catalog is refused, or read and written soundly" {
    try testing.fuzz({}, read_mutated, .{});
}

fn read_any(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [1024]u8 = undefined;
    try expect_sound(buffer[0..smith.slice(&buffer)]);
}

test "fuzz: any bytes are refused, or read and written soundly" {
    try testing.fuzz({}, read_any, .{});
}

test "many mutations of a catalog, without the fuzzer" {
    var random_state: std.Random.DefaultPrng = .init(0);
    const random = random_state.random();
    var buffer: [gettext.len]u8 = undefined;
    for (0..2000) |_| {
        @memcpy(&buffer, gettext);
        for (0..1 + random.uintLessThan(u32, 4)) |_| {
            const alphabet = "\"\\#|~,.:m\n []0x";
            const at = random.uintLessThan(usize, buffer.len);
            buffer[at] = alphabet[random.uintLessThan(usize, alphabet.len)];
        }
        try expect_sound(&buffer);
    }
}
