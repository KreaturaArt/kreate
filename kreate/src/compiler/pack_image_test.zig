//! `pack_image.load`'s faults: a pack whose records are wrong, one at a time, gives the fault
//! that names it. Then every byte of a pack is changed, and a fuzz target changes several: a
//! fault, or the pack the bytes now hold.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const memory_carver = @import("memory_carver.zig");
const pack_image = @import("pack_image.zig");
const pack_testing = @import("pack_testing.zig");
const sample_testing = @import("sample_testing.zig");
const unit_instructions = @import("unit_instructions.zig");

const Allocator = std.mem.Allocator;
const Fault = pack_image.Fault;
const Fixture = pack_testing.Fixture;
const Parts = pack_image.Parts;
const none = pack_image.none;

/// The pack of `de_AT`, which has every kind of record.
fn austrian(arena: Allocator) !struct { Fixture, []u8 } {
    var fixture: Fixture = try .init(arena);
    try fixture.translate("de", &pack_testing.german);
    try fixture.translate("de_AT", &pack_testing.austrian);
    try fixture.add_catalog(pack_testing.words_path, pack_testing.german_words);
    const bytes = try fixture.pack_bytes("de_AT");
    return .{ fixture, bytes };
}

fn image_of(arena: Allocator, parts: *const Parts) ![]u8 {
    var written: std.Io.Writer.Allocating = .init(arena);
    try pack_image.write(parts, &written.writer);
    return written.written();
}

/// The pack of `parts` with record `place` of `name` as `record` is a fault.
fn expect_fault(
    fixture: *Fixture,
    parts: *const Parts,
    comptime name: []const u8,
    place: usize,
    record: std.meta.Elem(@FieldType(Parts, name)),
    fault: Fault,
) !void {
    var changed = parts.*;
    const records = try fixture.arena.dupe(@TypeOf(record), @field(parts, name));
    records[place] = record;
    @field(changed, name) = records;
    const image = try image_of(fixture.arena, &changed);
    testing.expectError(fault, fixture.load(image)) catch |failure| {
        std.debug.print("{s} {d}: {any}\n", .{ name, place, record });
        return failure;
    };
}

/// The pack of `parts` with `count` elements of `name` is a fault.
fn expect_count_fault(
    fixture: *Fixture,
    parts: *const Parts,
    comptime name: []const u8,
    count: usize,
    fault: Fault,
) !void {
    var changed = parts.*;
    const before = @field(parts, name);
    const Element = std.meta.Elem(@TypeOf(before));
    const records = try fixture.arena.alloc(Element, count);
    @memset(records, before[0]);
    const kept = @min(count, before.len);
    @memcpy(records[0..kept], before[0..kept]);
    @field(changed, name) = records;
    // The writer writes no pack without its story and its language.
    assert(changed.story.len == 1 and changed.languages.len > 0);
    const image = try image_of(fixture.arena, &changed);
    try testing.expectError(fault, fixture.load(image));
}

test "the header's and the counts' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture, const bytes = try austrian(arena);
    try testing.expectError(error.NotALanguagePack, fixture.load(""));
    try testing.expectError(error.NotALanguagePack, fixture.load("KREATEST0123456789abcdef"));
    try testing.expectError(error.ImageTruncated, fixture.load(bytes[0 .. bytes.len - 8]));
    bytes[8] += 1;
    try testing.expectError(error.UnsupportedFormatVersion, fixture.load(bytes));
    bytes[8] -= 1;
    const parts = (try fixture.load(bytes)).parts;
    const messages = parts.lines.len;
    const languages_max = core.limits.languages_max;
    try expect_count_fault(&fixture, &parts, "lines", messages - 1, error.InvalidCount);
    try expect_count_fault(&fixture, &parts, "lines", messages + 1, error.InvalidCount);
    try expect_count_fault(&fixture, &parts, "languages", languages_max + 1, error.InvalidCount);
    try expect_count_fault(&fixture, &parts, "pieces", parts.pieces.len - 1, error.InvalidLine);
    try expect_count_fault(&fixture, &parts, "pieces", parts.pieces.len + 1, error.InvalidLine);
    const paths = parts.path_steps.len;
    try expect_count_fault(&fixture, &parts, "path_steps", paths + 1, error.InvalidPath);
    const forms = parts.data_forms.len;
    try expect_count_fault(&fixture, &parts, "data_forms", forms + 1, error.InvalidDataText);
    try expect_count_fault(&fixture, &parts, "overlays", 3, error.InvalidCount);
    try expect_count_fault(&fixture, &parts, "overlays", 2, error.InvalidOverlay);
    const overlay_bytes = parts.overlay_bytes.len;
    for ([_]usize{ overlay_bytes - 1, overlay_bytes + 1 }) |count| {
        try expect_count_fault(&fixture, &parts, "overlay_bytes", count, error.InvalidOverlay);
    }
}

