//! A story with a text of each kind and its German catalog, for the tests of what comes back
//! from a translator.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const catalog_import = @import("catalog_import.zig");
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const line_testing = @import("line_testing.zig");
const po = @import("po.zig");
const po_read = @import("po_read.zig");
const printed_items = @import("printed_items.zig");
const story_files = @import("story_files.zig");
const unit_lines = @import("unit_lines.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;

pub const ferry =
    \\var coins = 3
    \\enum Tide: .low, .high
    \\var tide = .low
    \\
    \\area pier
    \\cue ferry
    \\    | {coins} {@plural(coins): coin / coins}.
    \\    | The gull cries.
    \\    # length_max: 20
    \\    | Rain.
    \\    | It is {tide}.
    \\end cue
    \\end area
    \\
;
const wares = [_]Entry{
    .{ .path = "wares.ziggy-schema", .bytes =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: text 9
    \\    sign: bytes,
    \\    /// kreate: plural
    \\    hare: []bytes,
    \\}
    \\
    },
    .{ .path = "wares.ziggy", .bytes =
    \\.sign = "Spice",
    \\.hare = ["hare", "hares"],
    \\
    },
};

/// The story, a language, and its catalog's file.
pub const Fixture = struct {
    arena: Allocator,
    texts: catalog.Texts,
    lock: line_lock.Lock,
    files: []const story_files.File,
    target: catalog.Target,

    pub fn init(
        fixture: *Fixture,
        arena: Allocator,
        script: []const u8,
        code: []const u8,
        before: ?*const Fixture,
    ) !void {
        const entries = [_]Entry{.{ .path = "story.krt", .bytes = script }} ++ wares;
        return fixture.init_story(arena, &entries, code, before);
    }

    pub fn init_story(
        fixture: *Fixture,
        arena: Allocator,
        entries: []const Entry,
        code: []const u8,
        before: ?*const Fixture,
    ) !void {
        assert(entries.len > 0);
        const story = try arena.create(line_testing.Story);
        story.* = try line_testing.story_of(arena, entries);
        const units = &story.units;
        const result = try line_match.match(arena, units, .{
            .versions = if (before) |found| &.{found.lock} else &.{},
        });
        const found = try unit_lines.of(arena, units.list, &result.lock);
        const lines = try arena.alloc(*const line_lock.Line, found.len);
        for (lines, found) |*line, maybe_line| line.* = maybe_line.?;
        const printed = try printed_items.collect(arena, units);
        fixture.* = .{
            .arena = arena,
            .texts = .{ .units = units, .lines = lines, .items = printed.items },
            .lock = result.lock,
            .files = story.files,
            .target = .{ .code = code, .language = try .find(code) },
        };
    }

    pub fn story_of(fixture: *const Fixture) catalog_import.Story {
        return .{
            .files = fixture.files,
            .texts = &fixture.texts,
            .lock = &fixture.lock,
            .target = &fixture.target,
        };
    }

    pub fn entries_of(fixture: *const Fixture, text: []const u8) ![]const po.Entry {
        var diagnostic: kreate_data.Diagnostic = .{};
        return po_read.read(fixture.arena, "de.po", text, &diagnostic);
    }

    pub fn write(fixture: *const Fixture, entries: []const po.Entry) ![]const u8 {
        var text: std.Io.Writer.Allocating = .init(fixture.arena);
        try po.write(entries, &text.writer);
        return text.written();
    }

    /// What `kreate export` writes with the catalog `own`.
    pub fn exported(fixture: *const Fixture, own: []const u8) ![]const u8 {
        const before = try fixture.entries_of(own);
        assert(fixture.texts.count() > 0);
        const merged = try catalog.merge(fixture.arena, &fixture.texts, &fixture.target, before);
        return fixture.write(merged.entries);
    }

    /// Imports the PO file `given` over the catalog `own`: the new one, and what is said of it.
    pub fn import(fixture: *const Fixture, own: []const u8, given: []const u8) !Imported {
        return fixture.import_returned(own, &.{ .entries = try fixture.entries_of(given) });
    }

    pub fn import_returned(
        fixture: *const Fixture,
        own: []const u8,
        returned: *const catalog_import.Returned,
    ) !Imported {
        assert(returned.entries.len > 0);
        const story = fixture.story_of();
        const arena = fixture.arena;
        const gpa = testing.allocator;
        const reading = try catalog_import.read(gpa, arena, &story, returned, .{});
        const before = try fixture.entries_of(own);
        const merged = try catalog_import.merge(arena, &story, before, &reading);
        var said: std.Io.Writer.Allocating = .init(arena);
        for ([_][]const catalog_import.Remark{ reading.faults, reading.notes }) |remarks| {
            for (remarks) |remark| {
                try said.writer.print("{d}: {s}: {s}\n", .{
                    remark.line, remark.context, remark.message,
                });
            }
        }
        try said.writer.print("taken {d}, same {d}, older {d}, fuzzy {d}, gone {d}\n", .{
            merged.taken, merged.same, merged.older, reading.fuzzy, reading.gone,
        });
        return .{ .text = try fixture.write(merged.entries), .said = said.written() };
    }
};

pub const Imported = struct { text: []const u8, said: []const u8 };

const german_header =
    \\#. msgstr[0] is the form of CLDR's 'one'
    \\#. msgstr[1] is the form of CLDR's 'other'
    \\msgid ""
    \\msgstr ""
    \\"Language: de\n"
    \\"MIME-Version: 1.0\n"
    \\"Content-Type: text/plain; charset=UTF-8\n"
    \\"Content-Transfer-Encoding: 8bit\n"
    \\"Plural-Forms: nplurals=2; plural=(n == 1) ? 0 : 1;\n"
    \\"X-Source-Language: en\n"
    \\
;

/// A catalog of all of `ferry`'s texts, as an import writes it.
pub const german = "# Two of us.\n" ++ german_header ++
    "\"Last-Translator: a translator\\n\"\n\n" ++ german_entries;
pub const german_entries =
    \\#. fingerprint: b932d4a7
    \\msgctxt "W8QXC"
    \\msgid "{coins} coin."
    \\msgid_plural "{coins} coins."
    \\msgstr[0] "{coins} Münze."
    \\msgstr[1] "{coins} Münzen."
    \\
    \\# Hoarse.
    \\msgctxt "9HGGF"
    \\msgid "The gull cries."
    \\msgstr "Die Möwe schreit."
    \\
    \\msgctxt "DXE6Q"
    \\msgid "It is {tide}."
    \\msgstr "Es ist {tide}."
    \\
    \\msgctxt "TPEAJ"
    \\msgid "Spice"
    \\msgstr "Gewürz"
    \\
    \\#. fingerprint: 490bce90
    \\msgctxt "GDS7F"
    \\msgid "hare"
    \\msgid_plural "hares"
    \\msgstr[0] "Hase"
    \\msgstr[1] "Hasen"
    \\
    \\msgctxt "item.Tide.high"
    \\msgid "high"
    \\msgstr "Flut"
    \\
    \\msgctxt "item.Tide.low"
    \\msgid "low"
    \\msgstr "Ebbe"
    \\
;

/// `text` with each of `changes`, which it has once.
pub fn changed(arena: Allocator, text: []const u8, changes: []const [2][]const u8) ![]const u8 {
    assert(changes.len > 0);
    var result = text;
    for (changes) |change| {
        try testing.expectEqual(1, std.mem.count(u8, result, change[0]));
        result = try std.mem.replaceOwned(u8, arena, result, change[0], change[1]);
    }
    return result;
}
