//! `linked_image.load`'s faults: each section's records, the story they make and its
//! structure tables, set to wrong words one at a time, each give their named fault. Two fuzz
//! targets load any bytes and mutated images: a fault, or the story the bytes now hold.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const line_lock = @import("line_lock.zig");
const line_testing = @import("line_testing.zig");
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_line_ids = @import("story_line_ids.zig");
const story_link = @import("story_link.zig");
const story_linked = @import("story_linked.zig");
const story_templates = @import("story_templates.zig");
const unit_tables = @import("unit_tables.zig");
const unit_instructions = @import("unit_instructions.zig");
const core = @import("core");
const linked_image = @import("linked_image.zig");
const story_dump_linked = @import("story_dump_linked.zig");
const sample_testing = @import("sample_testing.zig");

const Entry = story_files.Entry;
const Section = linked_image.Section;
const Table = unit_tables.Table;
const Target = core.code.Target;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    power: int,
    \\}
;

const cards =
    \\{
    \\    "moth": .{ .power = 1 },
    \\    "adder": .{ .power = 2 },
    \\}
;

const script =
    \\# title: T
    \\/// A note.
    \\enum Tide: .low, .high
    \\var coins = 0
    \\var tide = .low
    \\var power = cards.moth.power
    \\function double(n: int) = n * 2
    \\function pick(x)
    \\    if x: 1
    \\    else: 2
    \\end function
    \\extern routine r(y)
    \\actor gate "Gate"
    \\on enter(gate): a
    \\area a
    \\    var v = 1
    \\    cue c once
    \\        needs coins > 0
    \\        ask
    \\            do ? A
    \\                wants coins > 1
    \\        end ask
    \\        do d ? D
    \\        with s
    \\    end cue
    \\    cue s side
    \\    end cue
    \\end area
    \\character m
    \\    | M
    \\    actor "M"
    \\    on talk: a
    \\    cue t side
    \\    end cue
    \\end character
    \\area b
    \\    cue e
    \\        m:
    \\            | Hi {coins} {if true: x / y}
    \\        with m.t
    \\    end cue
    \\end area
    \\var twice = double(3)
    \\function last(t: .Tide) = 1
    \\
;

const entries = [_]Entry{
    .{ .path = "cards.ziggy", .bytes = cards },
    .{ .path = "cards.ziggy-schema", .bytes = cards_schema },
    .{ .path = "story.krt", .bytes = script },
};

/// The fault story with a tag schema.
const entries_tagged = entries ++ [_]Entry{
    .{ .path = "tags.ziggy-schema", .bytes = "$ = Tags\n\nstruct Tags {\n    title: bytes,\n}\n" },
};

const entries_named = entries ++ [_]Entry{
    .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"de\", \"en\", \"pt_PT\"] }\n" },
    .{ .path = "story.ziggy-schema", .bytes = story_templates.manifest.schema },
};

/// The fault story's image, in `arena`.
fn image_of(arena: std.mem.Allocator) ![]u8 {
    return image_from(arena, &entries);
}

fn image_from(arena: std.mem.Allocator, story_entries: []const Entry) ![]u8 {
    const import_bytes = story_import.memory_bytes(story_entries);
    const import_memory = try arena.alignedAlloc(u8, alignment, @intCast(import_bytes));
    var imported = story_import.import(story_entries, import_memory);
    const link_bytes = story_link.memory_bytes(&imported);
    const link_memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
    const linking = story_link.link(&imported, link_memory);
    const linked = &(linking.story orelse return error.TestUnexpectedResult);
    var image: std.Io.Writer.Allocating = .init(arena);
    try linked_image.write(linked, &image.writer);
    return image.written();
}

var load_memory: [1024 * 1024]u8 align(memory_carver.alignment_max) = undefined;

fn load(bytes: []const u8) linked_image.Fault!story_linked.Linked {
    const memory_bytes = try linked_image.load_memory_bytes(bytes);
    assert(memory_bytes <= load_memory.len);
    return linked_image.load(bytes, load_memory[0..@intCast(memory_bytes)]);
}

const header_bytes = 24;
const entry_bytes = 8;