test "a pack of another story is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture, const bytes = try austrian(arena);
    var parts = (try fixture.load(bytes)).parts;
    parts.story = &.{parts.story[0] ^ 1};
    const other = try image_of(arena, &parts);
    try testing.expectError(error.PackOfAnotherStory, fixture.load(other));
}

test "the languages', strings', lines' and paths' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture, const bytes = try austrian(arena);
    const parts = (try fixture.load(bytes)).parts;
    const languages = parts.languages;
    try testing.expectEqual(2, languages.len);
    try expect_fault(&fixture, &parts, "languages", 1, languages[0], error.InvalidLanguage);
    const unknown: core.languages.Code = .{ .bytes = "xq".* ++ @as([10]u8, @splat(0)) };
    try expect_fault(&fixture, &parts, "languages", 0, unknown, error.InvalidLanguage);

    const last = parts.string_ends.len - 1;
    const end = parts.string_ends[last];
    try expect_fault(&fixture, &parts, "string_ends", 0, 0, error.InvalidStrings);
    try expect_fault(&fixture, &parts, "string_ends", last, end - 1, error.InvalidStrings);
    try expect_fault(&fixture, &parts, "string_ends", last, end + 1, error.InvalidStrings);
    try expect_fault(&fixture, &parts, "string_bytes", 0, 0xff, error.InvalidStrings);

    var line = parts.lines[1];
    line.language = 2;
    try expect_fault(&fixture, &parts, "lines", 1, line, error.InvalidLine);
    try expect_fault(&fixture, &parts, "lines", 1, .of_source, error.InvalidLine);
    line = parts.lines[1];
    line.language = none;
    try expect_fault(&fixture, &parts, "lines", 1, line, error.InvalidLine);
    line = parts.lines[1];
    line.pieces.start += 1;
    try expect_fault(&fixture, &parts, "lines", 1, line, error.InvalidLine);

    var path = parts.paths[0];
    path.steps.start = 0;
    try expect_fault(&fixture, &parts, "paths", 0, path, error.InvalidPath);
    path = parts.paths[0];
    path.start = @bitCast(core.code.Target.of(.path, 0));
    try expect_fault(&fixture, &parts, "paths", 0, path, error.InvalidPath);
    path = parts.paths[0];
    path.start = none;
    try expect_fault(&fixture, &parts, "paths", 0, path, error.InvalidPath);
    path = parts.paths[0];
    path.type = none;
    try expect_fault(&fixture, &parts, "paths", 0, path, error.InvalidPath);
    try expect_fault(&fixture, &parts, "path_steps", 0, .none, error.InvalidPath);
}

test "the pieces' and the code's faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture, const bytes = try austrian(arena_state.allocator());
    const pack = try fixture.load(bytes);
    const parts = &pack.parts;
    for (parts.pieces, 0..) |before, place| {
        var piece = before;
        piece.kind = 99;
        try expect_fault(&fixture, parts, "pieces", place, piece, error.InvalidMessage);
        piece = before;
        piece.text = .none;
        try expect_fault(&fixture, parts, "pieces", place, piece, error.InvalidMessage);
        if (before.code.is_empty()) continue;
        piece = before;
        piece.code.start = none - 1;
        try expect_fault(&fixture, parts, "pieces", place, piece, error.InvalidCode);
    }
    for (parts.code_opcodes, 0..) |byte, place| {
        try expect_fault(&fixture, parts, "code_opcodes", place, 200, error.InvalidCode);
        const opcode: unit_instructions.Opcode = @fromBackingInt(@intCast(byte));
        switch (unit_instructions.operand_kind(opcode)) {
            .string, .reference => {},
            else => continue,
        }
        try expect_fault(&fixture, parts, "code_operands", place, none, error.InvalidCode);
    }
}

test "the data texts' and the items' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture, const bytes = try austrian(arena_state.allocator());
    const parts = (try fixture.load(bytes)).parts;
    const texts = parts.data_texts;
    try testing.expectEqual(2, texts.len);
    var text = texts[1];
    text.data_file = none;
    try expect_fault(&fixture, &parts, "data_texts", 1, text, error.InvalidDataText);
    // The document's root, which is no text; past its nodes; and the one before.
    for ([_]u32{ 0, none, texts[0].node }) |node| {
        text = texts[1];
        text.node = node;
        try expect_fault(&fixture, &parts, "data_texts", 1, text, error.InvalidDataText);
    }
    text = texts[1];
    text.language = 2;
    try expect_fault(&fixture, &parts, "data_texts", 1, text, error.InvalidDataText);
    text = texts[1];
    text.forms.count += 1;
    try expect_fault(&fixture, &parts, "data_texts", 1, text, error.InvalidDataText);
    // The empty string is no text.
    try expect_fault(&fixture, &parts, "data_forms", 0, @fromBackingInt(0), error.InvalidDataText);

    const items = parts.item_names;
    try testing.expectEqual(2, items.len);
    var item = items[1];
    item.declaration = items[0].declaration;
    try expect_fault(&fixture, &parts, "item_names", 1, item, error.InvalidItemName);
    // The enum, which is declared before its items.
    item = items[0];
    item.declaration -= 1;
    try expect_fault(&fixture, &parts, "item_names", 0, item, error.InvalidItemName);
    item = items[1];
    item.name = .none;
    try expect_fault(&fixture, &parts, "item_names", 1, item, error.InvalidItemName);
    item = items[1];
    item.language = 2;
    try expect_fault(&fixture, &parts, "item_names", 1, item, error.InvalidItemName);
}

