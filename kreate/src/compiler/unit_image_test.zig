//! unit_image.zig's tests: a unit round-trips through its bytes, and each `Fault` has a case.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const unit_module = @import("unit.zig");
const unit_image = @import("unit_image.zig");
const unit_testing = @import("unit_testing.zig");
const sample_testing = @import("sample_testing.zig");
const build_testing = @import("unit_build_testing.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_tables = unit_module.unit_tables;
const Unit = unit_module.Unit;

const source = unit_testing.hand_built_source;
const hand_built = unit_testing.hand_built;

var image_buffer: [64 * 1024]u8 = undefined;

fn image_of(unit: *const Unit) ![]u8 {
    var writer: std.Io.Writer = .fixed(&image_buffer);
    try unit_image.write(unit, &writer);
    const image = writer.buffered();
    assert(image.len == unit_image.image_bytes(unit));
    return image;
}

/// Loads `image` into the test storage. A source larger than the storage holds (a
/// mutated header) can't be loaded here: it is skipped, not a fault.
fn load(image: []const u8) (unit_image.Fault || error{SourceTooLargeForTest})!Unit {
    const source_bytes = try unit_image.source_bytes_of(image);
    if (source_bytes > unit_testing.source_bytes_max) return error.SourceTooLargeForTest;
    return unit_image.load(image, unit_testing.loaded.buffers(source_bytes));
}

test "a unit round-trips through its image, which is the same bytes each time" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    try testing.expectEqual(@as(usize, 0), image.len % 8);
    const loaded = try load(image);
    try unit_testing.expect_equal_units(&unit, &loaded);
    try testing.expectEqualStrings("market/market.krt", loaded.path_text());
    const trusted = try unit_image.load_trusted(image, unit_testing.loaded.buffers(source.len));
    try unit_testing.expect_equal_units(&unit, &trusted);

    var again: [64 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&again);
    try unit_image.write(&loaded, &writer);
    try testing.expectEqualSlices(u8, image, writer.buffered());
}

/// The header's fields, at their offsets (unit_image.Header).
const offset_magic = 0;
const offset_version = 8;
const offset_endianness = 12;
const offset_source_bytes = 24;
const offset_path = 28;
const offset_sections_count = 32;
const offset_diagnostics_dropped = 36;
const header_bytes = 40;
const entry_bytes = 8;

fn put_word(image: []u8, offset: usize, word: u32) void {
    std.mem.writeInt(u32, image[offset..][0..4], word, .little);
}

fn get_word(image: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, image[offset..][0..4], .little);
}

/// Where section `index`'s first byte is: after the header, the table and the sections
/// before it, each padded to 8.
fn section_start(image: []const u8, index: usize) usize {
    var at: usize = header_bytes + get_word(image, offset_sections_count) * entry_bytes;
    for (0..index) |before| {
        const entry = header_bytes + before * entry_bytes;
        const length = get_word(image, entry) * get_word(image, entry + 4);
        at += std.mem.alignForward(usize, length, 8);
    }
    return at;
}

test "the header's faults: magic, version, endianness, layout, size" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];

    try testing.expectError(error.NotAUnitImage, load(image[0..10]));
    @memcpy(fresh, image);
    fresh[offset_magic] = 'X';
    try testing.expectError(error.NotAUnitImage, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, offset_version, unit_image.format_version + 1);
    try testing.expectError(error.UnsupportedFormatVersion, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, offset_endianness, 0x0403_0201);
    try testing.expectError(error.UnsupportedEndianness, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, offset_sections_count, 2);
    try testing.expectError(error.SectionLayoutMismatch, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, header_bytes + 2 * entry_bytes, 13);
    try testing.expectError(error.SectionLayoutMismatch, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, offset_source_bytes, 2 * 1024 * 1024);
    try testing.expectError(error.InvalidSize, load(fresh));
}

test "a short or long image is truncated" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    try testing.expectError(error.ImageTruncated, load(image[0 .. header_bytes + 4]));
    try testing.expectError(error.ImageTruncated, load(image[0 .. image.len - 8]));
    const longer = image_buffer[0 .. image.len + 8];
    @memset(longer[image.len..], 0);
    try testing.expectError(error.ImageTruncated, load(longer));
}

test "a section longer than the source's size can need is an invalid size" {
    // 500 positions are fine for a 1000-byte source, not for an empty one.
    const long_source: [1000]u8 = @splat('x');
    const buffers = unit_testing.built.buffers(long_source.len);
    var builder: unit_module.Builder = try .init(buffers, "a.krt", &long_source);
    for (0..500) |_| _ = try builder.add_position(.{ .offset = 0, .line = 1, .column = 1 });
    const unit = builder.unit();
    const image = try image_of(&unit);
    try testing.expect(500 > unit_module.UnitLengths.of(0).positions);
    put_word(image, offset_source_bytes, 0);
    try testing.expectError(error.InvalidSize, load(image));
}

