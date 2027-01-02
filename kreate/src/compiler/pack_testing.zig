//! What the tests of language packs share: a story of a few files with its catalogs, its packs
//! as bytes, and a pack's lines as text.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const catalog = @import("catalog.zig");
const language_packs = @import("language_packs.zig");
const line_lock = @import("line_lock.zig");
const line_testing = @import("line_testing.zig");
const linked_image = @import("linked_image.zig");
const memory_carver = @import("memory_carver.zig");
const pack_image = @import("pack_image.zig");
const po = @import("po.zig");
const printed_items = @import("printed_items.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_templates = @import("story_templates.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_lines = @import("unit_lines.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Linked = story_linked.Linked;
const Remark = language_packs.Remark;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// A story that prints of each kind of text: a plural, a variation, a value of data, an item,
/// a tag that is translated, and texts of data; and a data file that a language may have of
/// its own.
pub const files = [_]Entry{
    .{ .path = "story.krt", .bytes =
    \\var coins = 3
    \\enum Tide: .low, .high
    \\var tide = .low
    \\
    \\character gull
    \\    | The gull
    \\end character
    \\
    \\area pier
    \\cue ferry
    \\    | {coins} {@plural(coins): coin / coins}.
    \\    | The gull {@cycle: cries / laughs} and {@once: flies / dives}.
    \\    # tip: Buy it
    \\    | A {wares.hare_name} of {coins} coins.
    \\    | It is {tide}.
    \\    do ? Leave
    \\end cue
    \\end area
    \\
    },
    .{ .path = "tags.ziggy-schema", .bytes = "$ = Tags\nstruct Tags {\n" ++
        "    /// kreate: text\n    tip: ?bytes,\n}\n" },
    .{ .path = "wares.ziggy-schema", .bytes =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: text 9
    \\    sign: bytes,
    \\    /// kreate: plural
    \\    hare: []bytes,
    \\    hare_name: bytes,
    \\    the_hare: bytes,
    \\}
    \\
    },
    .{ .path = "wares.ziggy", .bytes =
    \\.sign = "Spice",
    \\.hare = ["hare", "hares"],
    \\.hare_name = "hare",
    \\.the_hare = "the hare",
    \\
    },
    .{ .path = "words.ziggy-schema", .bytes = "$ = Words\nstruct Words {\n" ++
        "    /// kreate: item Tide\n    tide: any,\n    of: []bytes,\n}\n" },
    .{ .path = "words.ziggy", .bytes = ".tide = .low,\n.of = [\"of\"],\n" },
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"de_AT\", \"ja\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
};

/// A text of the story and its forms in another language.
pub const Pair = struct { []const u8, []const []const u8 };

pub const german = [_]Pair{
    .{ "The gull", &.{"Die Möwe"} },
    .{ "{coins} coin.", &.{ "{coins} Münze.", "{coins} Münzen." } },
    .{
        "The gull {@cycle: cries / laughs} and {@once: flies / dives}.",
        &.{"Es {@once: fliegt / taucht} und {@cycle: schreit / lacht} die Möwe."},
    },
    .{ "Buy it", &.{"Kauf es"} },
    .{
        "A {wares.hare_name} of {coins} coins.",
        &.{"{wares.the_hare} zu {coins}{if coins > 2:  gut / } Münzen."},
    },
    .{ "It is {tide}.", &.{"Es ist {tide}."} },
    .{ "Leave", &.{"Gehen{if wares.hare_name == \"Hase\": !}"} },
    .{ "Spice", &.{"Gewürz"} },
    .{ "hare", &.{ "Hase", "Hasen" } },
    .{ "high", &.{"Flut"} },
    .{ "low", &.{"Ebbe"} },
};

pub const austrian = [_]Pair{
    .{ "Leave", &.{"Pfiat di"} },
    .{ "Spice", &.{"Gwürz"} },
};

/// What German has over the story's `words.ziggy`, at `words_path`.
pub const german_words = ".of = [\"von\", \"vom\"],\n";
pub const words_path = "l10n/de/words.ziggy";

pub const Fixture = struct {
    arena: Allocator,
    /// With the lock file.
    entries: []const Entry,
    linked: *const Linked,
    listed: []const story_files.File,
    catalogs: std.ArrayList(Entry) = .empty,
    remarks: std.ArrayList(Remark) = .empty,

    pub fn init(arena: Allocator) !Fixture {
        return init_files(arena, &files);
    }

    /// The fixture of a story of `own` files, whose manifest names its languages.
    pub fn init_files(arena: Allocator, own: []const Entry) !Fixture {
        const entries = try line_testing.with_lock(arena, own, null);
        const story = try line_testing.story_of(arena, entries);
        return .{
            .arena = arena,
            .entries = entries,
            .linked = story.units.linked,
            .listed = story.files,
        };
    }

    /// Adds the catalog of `code` with `pairs`. A pair's text is a line's, or a plural's
    /// first; one the story hasn't is an older text of `Leave`.
    pub fn translate(fixture: *Fixture, code: []const u8, pairs: []const Pair) !void {
        const arena = fixture.arena;
        const story = try line_testing.story_of(arena, fixture.entries);
        var diagnostic: kreate_data.Diagnostic = .{};
        const lock = try line_lock.read(arena, line_testing.lock_of(fixture.entries), &diagnostic);
        const found = try unit_lines.of(arena, story.units.list, &lock);
        const lines = try arena.alloc(*const line_lock.Line, found.len);
        for (lines, found) |*line, maybe_line| line.* = maybe_line.?;
        const printed = try printed_items.collect(arena, &story.units);
        const target: catalog.Target = .{ .code = code, .language = try .find(code) };
        const merged = try catalog.merge(arena, &.{
            .units = &story.units,
            .lines = lines,
            .items = printed.items,
        }, &target, &.{});
        const templates = try arena.dupe(po.Entry, merged.entries);
        assert(templates[0].is_header() and templates.len > pairs.len);
        for (pairs) |pair| {
            const text, const forms = pair;
            const template = for (templates[1..]) |*template| {
                if (std.mem.eql(u8, template.source.text, text)) break template;
            } else stale: {
                for (templates[1..]) |*template| {
                    if (!std.mem.eql(u8, template.source.text, "Leave")) continue;
                    template.source.text = text;
                    break :stale template;
                }
                std.debug.print("the story has no text '{s}'\n", .{text});
                return error.TestUnexpectedResult;
            };
            template.forms = forms;
        }
        var written: std.Io.Writer.Allocating = .init(arena);
        try po.write(templates, &written.writer);
        try fixture.add_catalog(try target.path(arena), written.written());
    }

    pub fn add_catalog(fixture: *Fixture, path: []const u8, bytes: []const u8) !void {
        assert(path.len > 0);
        try fixture.catalogs.append(fixture.arena, .{ .path = path, .bytes = bytes });
    }

    /// The bytes of the pack of `code`.
    pub fn pack_bytes(fixture: *Fixture, code: []const u8) ![]u8 {
        const arena = fixture.arena;
        const story: language_packs.Story = .{
            .files = fixture.listed,
            .linked = fixture.linked,
            .lock = line_testing.lock_of(fixture.entries),
            .entries = fixture.catalogs.items,
        };
        const gpa = std.testing.allocator;
        var builder: language_packs.Builder = try .init(gpa, arena, &story, &fixture.remarks);
        const place = for (fixture.linked.languages, 0..) |*own, index| {
            if (std.mem.eql(u8, own.text(), code)) break index;
        } else unreachable;
        const parts = try builder.pack(@intCast(place));
        const bytes = try arena.alloc(u8, @intCast(pack_image.image_bytes(&parts)));
        var writer: std.Io.Writer = .fixed(bytes);
        try pack_image.write(&parts, &writer);
        assert(writer.end == bytes.len);
        return bytes;
    }

    /// The pack `bytes` of the fixture's story, in memory of its own.
    pub fn load(fixture: *Fixture, bytes: []const u8) !pack_image.Pack {
        const size = try pack_image.load_memory_bytes(fixture.linked, bytes);
        const counts: linked_image.PackedCounts = .of(fixture.linked);
        assert(size == try pack_image.load_memory_bytes_by(&counts, bytes));
        const memory = try fixture.arena.alignedAlloc(u8, alignment, @intCast(size));
        return pack_image.load(fixture.linked, bytes, memory);
    }
};

/// Writes each line of `pack`, its language and its pieces, a value as its instructions.
pub fn write_lines(pack: *const pack_image.Pack, writer: *std.Io.Writer) !void {
    const linked = &pack.linked;
    for (linked.tables.messages, pack.parts.lines) |message, line| {
        const language = if (line.language == pack_image.none)
            "-"
        else
            pack.parts.languages[line.language].text();
        try writer.print("{s}: ", .{language});
        const range = message.pieces;
        for (linked.tables.message_pieces[range.start..][0..range.count]) |piece| {
            switch (piece.kind_of()) {
                .text => try writer.writeAll(linked.strings.get(piece.text)),
                .value, .form_if, .form_builtin => {
                    try writer.writeAll("{");
                    if (piece.site != pack_image.none) try writer.print("site {d}", .{piece.site});
                    try write_code(linked, piece.code, writer);
                    if (piece.kind_of() != .value) try writer.writeAll(":");
                },
                .separator => try writer.writeAll("/"),
                .close => try writer.writeAll("}"),
                .glue => try writer.writeAll("\\"),
                .broken => unreachable,
            }
        }
        try writer.writeAll("\n");
    }
}

fn write_code(linked: *const Linked, code: anytype, writer: *std.Io.Writer) !void {
    const tables = &linked.tables;
    for (code.start..code.start + code.count) |index| {
        const opcode: unit_instructions.Opcode =
            @fromBackingInt(@intCast(tables.code_opcodes[index]));
        const operand = tables.code_operands[index];
        if (index > code.start) try writer.writeAll(", ");
        try writer.print("{t}", .{opcode});
        switch (unit_instructions.operand_kind(opcode)) {
            .reference => {
                const target: core.code.Target = @bitCast(operand);
                if (target.kind == .variable) {
                    const declaration = tables.variables[target.index].declaration.to_int();
                    const name = linked.tree.declarations[declaration].name;
                    try writer.print(" {s}", .{linked.strings.get(name)});
                    continue;
                }
                if (target.kind != .path) {
                    try writer.writeAll(" ");
                    try linked.write_target(writer, target);
                    continue;
                }
                const path = linked.paths[target.index];
                try writer.print(" {t}", .{path.start.kind});
                for (linked.path_steps[path.steps.start..][0..path.steps.count]) |step| {
                    try writer.print(".{s}", .{linked.strings.get(step)});
                }
            },
            .integer => try writer.print(" {d}", .{@as(i32, @bitCast(operand))}),
            .string => try writer.print(" \"{s}\"", .{
                linked.strings.get(@fromBackingInt(operand)),
            }),
            else => {},
        }
    }
}