test "the overlays' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var fixture, const bytes = try austrian(arena_state.allocator());
    const pack = try fixture.load(bytes);
    const parts = pack.parts;
    try testing.expectEqual(1, parts.overlays.len);
    try testing.expectEqualStrings(
        \\.{
        \\.tide = .low,
        \\.of = [
        \\"von",
        \\"vom",
        \\],
        \\}
        \\
    , parts.overlay_bytes);
    const overlay = parts.overlays[0];
    try testing.expectEqual(1, overlay.data_file);
    // The first file has texts for the catalog, and there is no third.
    for ([_]u32{ 0, 2, none }) |data_file| {
        var other = overlay;
        other.data_file = data_file;
        try expect_fault(&fixture, &parts, "overlays", 0, other, error.InvalidOverlay);
    }
    for ([_][2]u32{ .{ 1, 0 }, .{ 0, 1 }, .{ none, 0 } }) |change| {
        var other = overlay;
        other.bytes.start +%= change[0];
        other.bytes.count +%= change[1];
        try expect_fault(&fixture, &parts, "overlays", 0, other, error.InvalidOverlay);
    }
    // It no longer reads, has no field of that name, or names no item.
    const places = [_]usize{ 0, 4, std.mem.indexOf(u8, parts.overlay_bytes, "low").? };
    for (places) |place| {
        try expect_fault(&fixture, &parts, "overlay_bytes", place, 'x', error.InvalidOverlay);
    }
}

const room = 16 * 1024;
var load_memory: [256 * 1024]u8 align(memory_carver.alignment_max) = undefined;
var rewritten: [room]u8 = undefined;
var lines_written: [256 * 1024]u8 = undefined;

/// `bytes` load as a named fault, or as a pack whose image they are and whose lines read.
/// Whether they load.
fn expect_fault_or_same(fixture: *const Fixture, bytes: []const u8) !bool {
    const size = pack_image.load_memory_bytes(fixture.linked, bytes) catch return false;
    assert(size <= load_memory.len);
    const memory = load_memory[0..@intCast(size)];
    const pack = pack_image.load(fixture.linked, bytes, memory) catch return false;
    var writer: std.Io.Writer = .fixed(&rewritten);
    try pack_image.write(&pack.parts, &writer);
    try testing.expectEqualSlices(u8, bytes, writer.buffered());
    var lines: std.Io.Writer = .fixed(&lines_written);
    try pack_testing.write_lines(&pack, &lines);
    for (pack.parts.data_texts) |*text| {
        for (0..text.forms.count) |form| assert(pack.form_of(text, @intCast(form)).len > 0);
    }
    for (pack.parts.overlays) |overlay| assert(pack.data[overlay.data_file] != null);
    return true;
}

test "a pack with any byte changed loads as the pack it now is, or is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const fixture, const bytes = try austrian(arena_state.allocator());
    assert(bytes.len <= room);
    try testing.expect(try expect_fault_or_same(&fixture, bytes));
    var loaded: u32 = 0;
    for (bytes) |*byte| {
        const before = byte.*;
        defer byte.* = before;
        for ([_]u8{ before ^ 1, before +% 0x10, ~before }) |changed| {
            byte.* = changed;
            loaded += @intFromBool(try expect_fault_or_same(&fixture, bytes));
        }
    }
    var at: usize = 0;
    while (at < bytes.len) : (at += 4) {
        const word = bytes[at..][0..4];
        const before = word.*;
        defer word.* = before;
        word.* = @splat(0xff);
        _ = try expect_fault_or_same(&fixture, bytes);
    }
    // Letters change to other letters, say.
    try testing.expect(loaded > 0 and loaded < 3 * bytes.len);
}

const Fuzzed = struct { fixture: *const Fixture, bytes: []const u8 };

fn load_mutated(fuzzed: Fuzzed, smith: *testing.Smith) anyerror!void {
    var buffer: [room]u8 = undefined;
    @memcpy(buffer[0..fuzzed.bytes.len], fuzzed.bytes);
    const length = sample_testing.mutate(smith, &buffer, fuzzed.bytes.len);
    _ = try expect_fault_or_same(fuzzed.fixture, buffer[0..length]);
}

test "fuzz: a mutated pack loads as a named fault or as the pack it now is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const fixture, const bytes = try austrian(arena_state.allocator());
    assert(bytes.len + sample_testing.mutations_max <= room);
    const fuzzed: Fuzzed = .{ .fixture = &fixture, .bytes = bytes };
    try testing.fuzz(fuzzed, load_mutated, .{ .corpus = &.{ "", "\x05\x00\x01", "abcdefgh" } });
}