fn get_word(image: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, image[offset..][0..4], .little);
}

fn put_word(image: []u8, offset: usize, value: u32) void {
    std.mem.writeInt(u32, image[offset..][0..4], value, .little);
}

const Where = union(enum) {
    section: Section,
    table: Table,

    fn position(where: Where) u32 {
        return switch (where) {
            .section => |section| @backingInt(section),
            .table => |table| @as(u32, linked_image.base_sections_count) + @backingInt(table),
        };
    }
};

fn element_bytes_of(image: []const u8, position: u32) u32 {
    return get_word(image, header_bytes + position * entry_bytes);
}

fn count_of(image: []const u8, position: u32) u32 {
    return get_word(image, header_bytes + position * entry_bytes + 4);
}

/// Where section `position` starts in `image`.
fn section_start(image: []const u8, position: u32) usize {
    var at: usize = header_bytes + linked_image.sections_count * entry_bytes;
    for (0..position) |before| {
        const position_before: u32 = @intCast(before);
        const length = element_bytes_of(image, position_before) * count_of(image, position_before);
        at += std.mem.alignForward(usize, length, linked_image.section_alignment);
    }
    return at;
}

/// Where record `record` of `where` starts in `image`.
fn record_start(image: []const u8, where: Where, record: u32) usize {
    const position = where.position();
    assert(record < count_of(image, position));
    return section_start(image, position) + record * element_bytes_of(image, position);
}

/// Word `word` of record `record`, set to `value`; a byte for a section of bytes.
const Case = struct { where: Where, record: u32, word: u32 = 0, value: u32 };

/// Each case's word, set to its value, is `fault`.
fn expect_faults(image: []const u8, cases: []const Case, fault: linked_image.Fault) !void {
    var fresh_buffer: [64 * 1024]u8 = undefined;
    const fresh = fresh_buffer[0..image.len];
    for (cases) |case| {
        @memcpy(fresh, image);
        const at = record_start(image, case.where, case.record) + case.word * 4;
        if (element_bytes_of(image, case.where.position()) == 1) {
            fresh[at] = @intCast(case.value);
        } else {
            put_word(fresh, at, case.value);
        }
        testing.expectError(fault, load(fresh)) catch |failure| {
            std.debug.print("case {any}\n", .{case});
            return failure;
        };
    }
}

/// `image` with section `position` cut or grown, by zeros, to `count` elements.
fn resized(arena: std.mem.Allocator, image: []const u8, position: u32, count: u32) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    const table_end = header_bytes + linked_image.sections_count * entry_bytes;
    try out.appendSlice(arena, image[0..table_end]);
    put_word(out.items, header_bytes + position * entry_bytes + 4, count);
    for (0..linked_image.sections_count) |index| {
        const at = section_start(image, @intCast(index));
        const element_bytes = element_bytes_of(image, @intCast(index));
        const old_length = element_bytes * count_of(image, @intCast(index));
        const new_count = if (index == position) count else count_of(image, @intCast(index));
        const length = element_bytes * new_count;
        try out.appendSlice(arena, image[at..][0..@min(old_length, length)]);
        try out.appendNTimes(arena, 0, length - @min(old_length, length));
        const aligned = std.mem.alignForward(usize, length, linked_image.section_alignment);
        const padding = aligned - length;
        try out.appendNTimes(arena, 0, padding);
    }
    return out.items;
}

fn word_of(kind: Target.Kind, index: u32) u32 {
    return @bitCast(Target.of(kind, index));
}

const none = 0xffff_ffff;

test "the fault story loads, and gives its image back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const image = try image_of(arena_state.allocator());
    const linked = try load(image);
    var again: std.Io.Writer.Allocating = .init(arena_state.allocator());
    try linked_image.write(&linked, &again.writer);
    try testing.expectEqualSlices(u8, image, again.written());
    try testing.expectEqual(@as(usize, 1), linked.documents.keyed_maps.len);
    try testing.expectEqual(@as(usize, 1), linked.paths.len);
}