test "the strings' faults: ends, UTF-8, a duplicate" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];
    const bytes_at = section_start(image, 0);
    const ends_at = section_start(image, 1);

    @memcpy(fresh, image);
    put_word(fresh, ends_at, 1);
    try testing.expectError(error.InvalidStrings, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, ends_at + 8, 0);
    try testing.expectError(error.InvalidStrings, load(fresh));
    @memcpy(fresh, image);
    fresh[bytes_at] = 0xff;
    try testing.expectError(error.InvalidStrings, load(fresh));
    // "hare" spelled "moth": two equal strings.
    @memcpy(fresh, image);
    const hare = std.mem.indexOf(u8, fresh[bytes_at..], "hare").?;
    @memcpy(fresh[bytes_at + hare ..][0..4], "moth");
    try testing.expectError(error.InvalidStrings, load(fresh));
}

test "the path's and positions' faults" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];

    @memcpy(fresh, image);
    put_word(fresh, offset_path, 0xffff_ffff);
    try testing.expectError(error.InvalidPath, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, offset_path, 99);
    try testing.expectError(error.InvalidPath, load(fresh));
    @memcpy(fresh, image);
    put_word(fresh, offset_path, 0);
    try testing.expectError(error.InvalidPath, load(fresh));

    const positions_at = section_start(image, 2);
    @memcpy(fresh, image);
    put_word(fresh, positions_at + 4, 0);
    try testing.expectError(error.InvalidPosition, load(fresh));
}

test "padding must be zero" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];
    // The string bytes end before their section's padding.
    const string_bytes = get_word(image, header_bytes + 4);
    try testing.expect(string_bytes % 8 != 0);
    @memcpy(fresh, image);
    fresh[section_start(image, 0) + string_bytes] = 1;
    try testing.expectError(error.InvalidPadding, load(fresh));
}

test "the diagnostics' faults: code, position, message, order, dropped count" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];
    // Three diagnostics, 12 bytes each: the whole file's, then at offsets 0 and 16.
    const at: u32 = @intCast(section_start(image, 3));
    try testing.expectEqual(@as(u32, 3), get_word(image, header_bytes + 3 * entry_bytes + 4));
    const cases = [_]struct { offset: u32, word: u32 }{
        .{ .offset = at, .word = 99 }, // an unknown code
        .{ .offset = at + 12 + 4, .word = 7 }, // a position past the positions
        .{ .offset = at + 12 + 8, .word = 0 }, // the empty message
        .{ .offset = at + 12 + 8, .word = 99 }, // a message past the strings
        .{ .offset = at + 24 + 4, .word = 0xffff_ffff }, // the whole file's, after others
        .{ .offset = offset_diagnostics_dropped, .word = 1 }, // dropped, the section not full
    };
    for (cases) |case| {
        @memcpy(fresh, image);
        put_word(fresh, case.offset, case.word);
        try testing.expectError(error.InvalidDiagnostic, load(fresh));
    }
    // Out of source order: offset 16, then offset 0.
    @memcpy(fresh, image);
    put_word(fresh, at + 12 + 4, 1);
    put_word(fresh, at + 24 + 4, 0);
    try testing.expectError(error.InvalidDiagnostic, load(fresh));
}

test "the declarations' faults: kind, name, position, scope" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];
    // Two declarations, 28 bytes each: the area in the folder, then its cue.
    const at: u32 = @intCast(section_start(image, 4));
    try testing.expectEqual(@as(u32, 2), get_word(image, header_bytes + 4 * entry_bytes + 4));
    const cases = [_]struct { offset: u32, word: u32 }{
        .{ .offset = at, .word = 99 }, // an unknown kind
        .{ .offset = at + 4, .word = 99 }, // a name past the strings
        .{ .offset = at + 4, .word = 0xffff_ffff }, // no name
        .{ .offset = at + 12, .word = 99 }, // a position past the positions
        .{ .offset = at + 12, .word = 0xffff_ffff }, // no position
        .{ .offset = at + 16, .word = 1 }, // an area that is an int
        .{ .offset = at + 16, .word = 99 }, // an unknown type word
        .{ .offset = at + 20, .word = 0 }, // an area with a range
        .{ .offset = at + 24, .word = 0x8000_0000 }, // a range of one number
        .{ .offset = at + 28 + 8, .word = 1 }, // the cue in itself
        .{ .offset = at + 28 + 8, .word = 0xffff_ffff }, // a cue in the folder
        .{ .offset = at + 8, .word = 0 }, // the area in itself, and before it
        .{ .offset = at, .word = 2 }, // an item, not an area: no scope for the cue
    };
    for (cases) |case| {
        @memcpy(fresh, image);
        put_word(fresh, case.offset, case.word);
        try testing.expectError(error.InvalidDeclaration, load(fresh));
    }
}