test "the header's and layout's faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try image_of(arena);
    try testing.expectError(error.NotALinkedImage, load(""));
    try testing.expectError(error.NotALinkedImage, load(image[0 .. header_bytes - 1]));
    const fresh = try arena.dupe(u8, image);
    const words = [_]struct { u32, u32, linked_image.Fault }{
        .{ 0, 0x4e554b, error.NotALinkedImage },
        .{ 8, linked_image.format_version + 1, error.UnsupportedFormatVersion },
        .{ 12, 0x0403_0201, error.UnsupportedEndianness },
        .{ 16, linked_image.sections_count + 1, error.SectionLayoutMismatch },
        .{ 20, 1, error.SectionLayoutMismatch },
        // The first section's element size.
        .{ header_bytes, 2, error.SectionLayoutMismatch },
    };
    for (words) |case| {
        @memcpy(fresh, image);
        put_word(fresh, case[0], case[1]);
        try testing.expectError(case[2], load(fresh));
    }
    try testing.expectError(error.ImageTruncated, load(image[0 .. header_bytes + 8]));
    try testing.expectError(error.ImageTruncated, load(image[0 .. image.len - 8]));
    const zeros: [8]u8 = @splat(0);
    const longer = try std.mem.concat(arena, u8, &.{ image, &zeros });
    try testing.expectError(error.ImageTruncated, load(longer));
    // A section whose length isn't a multiple of 8 has padding.
    @memcpy(fresh, image);
    const position: u32 = for (0..linked_image.sections_count) |index| {
        const length = element_bytes_of(image, @intCast(index)) * count_of(image, @intCast(index));
        if (length % linked_image.section_alignment != 0) break @intCast(index);
    } else unreachable;
    const length = element_bytes_of(image, position) * count_of(image, position);
    fresh[section_start(image, position) + length] = 1;
    try testing.expectError(error.InvalidPadding, load(fresh));
}

test "the counts' faults: limits, and a target for each reference" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try image_of(arena);
    const references = count_of(image, @backingInt(Section.references));
    const cases = [_]struct { Where, u32 }{
        .{ .{ .section = .targets }, references - 1 },
        .{ .{ .section = .string_ends }, 0 },
        .{ .{ .section = .files }, 0 },
        .{ .{ .section = .folders }, 0 },
        .{ .{ .section = .data_files }, core.limits.data_files_per_story_max + 1 },
        .{ .{ .section = .keyed_maps }, core.limits.enums_max + 1 },
        .{ .{ .section = .path_steps }, count_of(image, @backingInt(Section.reference_names)) + 1 },
        .{ .{ .section = .variable_kinds }, count_of(image, Where.position(.{
            .table = .variables,
        })) + 1 },
        .{ .{ .section = .function_kinds }, count_of(image, Where.position(.{
            .table = .functions,
        })) + 1 },
        .{ .{ .section = .parameter_types }, 1 },
        .{ .{ .table = .variables }, core.limits.variables_max + 1 },
        .{ .{ .table = .areas }, core.limits.areas_per_story_max + 1 },
        .{ .{ .table = .actors }, core.limits.actors_max + 1 },
        .{ .{ .section = .start_area }, 2 },
        .{ .{ .section = .tag_schema }, 2 },
        .{ .{ .section = .languages }, core.limits.languages_max + 1 },
    };
    for (cases) |case| {
        const bytes = try resized(arena, image, case[0].position(), case[1]);
        testing.expectError(error.InvalidCount, load(bytes)) catch |failure| {
            std.debug.print("case {any}\n", .{case});
            return failure;
        };
    }
}

/// The first record of `section` whose word `word` is or isn't `value`.
fn find_record(image: []const u8, section: Section, word: u32, value: u32, equal: bool) u32 {
    const where: Where = .{ .section = section };
    for (0..count_of(image, where.position())) |record| {
        const at = record_start(image, where, @intCast(record)) + word * 4;
        if ((get_word(image, at) == value) == equal) return @intCast(record);
    }
    unreachable;
}

test "the strings', files', folders' and declarations' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const image = try image_of(arena_state.allocator());
    const strings = count_of(image, @backingInt(Section.string_ends));
    const full_string_slot = find_record(image, .string_slots, 0, 0, false);
    try expect_faults(image, &.{
        .{ .where = .{ .section = .string_ends }, .record = 0, .value = 1 },
        .{ .where = .{ .section = .string_ends }, .record = strings - 1, .value = 0 },
        .{ .where = .{ .section = .string_bytes }, .record = 0, .value = 0xff }, // not UTF-8
        .{ .where = .{ .section = .string_slots }, .record = full_string_slot, .value = 0 },
    }, error.InvalidStrings);
    // A file's words: path (start, count), kind, folder. Files: 0 the document, 1 the
    // schema, 2 the script.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .files }, .record = 0, .word = 0, .value = 1 },
        .{ .where = .{ .section = .files }, .record = 0, .word = 1, .value = 0 },
        .{ .where = .{ .section = .files }, .record = 0, .word = 2, .value = 3 },
        .{ .where = .{ .section = .files }, .record = 0, .word = 3, .value = 1 },
    }, error.InvalidFile);
    // A folder's words: name, parent, path (start, count).
    try expect_faults(image, &.{
        .{ .where = .{ .section = .folders }, .record = 0, .word = 0, .value = strings },
        .{ .where = .{ .section = .folders }, .record = 0, .word = 1, .value = 0 },
        .{ .where = .{ .section = .folders }, .record = 0, .word = 2, .value = 0 },
        .{ .where = .{ .section = .folders }, .record = 0, .word = 3, .value = 0 },
    }, error.InvalidFolder);
    // A declaration's words: kind, name, scope, folder, file, unit, line, column, origin.
    // Declarations: 0 Tide, 1 low, 3 coins.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 0, .value = 99 },
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 1, .value = strings },
        .{ .where = .{ .section = .declarations }, .record = 1, .word = 2, .value = 1 }, // itself
        .{ .where = .{ .section = .declarations }, .record = 1, .word = 2, .value = 3 }, // a var
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 2, .value = 0 },
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 3, .value = 1 },
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 4, .value = 3 },
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 4, .value = 0 }, // data
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 5, .value = none },
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 5, .value = 1 },
        .{ .where = .{ .section = .declarations }, .record = 0, .word = 8, .value = 3 },
    }, error.InvalidDeclaration);
}

test "the data files', name slots', units' and positions' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try image_of(arena);
    const data_bytes = count_of(image, @backingInt(Section.data_bytes));
    // A data file's words: name, folder, document, schema, read, then the schema's bytes
    // (start, count) and the document's.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 0, .value = none },
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 1, .value = 1 },
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 2, .value = 1 }, // schema
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 3, .value = 2 }, // script
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 4, .value = 2 },
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 4, .value = 0 }, // bytes
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 6, .value = data_bytes + 1 },
        .{ .where = .{ .section = .data_files }, .record = 0, .word = 7, .value = data_bytes },
        // Its bytes no longer read: `{` and `/` become `!`.
        .{ .where = .{ .section = .data_bytes }, .record = 0, .value = '!' },
    }, error.InvalidData);
    // A slot's words: namespace, name, kind, index.
    const empty = find_record(image, .slots, 0, none, true);
    const full = find_record(image, .slots, 0, none, false);
    const declarations = count_of(image, @backingInt(Section.declarations));
    try expect_faults(image, &.{
        .{ .where = .{ .section = .slots }, .record = empty, .word = 1, .value = 0 },
        .{ .where = .{ .section = .slots }, .record = empty, .word = 3, .value = 0 },
        .{ .where = .{ .section = .slots }, .record = full, .word = 0, .value = none - 2 },
        .{ .where = .{ .section = .slots }, .record = full, .word = 1, .value = none },
        .{ .where = .{ .section = .slots }, .record = full, .word = 2, .value = 3 },
        .{ .where = .{ .section = .slots }, .record = full, .word = 3, .value = declarations },
        // Another name: the lookup from its hash no longer finds it.
        .{ .where = .{ .section = .slots }, .record = full, .word = 1, .value = 0 },
    }, error.InvalidSlot);
    const slots = count_of(image, @backingInt(Section.slots));
    const fewer = try resized(arena, image, @backingInt(Section.slots), slots - 1);
    try testing.expectError(error.InvalidSlot, load(fewer));
    // A unit's words: file, positions (start, count), references (start, count).
    try expect_faults(image, &.{
        .{ .where = .{ .section = .units }, .record = 0, .word = 0, .value = 0 }, // a document
        .{ .where = .{ .section = .units }, .record = 0, .word = 1, .value = 1 },
        .{ .where = .{ .section = .units }, .record = 0, .word = 2, .value = 1 },
        .{ .where = .{ .section = .units }, .record = 0, .word = 4, .value = 1 },
    }, error.InvalidUnit);
    // A position's words: offset, line, column.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .positions }, .record = 0, .word = 0, .value = none },
        .{ .where = .{ .section = .positions }, .record = 0, .word = 1, .value = 0 },
        .{ .where = .{ .section = .positions }, .record = 1, .word = 2, .value = 0 },
    }, error.InvalidPosition);
}