/// The sections before the tables (unit_image.Section).
const base_sections = 7;

/// Where record `index` of `table` starts in `image`.
fn record_start(image: []const u8, table: unit_module.Table, index: u32) u32 {
    const position = base_sections + @as(u32, @backingInt(table));
    const entry = header_bytes + position * entry_bytes;
    assert(index < get_word(image, entry + 4));
    return @intCast(section_start(image, position) + index * get_word(image, entry));
}

const Case = struct { table: unit_module.Table, record: u32, word: u32, value: u32 };

/// Each case's word of its record, set to its value, is `fault`.
fn expect_table_faults(image: []const u8, cases: []const Case, fault: unit_image.Fault) !void {
    const fresh = image_buffer[image.len..][0..image.len];
    for (cases) |case| {
        @memcpy(fresh, image);
        put_word(fresh, record_start(image, case.table, case.record) + case.word * 4, case.value);
        testing.expectError(fault, load(fresh)) catch |failure| {
            std.debug.print("case {any}\n", .{case});
            return failure;
        };
    }
}

test "the variables', enums' and items' faults" {
    const tables_source = "enum Tide: .low = 1, .high\nenum Lamp: .dark\nvar t = .low\n";
    // Declarations: 0 Tide, 1 low, 2 high, 3 Lamp, 4 dark, 5 t.
    const unit = try build_testing.build("a.krt", tables_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    try expect_table_faults(image, &.{
        .{ .table = .variables, .record = 0, .word = 0, .value = 0 }, // an enum
        .{ .table = .variables, .record = 0, .word = 0, .value = 99 }, // past the declarations
        .{ .table = .variables, .record = 0, .word = 0, .value = 0xffff_ffff }, // none
    }, error.InvalidVariable);
    try expect_table_faults(image, &.{
        .{ .table = .enums, .record = 0, .word = 0, .value = 5 }, // a variable
        .{ .table = .enums, .record = 0, .word = 1, .value = 1 }, // not where the items start
        .{ .table = .enums, .record = 1, .word = 2, .value = 2 }, // past the items
        .{ .table = .enums, .record = 1, .word = 2, .value = 0 }, // an item no enum holds
    }, error.InvalidEnum);
    try expect_table_faults(image, &.{
        .{ .table = .items, .record = 0, .word = 0, .value = 3 }, // an enum
        .{ .table = .items, .record = 0, .word = 0, .value = 4 }, // an item of another enum
        .{ .table = .items, .record = 2, .word = 0, .value = 0xffff_ffff }, // none
    }, error.InvalidItem);
}

test "the functions', arms' and routines' faults" {
    const tables_source =
        \\function f(a, b) = a
        \\function g(x)
        \\    if x: 1
        \\    else: 2
        \\end function
        \\extern routine r(y) @wait
        \\
    ;
    // Declarations: 0 f, 1 a, 2 b, 3 g, 4 x, 5 r, 6 y.
    const unit = try build_testing.build("a.krt", tables_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    // A function's words: declaration, flags, parameters, value, then arms (start, count).
    try expect_table_faults(image, &.{
        .{ .table = .functions, .record = 0, .word = 0, .value = 5 }, // a routine
        .{ .table = .functions, .record = 0, .word = 1, .value = 8 }, // an unknown flag
        .{ .table = .functions, .record = 0, .word = 1, .value = 0 }, // parameters, no `( … )`
        .{ .table = .functions, .record = 0, .word = 2, .value = 3 }, // `g` as a parameter
        .{ .table = .functions, .record = 0, .word = 6, .value = 1 }, // arms without a table
        .{ .table = .functions, .record = 1, .word = 5, .value = 1 }, // not where arms start
        .{ .table = .functions, .record = 1, .word = 6, .value = 1 }, // an arm no table holds
        .{ .table = .functions, .record = 1, .word = 6, .value = 3 }, // past the arms
    }, error.InvalidFunction);
    try expect_table_faults(image, &.{
        .{ .table = .arms, .record = 0, .word = 0, .value = 999 }, // past the positions
    }, error.InvalidArm);
    try expect_table_faults(image, &.{
        .{ .table = .routines, .record = 0, .word = 0, .value = 0 }, // a function
        .{ .table = .routines, .record = 0, .word = 1, .value = 2 }, // `@wait` without `extern`
        .{ .table = .routines, .record = 0, .word = 2, .value = 2 }, // past the declarations
    }, error.InvalidRoutine);
}

test "the cues', options', asks', offers' and conditions' faults" {
    const tables_source =
        \\var x = true
        \\area a
        \\    cue c once
        \\        needs x
        \\        ask
        \\            do ? A
        \\                wants x
        \\        end ask
        \\        do d ? D
        \\        with s
        \\    end cue
        \\    cue s side
        \\    end cue
        \\end area
        \\
    ;
    // Declarations: 0 x, 1 a, 2 c, 3 d, 4 s. The ask is written first: option 0, condition
    // 0 and offer 0 are its; then the cue's needs, its option and its join.
    const unit = try build_testing.build("a.krt", tables_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const join = unit.tables.offers[2];
    try testing.expectEqual(unit_module.ReferenceForm.with, unit.references[join.index].form_of());
    const image = try image_of(&unit);
    _ = try load(image);
    // A cue's words: declaration, flags, conditions, rows, offers.
    try expect_table_faults(image, &.{
        .{ .table = .cues, .record = 0, .word = 0, .value = 0 }, // a variable
        .{ .table = .cues, .record = 0, .word = 1, .value = 3 }, // once and again
        .{ .table = .cues, .record = 0, .word = 1, .value = 8 }, // an unknown flag
    }, error.InvalidCue);
    // An option's: declaration, position, flags, title, conditions, refusal, rows.
    try expect_table_faults(image, &.{
        .{ .table = .options, .record = 1, .word = 0, .value = 2 }, // a cue
        .{ .table = .options, .record = 0, .word = 1, .value = 999 }, // past the positions
        .{ .table = .options, .record = 0, .word = 2, .value = 6 }, // once and again
    }, error.InvalidOption);
    try expect_table_faults(image, &.{
        .{ .table = .asks, .record = 0, .word = 0, .value = 0xffff_ffff }, // no position
    }, error.InvalidAsk);
    try expect_table_faults(image, &.{
        .{ .table = .offers, .record = 0, .word = 0, .value = 7 }, // an unknown kind
        .{ .table = .offers, .record = 0, .word = 1, .value = 1 }, // an option out of order
        .{ .table = .offers, .record = 2, .word = 1, .value = 0 }, // a join of no `with`
        .{ .table = .offers, .record = 2, .word = 0, .value = 0 }, // an option too many
        .{ .table = .cues, .record = 0, .word = 6, .value = 0 }, // the ask's offers
        .{ .table = .asks, .record = 0, .word = 2, .value = 2 }, // the cue's offers
    }, error.InvalidOffer);
    // A condition's: position, kind, code.
    try expect_table_faults(image, &.{
        .{ .table = .conditions, .record = 0, .word = 1, .value = 5 }, // an unknown kind
        .{ .table = .conditions, .record = 0, .word = 0, .value = 0xffff_ffff }, // no position
        .{ .table = .cues, .record = 0, .word = 2, .value = 0 }, // the option's condition
        .{ .table = .options, .record = 0, .word = 5, .value = 2 }, // the cue's condition
    }, error.InvalidCondition);
}

test "the areas', characters', actors', answers', story tags' and notes' faults" {
    const tables_source =
        \\# title: T
        \\/// A note.
        \\actor gate "Gate"
        \\on enter(gate, .x): a or b
        \\area a bark @shuffle
        \\    var v = 1
        \\    cue c
        \\    end cue
        \\end area
        \\character m
        \\    | M
        \\    actor "M"
        \\    var w = 2
        \\    on talk: a
        \\    cue s side
        \\    end cue
        \\end character
        \\
    ;
    // Declarations: 0 gate, 1 enter, 2 a, 3 v, 4 c, 5 m, 6 M, 7 w, 8 talk, 9 s.
    const unit = try build_testing.build("a.krt", tables_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    // An area's words: declaration, flags, variables, cues.
    try expect_table_faults(image, &.{
        .{ .table = .areas, .record = 0, .word = 0, .value = 5 }, // a character
        .{ .table = .areas, .record = 0, .word = 1, .value = 5 }, // bark and @event
        .{ .table = .areas, .record = 0, .word = 1, .value = 8 }, // an unknown flag
        .{ .table = .areas, .record = 0, .word = 2, .value = 1 }, // the character's variable
        .{ .table = .areas, .record = 0, .word = 5, .value = 2 }, // the character's cue
    }, error.InvalidArea);
    // A character's: declaration, name, actor, variables, answers, cues.
    try expect_table_faults(image, &.{
        .{ .table = .characters, .record = 0, .word = 0, .value = 2 }, // an area
        .{ .table = .characters, .record = 0, .word = 2, .value = 0 }, // the prop
        .{ .table = .characters, .record = 0, .word = 2, .value = 5 }, // past the actors
        .{ .table = .characters, .record = 0, .word = 5, .value = 0 }, // the folder's answer
        .{ .table = .characters, .record = 0, .word = 7, .value = 0 }, // the area's cue
        .{ .table = .areas, .record = 0, .word = 5, .value = 0 }, // a cue no owner holds
    }, error.InvalidCharacter);
    // An actor's: declaration, handle, character.
    try expect_table_faults(image, &.{
        .{ .table = .actors, .record = 0, .word = 0, .value = 6 }, // a character's actor
        .{ .table = .actors, .record = 0, .word = 1, .value = 999 }, // past the strings
        .{ .table = .actors, .record = 0, .word = 2, .value = 0 }, // not the character's
        .{ .table = .actors, .record = 1, .word = 0, .value = 0 }, // the prop
    }, error.InvalidActor);
    const answer = unit.tables.answers[0];
    const event = @backingInt(answer.event);
    const key = @backingInt(answer.key);
    const key_item = @backingInt(answer.key_item);
    // An answer's: declaration, event, key, key item, areas.
    try expect_table_faults(image, &.{
        .{ .table = .answers, .record = 0, .word = 0, .value = 2 }, // an area
        .{ .table = .answers, .record = 0, .word = 1, .value = key }, // a key, not an event
        .{ .table = .answers, .record = 0, .word = 2, .value = event }, // an event, not a key
        .{ .table = .answers, .record = 0, .word = 3, .value = event }, // nor an item
        .{ .table = .answers, .record = 1, .word = 3, .value = key_item }, // an item, no key
        .{ .table = .answers, .record = 0, .word = 4, .value = 1 }, // not where areas start
        .{ .table = .answers, .record = 1, .word = 5, .value = 0 }, // an area no answer holds
        .{ .table = .answer_areas, .record = 0, .word = 0, .value = event }, // no area
    }, error.InvalidAnswer);
    // A story tag's: position, message.
    try expect_table_faults(image, &.{
        .{ .table = .story_tags, .record = 0, .word = 0, .value = 0xffff_ffff }, // no position
        .{ .table = .story_tags, .record = 0, .word = 1, .value = 1 }, // the name line
        .{ .table = .story_tags, .record = 0, .word = 1, .value = 9 }, // past the messages
    }, error.InvalidStoryTag);
    // A story note's: position, text.
    try testing.expectEqual(1, unit.tables.story_notes.len);
    try expect_table_faults(image, &.{
        .{ .table = .story_notes, .record = 0, .word = 0, .value = 0xffff_ffff }, // no position
        .{ .table = .story_notes, .record = 0, .word = 1, .value = 999 }, // past the strings
    }, error.InvalidStoryNote);
}

test "a unit with errors in its structure loads: an actor line twice, or outside a character" {
    const sources = [_][]const u8{
        "character m\n    | M\n    actor \"A\"\n    actor \"B\"\nend character\n",
        "actor \"W\"\ncue c\nend cue\ndo ? Go\n",
    };
    for (sources) |text| {
        const unit = try build_testing.build("a.krt", text);
        try testing.expect(unit.diagnostics.len > 0);
        const loaded = try load(try image_of(&unit));
        try unit_testing.expect_equal_units(&unit, &loaded);
    }
}

test "the code's faults: opcode, operand, range, jump" {
    const code_source = "var a = 1\nvar b = a and \"x\" or @min(1, 2)\nvar c = @times(b)\n";
    const unit = try build_testing.build("a.krt", code_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    // b: load a, jump_if_false_or_pop 4, text "x", (4) jump_if_true_or_pop 8, 1, 2, @min.
    const b = unit.tables.variables[1].value;
    const jump = b.start + 1;
    const jump_opcode: u8 = @backingInt(unit_instructions.Opcode.jump_if_false_or_pop);
    try testing.expectEqual(jump_opcode, unit.tables.code_opcodes[jump]);
    const text = b.start + 2;
    const builtin = b.start + b.count - 1;
    const end = b.start + b.count;
    const times = unit.tables.variables[2].value.start;
    try expect_table_faults(image, &.{
        .{ .table = .code_operands, .record = jump, .word = 0, .value = jump }, // backward
        .{ .table = .code_operands, .record = jump, .word = 0, .value = end + 1 }, // past b
        .{ .table = .code_operands, .record = text, .word = 0, .value = 999 }, // past strings
        .{ .table = .code_operands, .record = b.start, .word = 0, .value = 99 }, // a reference
        .{ .table = .code_operands, .record = builtin, .word = 0, .value = 200 }, // a built-in
        .{ .table = .code_operands, .record = times, .word = 0, .value = 0 }, // `b`'s form
        .{ .table = .variables, .record = 0, .word = 2, .value = 999 }, // a range past the code
        .{ .table = .variables, .record = 1, .word = 2, .value = 0 }, // an empty range at 1
    }, error.InvalidCode);
    // An opcode is a byte: unknown ones, and an operand where its opcode takes none.
    const fresh = image_buffer[image.len..][0..image.len];
    for ([_]u8{ 0xff, @backingInt(unit_instructions.Opcode.not) }) |byte| {
        @memcpy(fresh, image);
        fresh[record_start(image, .code_opcodes, text)] = byte;
        try testing.expectError(error.InvalidCode, load(fresh));
    }
}

/// The index of the first instruction of `opcode`.
fn first_of(unit: *const unit_module.Unit, opcode: unit_instructions.Opcode) u32 {
    for (unit.tables.code_opcodes, 0..) |byte, index| {
        if (byte == @backingInt(opcode)) return @intCast(index);
    }
    unreachable;
}

test "the rows' code faults: references of other forms, messages of other kinds, jumps" {
    const rows_source =
        \\area a
        \\    cue c
        \\        # t
        \\        | Hi.
        \\        x = 1
        \\        x + 1
        \\        weigh(1)
        \\        if true: go b(n = 1)
        \\        else: finish
        \\        ask
        \\            do ? Go
        \\        end ask
        \\    end cue
        \\end area
        \\
    ;
    const unit = try build_testing.build("a.krt", rows_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    const operands = unit.tables.code_operands;
    const store = first_of(&unit, .store);
    const run = first_of(&unit, .run);
    const setting = first_of(&unit, .setting);
    const go = first_of(&unit, .go);
    const condition = first_of(&unit, .jump_if_false);
    const jump = first_of(&unit, .jump);
    const end = unit.tables.cues[0].rows.start + unit.tables.cues[0].rows.count;
    const Opcode = unit_instructions.Opcode;
    try testing.expectEqual(@backingInt(Opcode.load), unit.tables.code_opcodes[store + 1]);
    try expect_table_faults(image, &.{
        .{ .table = .code_operands, .record = store, .word = 0, .value = operands[run] },
        .{ .table = .code_operands, .record = run, .word = 0, .value = operands[store] },
        .{ .table = .code_operands, .record = store + 1, .word = 0, .value = operands[run] },
        .{ .table = .code_operands, .record = setting, .word = 0, .value = operands[go] },
        .{ .table = .code_operands, .record = go, .word = 0, .value = operands[setting] },
        .{ .table = .code_operands, .record = first_of(&unit, .say), .word = 0, .value = 0 },
        .{ .table = .code_operands, .record = first_of(&unit, .tag), .word = 0, .value = 1 },
        .{ .table = .code_operands, .record = first_of(&unit, .ask), .word = 0, .value = 1 },
        .{ .table = .code_operands, .record = condition, .word = 0, .value = condition },
        .{ .table = .code_operands, .record = jump, .word = 0, .value = end + 1 },
    }, error.InvalidCode);
}

test "the references' faults: form, path, scope, detail, position" {
    const unit = try hand_built();
    const image = try image_of(&unit);
    const fresh = image_buffer[image.len..][0..image.len];
    // Two references, 24 bytes each: `go market.greet` from the area, then its setting.
    const at: u32 = @intCast(section_start(image, 5));
    const names_at: u32 = @intCast(section_start(image, 6));
    try testing.expectEqual(@as(u32, 2), get_word(image, header_bytes + 5 * entry_bytes + 4));
    const cases = [_]struct { offset: u32, word: u32 }{
        .{ .offset = at, .word = 99 }, // an unknown form
        .{ .offset = at + 4, .word = 1 }, // a path that doesn't start at the first name
        .{ .offset = at + 8, .word = 0 }, // no names
        .{ .offset = at + 8, .word = 3 }, // more names than there are
        .{ .offset = at + 8, .word = 1 }, // a name no path uses
        .{ .offset = at + 12, .word = 1 }, // the cue, no lookup scope
        .{ .offset = at + 12, .word = 9 }, // a scope past the declarations
        .{ .offset = at + 16, .word = 1 }, // a detail a `go` doesn't have
        .{ .offset = at + 20, .word = 99 }, // a position past the positions
        .{ .offset = at + 24 + 16, .word = 1 }, // a setting of itself
        .{ .offset = at, .word = 0 }, // a value, so the setting has no `go`
        .{ .offset = names_at, .word = 99 }, // a name past the strings
    };
    for (cases) |case| {
        @memcpy(fresh, image);
        put_word(fresh, case.offset, case.word);
        try testing.expectError(error.InvalidReference, load(fresh));
    }
}

test "the faults of an argument's and a typed parameter's details" {
    const typed_source = "enum E: .a\nfunction f(k: .E) = k\nvar x = f(.a)\nvar y = .a\n";
    const unit = try build_testing.build("a.krt", typed_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    const fresh = image_buffer[image.len..][0..image.len];
    const at: u32 = @intCast(section_start(image, 5));
    var typed: ?u32 = null;
    var argument: ?u32 = null;
    var alone: ?u32 = null;
    for (unit.references, 0..) |reference, index| {
        const offset: u32 = at + @as(u32, @intCast(index)) * 24 + 16;
        switch (reference.form_of()) {
            .parameter_type => typed = offset,
            .item => if (reference.detail == 1) {
                argument = offset;
            } else {
                alone = offset;
            },
            else => {},
        }
    }
    const cases = [_]struct { offset: u32, word: u32 }{
        .{ .offset = typed.?, .word = 0 }, // the enum, no parameter
        .{ .offset = typed.?, .word = 99 }, // past the declarations
        .{ .offset = argument.?, .word = 2 }, // past the call's one argument
        .{ .offset = alone.?, .word = 1 }, // an argument of no call
    };
    for (cases) |case| {
        @memcpy(fresh, image);
        put_word(fresh, case.offset, case.word);
        try testing.expectError(error.InvalidReference, load(fresh));
    }
}

/// Loads `image`: a named fault, or a unit whose image is `image` again.
fn expect_fault_or_same(image: []const u8) !void {
    const unit = load(image) catch |fault| {
        // Any fault is fine; a crash or a wrong unit is not.
        core.maybe(fault == error.InvalidStrings);
        return;
    };
    var again: [64 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&again);
    try unit_image.write(&unit, &writer);
    try testing.expectEqualSlices(u8, image, writer.buffered());
}

/// A valid image with a few bytes flipped, inserted or deleted.
fn load_mutated(_: void, smith: *testing.Smith) anyerror!void {
    const unit = try hand_built();
    const image = try image_of(&unit);
    var buffer: [4096]u8 = undefined;
    assert(image.len + sample_testing.mutations_max <= buffer.len);
    @memcpy(buffer[0..image.len], image);
    const length = sample_testing.mutate(smith, &buffer, image.len);
    try expect_fault_or_same(buffer[0..length]);
}

test "fuzz: a mutated image loads as a named fault or as the unit it now holds" {
    try testing.fuzz({}, load_mutated, .{ .corpus = &.{ "", "\x05\x00\x01", "abcdefgh" } });
}

/// Any bytes, a valid magic or not.
fn load_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [4096]u8 = undefined;
    const bytes = input[0..smith.slice(&input)];
    try expect_fault_or_same(bytes);
}

test "fuzz: any bytes load as a named fault or a unit whose image they are" {
    try testing.fuzz({}, load_any, .{ .corpus = &.{ "", "KREATEUN", "KREATEUN\x01\x00\x00\x00" } });
}

test "the messages' faults: kinds, speakers, tones, tags, notes and pieces" {
    const messages_source =
        \\character m
        \\    | M
        \\end character
        \\area a
        \\    cue c
        \\        m: (warm) | Hi {1} {if true: a / b}\
        \\        # t: {2}
        \\        /// n
        \\        do ? Go {@em: x}
        \\    end cue
        \\end area
        \\
    ;
    // Messages: 0 the name line, 1 the spoken line, 2 its tag, 3 the title. The spoken line's
    // pieces: 1 "Hi ", 2 {1}, 3 its }, 4 " ", 5 {if true:, 6 a, 7 /, 8 b, 9 its }, 10 glue;
    // the tag's 11 to 13; the title's 14 "Go ", 15 {@em:, 16 x, 17 its }.
    const unit = try build_testing.build("a.krt", messages_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const spoken = unit.tables.messages[1];
    const glue: u32 = @backingInt(unit_module.unit_tables.PieceKind.glue);
    try testing.expectEqual(glue, unit.tables.message_pieces[spoken.pieces.start + 9].kind);
    const image = try image_of(&unit);
    _ = try load(image);
    const speaker = @backingInt(spoken.speaker);
    const tone = @backingInt(spoken.tone);
    // A message's words: kind, position, speaker, tone, pieces, tags, notes, owner; a
    // piece's: kind, text, code, built-in.
    try expect_table_faults(image, &.{
        .{ .table = .messages, .record = 0, .word = 0, .value = 3 }, // an unknown kind
        .{ .table = .messages, .record = 0, .word = 1, .value = 0xffff_ffff }, // no position
        .{ .table = .messages, .record = 3, .word = 2, .value = speaker }, // a spoken title
        .{ .table = .messages, .record = 1, .word = 2, .value = 999 }, // past the references
        .{ .table = .messages, .record = 0, .word = 3, .value = tone }, // a tone, no speaker
        .{ .table = .messages, .record = 1, .word = 3, .value = 9999 }, // past the strings
        .{ .table = .messages, .record = 1, .word = 6, .value = 3 }, // tags not right after
        .{ .table = .messages, .record = 1, .word = 7, .value = 2 }, // a title as a tag
        .{ .table = .messages, .record = 1, .word = 4, .value = 2 }, // pieces not following
        .{ .table = .messages, .record = 1, .word = 8, .value = 1 }, // notes not following
        .{ .table = .messages, .record = 1, .word = 10, .value = 99 }, // past the declarations
        .{ .table = .messages, .record = 1, .word = 10, .value = 1 }, // an area's line
        .{ .table = .message_pieces, .record = 7, .word = 0, .value = 8 }, // an unknown kind
        .{ .table = .message_pieces, .record = 3, .word = 0, .value = 5 }, // a choice in {1}
        .{ .table = .message_pieces, .record = 3, .word = 0, .value = 7 }, // glue before the end
        .{ .table = .message_pieces, .record = 9, .word = 0, .value = 5 }, // a form left open
        .{ .table = .message_pieces, .record = 7, .word = 0, .value = 6 }, // a } too many
        .{ .table = .message_pieces, .record = 1, .word = 1, .value = 0 }, // text without text
        .{ .table = .message_pieces, .record = 3, .word = 1, .value = 1 }, // a } with text
        .{ .table = .message_pieces, .record = 3, .word = 3, .value = 1 }, // a } with code
        .{ .table = .message_pieces, .record = 15, .word = 4, .value = 0xff }, // no built-in
        .{ .table = .message_pieces, .record = 2, .word = 4, .value = 1 }, // a value's built-in
        .{ .table = .message_pieces, .record = 2, .word = 0, .value = 4 }, // broken, no errors
        .{ .table = .notes, .record = 0, .word = 0, .value = 9999 }, // past the strings
        .{ .table = .options, .record = 0, .word = 3, .value = 0 }, // a text line as a title
        .{ .table = .options, .record = 0, .word = 3, .value = 0xffff_ffff }, // a title lost
        .{ .table = .options, .record = 0, .word = 4, .value = 9999 }, // a source past them
        .{ .table = .options, .record = 0, .word = 4, .value = 0 }, // an unnamed title's lost
        .{ .table = .characters, .record = 0, .word = 1, .value = 3 }, // a title as a name
    }, error.InvalidMessage);
}

test "the variation sites' faults: built-in, choices, a piece's site, the jump table" {
    const sites_source =
        \\area a
        \\    cue c
        \\        | {@cycle: one / two}
        \\        @once: | Three.
        \\        else: | Four.
        \\    end cue
        \\end area
        \\
    ;
    const unit = try build_testing.build("a.krt", sites_source);
    try testing.expectEqual(@as(usize, 0), unit.diagnostics.len);
    const image = try image_of(&unit);
    _ = try load(image);
    const em: u32 = unit_builtins.ids.get("@em").?;
    try expect_table_faults(image, &.{
        .{ .table = .variation_sites, .record = 0, .word = 0, .value = em },
        .{ .table = .variation_sites, .record = 0, .word = 0, .value = 999 },
        .{ .table = .variation_sites, .record = 1, .word = 1, .value = 0 },
        .{ .table = .variation_sites, .record = 1, .word = 1, .value = 17 },
        .{ .table = .variation_sites, .record = 1, .word = 2, .value = 999 }, // no declaration
        .{ .table = .variation_sites, .record = 1, .word = 2, .value = 0 }, // an area
    }, error.InvalidVariationSite);
    const piece = for (unit.tables.message_pieces, 0..) |message_piece, index| {
        if (message_piece.site != unit_tables.no_record) break index;
    } else unreachable;
    const text_piece = for (unit.tables.message_pieces, 0..) |message_piece, index| {
        if (message_piece.kind_of() == .text) break index;
    } else unreachable;
    try expect_table_faults(image, &.{
        // A variation's site out of range, of another built-in, and a site on a text piece.
        .{ .table = .message_pieces, .record = @intCast(piece), .word = 5, .value = 2 },
        .{ .table = .message_pieces, .record = @intCast(piece), .word = 5, .value = 1 },
        .{ .table = .message_pieces, .record = @intCast(text_piece), .word = 5, .value = 0 },
    }, error.InvalidMessage);
    // A site with more choices than its jump table has jumps, and a `vary` naming no site.
    const vary = first_of(&unit, .vary);
    try expect_table_faults(image, &.{
        .{ .table = .variation_sites, .record = 1, .word = 1, .value = 16 },
        .{ .table = .code_operands, .record = vary, .word = 0, .value = 2 },
    }, error.InvalidCode);
}