test "the tag schema's faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try image_from(arena, &entries_tagged);
    const linked = try load(image);
    try testing.expectEqual(@as(usize, 1), linked.documents.tag_schema.?.members.len);
    const data_bytes = count_of(image, @backingInt(Section.data_bytes));
    const start = get_word(image, record_start(image, .{ .section = .tag_schema }, 0));
    // Its words are its bytes' start and count.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .tag_schema }, .record = 0, .word = 0, .value = data_bytes },
        .{ .where = .{ .section = .tag_schema }, .record = 0, .word = 1, .value = data_bytes },
        .{ .where = .{ .section = .tag_schema }, .record = 0, .word = 1, .value = 0 },
        .{ .where = .{ .section = .data_bytes }, .record = start, .value = '!' },
    }, error.InvalidData);
    // The cards' schema reads, but its root is a map.
    const fresh = try arena.dupe(u8, image);
    const record = record_start(image, .{ .section = .tag_schema }, 0);
    put_word(fresh, record, 0);
    put_word(fresh, record + 4, cards_schema.len);
    try testing.expectError(error.InvalidData, load(fresh));
}

test "the languages' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try image_from(arena, &entries_named);
    const linked = try load(image);
    try testing.expectEqual(@as(usize, 3), linked.languages.len);
    try testing.expectEqual(try core.Language.find("de"), linked.source_language());
    try testing.expectEqualStrings("pt_PT", linked.languages[2].text());
    // A code's bytes: its text, then zeros.
    const languages: Where = .{ .section = .languages };
    const first: u32 = @intCast(record_start(image, languages, 0));
    const second: u32 = @intCast(record_start(image, languages, 1));
    const cases = [_]struct { u32, []const u8 }{
        .{ first, "x" }, // `xe`, which no language has
        .{ first, "D" }, // no code
        .{ first + 2, "_" }, // `de_`
        .{ first + 5, "x" }, // past the zero that ends it
        .{ first, "\x00" },
        .{ second, "de" }, // twice
    };
    for (cases) |case| {
        const fresh = try arena.dupe(u8, image);
        @memcpy(fresh[case[0]..][0..case[1].len], case[1]);
        try testing.expectError(error.InvalidLanguage, load(fresh));
    }
}

test "the line IDs' faults: a number past the last, an ID twice, and another count" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try image_from(arena, try line_testing.with_lock(arena, &entries, null));
    const linked = try load(image);
    const messages: u32 = @intCast(linked.tables.messages.len);
    try testing.expectEqual(messages, linked.line_ids.len);
    // The first message is the story's tag, which the story's schema doesn't mark.
    try testing.expectEqual(null, linked.line_id(0));
    const first = linked.line_ids[1];
    const second = linked.line_ids[2];
    try testing.expect(first < line_lock.Id.count and second < line_lock.Id.count);
    const line_ids: Where = .{ .section = .line_ids };
    try expect_faults(image, &.{
        .{ .where = line_ids, .record = 0, .value = line_lock.Id.count },
        .{ .where = line_ids, .record = 0, .value = story_line_ids.no_id - 1 },
        .{ .where = line_ids, .record = 0, .value = second },
        .{ .where = line_ids, .record = 1, .value = second },
        .{ .where = line_ids, .record = 2, .value = first },
    }, error.InvalidLineId);
    const position = @backingInt(Section.line_ids);
    for ([_]u32{ 1, messages - 1, messages + 1 }) |count| {
        const fresh = try resized(arena, image, position, count);
        try testing.expectError(error.InvalidCount, load(fresh));
    }
    // Without any it is the image of a story without a lock file.
    const without = try load(try resized(arena, image, position, 0));
    try testing.expectEqual(null, without.line_id(1));
}

test "the references', targets', paths', variable kinds' and keyed maps' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const image = try image_of(arena_state.allocator());
    // A reference's words: form, names (start, count), scope, detail, position.
    // References: 0 `.low`, 1 `cards.moth.power`, 4 `gate`, 12 the speaker `m`.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .references }, .record = 0, .word = 0, .value = 99 },
        .{ .where = .{ .section = .references }, .record = 0, .word = 1, .value = 1 },
        .{ .where = .{ .section = .references }, .record = 1, .word = 2, .value = 99 },
        .{ .where = .{ .section = .references }, .record = 0, .word = 3, .value = 0 }, // an enum
        .{ .where = .{ .section = .references }, .record = 0, .word = 4, .value = 1 },
        .{ .where = .{ .section = .references }, .record = 0, .word = 5, .value = none },
        .{ .where = .{ .section = .reference_names }, .record = 0, .value = none },
    }, error.InvalidReference);
    try expect_faults(image, &.{
        .{ .where = .{ .section = .targets }, .record = 0, .value = none }, // no such kind
        .{ .where = .{ .section = .targets }, .record = 4, .value = word_of(.actor, 99) },
        .{ .where = .{ .section = .targets }, .record = 0, .value = word_of(.item, 0) }, // enum
        .{ .where = .{ .section = .targets }, .record = 12, .value = word_of(.variable, 0) },
        // Reference 7 reads `coins`; option 0 is unnamed.
        .{ .where = .{ .section = .targets }, .record = 7, .value = word_of(.option, 0) },
        .{ .where = .{ .section = .targets }, .record = 0, .value = word_of(.path, 1) },
    }, error.InvalidTarget);
    // A path's words: start, steps (start, count), data file, type, node, the marker's kind
    // and limit, its name (start, count), and its start.
    const data_bytes = count_of(image, @backingInt(Section.data_bytes));
    try expect_faults(image, &.{
        .{ .where = .{ .section = .paths }, .record = 0, .word = 0, .value = none },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 0, .value = word_of(.path, 0) },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 0, .value = word_of(.cue, 9) },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 2, .value = 99 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 3, .value = 1 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 3, .value = none },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 4, .value = 99 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 5, .value = 99 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 6, .value = 99 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 8, .value = 1 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 9, .value = data_bytes + 1 },
        .{ .where = .{ .section = .paths }, .record = 0, .word = 10, .value = data_bytes },
        .{ .where = .{ .section = .path_steps }, .record = 0, .value = none },
    }, error.InvalidPath);
    // A variable's and a function's kind are a byte.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .variable_kinds }, .record = 0, .value = 200 },
        .{ .where = .{ .section = .function_kinds }, .record = 0, .value = 8 },
    }, error.InvalidVariableKind);
    // A parameter type's words: kind, enum declaration, range. Declaration 3 is `coins`, 7
    // `n: int`, and the last `t: .Tide`.
    const types: Where = .{ .section = .parameter_types };
    const typed = count_of(image, types.position()) - 1;
    try expect_faults(image, &.{
        .{ .where = types, .record = 7, .word = 0, .value = 200 },
        .{ .where = types, .record = 7, .word = 0, .value = 6 }, // a plural
        .{ .where = types, .record = 7, .word = 0, .value = 5 }, // a set of no enum
        .{ .where = types, .record = 7, .word = 1, .value = 0 }, // an int of an enum
        .{ .where = types, .record = 3, .word = 0, .value = 1 }, // a variable
        .{ .where = types, .record = typed, .word = 1, .value = 3 }, // of `coins`
        .{ .where = types, .record = typed, .word = 1, .value = 9999 },
        .{ .where = types, .record = typed, .word = 2, .value = 0 }, // an item in a range
    }, error.InvalidParameterType);
    // A keyed map's words: enum declaration, data file, entry type. Declaration 3: coins.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .keyed_maps }, .record = 0, .word = 0, .value = 3 },
        .{ .where = .{ .section = .keyed_maps }, .record = 0, .word = 0, .value = none },
        .{ .where = .{ .section = .keyed_maps }, .record = 0, .word = 1, .value = 1 },
        .{ .where = .{ .section = .keyed_maps }, .record = 0, .word = 2, .value = 99 },
    }, error.InvalidKeyedMap);
    // A state entry's words: kind, record. Entry 1 made entry 0 is a duplicate.
    const state_order: Where = .{ .section = .state_order };
    const first = record_start(image, state_order, 0);
    const first_kind = get_word(image, first);
    const first_record = get_word(image, first + 4);
    const second = record_start(image, state_order, 1);
    var twice_buffer: [64 * 1024]u8 = undefined;
    const twice = twice_buffer[0..image.len];
    @memcpy(twice, image);
    put_word(twice, second, first_kind);
    put_word(twice, second + 4, first_record);
    try testing.expectError(error.InvalidStateOrder, load(twice));
    try expect_faults(image, &.{
        .{ .where = state_order, .record = 0, .word = 0, .value = 5 },
        .{ .where = state_order, .record = 0, .word = 1, .value = 9999 },
    }, error.InvalidStateOrder);
    // The start area is an area's record.
    try expect_faults(image, &.{
        .{ .where = .{ .section = .start_area }, .record = 0, .value = 9999 },
    }, error.InvalidTarget);
}

test "each structure table's faults, as a unit's load finds them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const image = try image_of(arena_state.allocator());
    // Declarations: 0 Tide, 3 coins, 6 double, 10 r. Each record's first word is its
    // declaration, or its position or kind where it has none.
    const cases = [_]struct { Table, u32, u32, linked_image.Fault }{
        .{ .variables, 0, 0, error.InvalidVariable },
        .{ .enums, 0, 3, error.InvalidEnum },
        .{ .items, 0, 0, error.InvalidItem },
        .{ .functions, 0, 10, error.InvalidFunction },
        .{ .arms, 0, 9999, error.InvalidArm },
        .{ .routines, 0, 6, error.InvalidRoutine },
        .{ .cues, 0, 3, error.InvalidCue },
        .{ .options, 1, 3, error.InvalidOption },
        .{ .asks, 0, 9999, error.InvalidAsk },
        .{ .offers, 0, 99, error.InvalidOffer },
        .{ .conditions, 0, 9999, error.InvalidCondition },
        .{ .areas, 0, 3, error.InvalidArea },
        .{ .characters, 0, 3, error.InvalidCharacter },
        .{ .actors, 0, 3, error.InvalidActor },
        .{ .answers, 0, 3, error.InvalidAnswer },
        .{ .answer_areas, 0, 9999, error.InvalidAnswer },
        .{ .story_tags, 0, 9999, error.InvalidStoryTag },
        .{ .story_notes, 0, 9999, error.InvalidStoryNote },
        .{ .messages, 0, 99, error.InvalidMessage },
        .{ .message_pieces, 0, 99, error.InvalidMessage },
        .{ .code_opcodes, 0, 0xff, error.InvalidCode },
    };
    for (cases) |case| {
        const table, const record, const value, const fault = case;
        try expect_faults(image, &.{
            .{ .where = .{ .table = table }, .record = record, .value = value },
        }, fault);
    }
    // An operand that names a target: of no kind, out of range, or of a kind no reference
    // its opcode takes names (a `load` of a folder).
    const opcodes: Where = .{ .table = .code_opcodes };
    const operands: Where = .{ .table = .code_operands };
    const load_coins = for (0..count_of(image, operands.position())) |index| {
        const opcode = image[record_start(image, opcodes, @intCast(index))];
        const operand = get_word(image, record_start(image, operands, @intCast(index)));
        const load_opcode = @backingInt(unit_instructions.Opcode.load);
        if (opcode == load_opcode and operand == word_of(.variable, 0)) {
            break @as(u32, @intCast(index));
        }
    } else unreachable;
    try expect_faults(image, &.{
        .{ .where = operands, .record = load_coins, .value = none },
        .{ .where = operands, .record = load_coins, .value = word_of(.variable, 99) },
        .{ .where = operands, .record = load_coins, .value = word_of(.folder, 0) },
    }, error.InvalidCode);
}

var fuzz_image_buffer: [64 * 1024 + sample_testing.mutations_max]u8 = undefined;
var fuzz_image_length: usize = 0;
var rewritten_buffer: [64 * 1024 + sample_testing.mutations_max]u8 = undefined;
var dump_buffer: [256 * 1024]u8 = undefined;

/// The fault story's image, linked once: it has data, a path, a keyed map, a tag schema and
/// line IDs.
fn fuzz_image() ![]const u8 {
    if (fuzz_image_length == 0) {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const locked = try line_testing.with_lock(arena, &entries_tagged, null);
        const image = try image_from(arena, locked);
        assert(image.len + sample_testing.mutations_max <= fuzz_image_buffer.len);
        @memcpy(fuzz_image_buffer[0..image.len], image);
        fuzz_image_length = image.len;
    }
    return fuzz_image_buffer[0..fuzz_image_length];
}

/// `bytes` load as a named fault, or as a story that dumps and whose image they are. A
/// story that needs more memory than the test has is skipped, not a fault.
fn expect_fault_or_same(bytes: []const u8) !void {
    const memory_bytes = linked_image.load_memory_bytes(bytes) catch return;
    if (memory_bytes > load_memory.len) return;
    const linked = linked_image.load(bytes, load_memory[0..@intCast(memory_bytes)]) catch |fault| {
        // Any fault is fine; a crash or a wrong story is not.
        core.maybe(fault == error.InvalidStrings);
        return;
    };
    var writer: std.Io.Writer = .fixed(&rewritten_buffer);
    try linked_image.write(&linked, &writer);
    try testing.expectEqualSlices(u8, bytes, writer.buffered());
    // The dump reads every index: it may run out of room, but never out of range.
    var dump: std.Io.Writer = .fixed(&dump_buffer);
    story_dump_linked.write(&linked, &dump) catch |failure| {
        assert(failure == error.WriteFailed);
    };
}

var mutated_buffer: [64 * 1024 + sample_testing.mutations_max]u8 = undefined;

/// The fault story's image with a few bytes set, inserted or deleted.
fn load_mutated(_: void, smith: *testing.Smith) anyerror!void {
    const image = try fuzz_image();
    @memcpy(mutated_buffer[0..image.len], image);
    const length = sample_testing.mutate(smith, &mutated_buffer, image.len);
    try expect_fault_or_same(mutated_buffer[0..length]);
}

test "fuzz: a mutated image loads as a named fault or as the story it now holds" {
    try testing.fuzz({}, load_mutated, .{ .corpus = &.{ "", "\x05\x00\x01", "abcdefgh" } });
}

/// Any bytes, a valid magic or not.
fn load_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [4096]u8 = undefined;
    const bytes = input[0..smith.slice(&input)];
    try expect_fault_or_same(bytes);
}

test "fuzz: any bytes load as a named fault or a story whose image they are" {
    try testing.fuzz({}, load_any, .{ .corpus = &.{ "", "KREATEST", "KREATEST\x01\x00\x00\x00" } });
}

test "the fault story's image, unchanged, loads as itself in the fuzz targets' check" {
    try expect_fault_or_same(try fuzz_image());
}

test "an image with any word set to none, or any byte changed, is a fault or a story" {
    const image = try fuzz_image();
    const fresh = mutated_buffer[0..image.len];
    @memcpy(fresh, image);
    var at: usize = 0;
    while (at + 4 <= image.len) : (at += 4) {
        put_word(fresh, at, none);
        try expect_fault_or_same(fresh);
        @memcpy(fresh[at..][0..4], image[at..][0..4]);
    }
    for (fresh, image) |*byte, before| {
        byte.* = before ^ 1;
        try expect_fault_or_same(fresh);
        byte.* = before;
    }
}
