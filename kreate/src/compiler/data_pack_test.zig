//! A data pack (data_pack.zig): what it gives a text of its files, and its faults. One wrong
//! record at a time gives the fault that names it; then every byte of a pack is changed, and a
//! fuzz target changes several: a fault, or the pack the bytes now hold.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const data_pack = @import("data_pack.zig");
const line_testing = @import("line_testing.zig");
const memory_carver = @import("memory_carver.zig");
const sample_testing = @import("sample_testing.zig");
const story_data = @import("story_data.zig");

const DataPack = data_pack.DataPack;
const Fault = data_pack.Fault;
const Parts = data_pack.Parts;
const Text = data_pack.Text;
const none = std.math.maxInt(u32);

const document = ".hare = [\"hare\", \"hares\"],\n.sign = \"Spice\",\n";
const german: core.languages.Code = .{ .bytes = "de".* ++ @as([10]u8, @splat(0)) };

/// Two files, `a.ziggy`, whose bytes are `document`, and `b.ziggy`; the texts of the first.
fn parts_of(hare: u32, sign: u32) Parts {
    const Static = struct {
        var texts: [2]Text = undefined;
        var files: [2]u64 = undefined;
    };
    Static.files = .{ data_pack.hash_of(document), 7 };
    Static.texts = .{
        .{ .file = 0, .node = hare, .forms = .{ .start = 2, .count = 2 } },
        .{ .file = 0, .node = sign, .forms = .{ .start = 4, .count = 1 } },
    };
    return .{
        .languages = &.{german},
        .files = &Static.files,
        .texts = &Static.texts,
        .string_bytes = "a.ziggyb.ziggyHaseHasenGewürz",
        .string_ends = &.{ 7, 14, 18, 23, 30 },
    };
}

const room = 4096;
var image: [room]u8 = undefined;
var load_memory: [room]u8 align(memory_carver.alignment_max) = undefined;

fn image_of(parts: *const Parts) ![]u8 {
    var writer: std.Io.Writer = .fixed(&image);
    try data_pack.write(parts, &writer);
    try testing.expectEqual(data_pack.image_bytes(parts), writer.end);
    return image[0..writer.end];
}

fn load(bytes: []const u8) Fault!DataPack {
    const size = try data_pack.load_memory_bytes(bytes);
    assert(size <= load_memory.len);
    return data_pack.load(bytes, load_memory[0..@intCast(size)]);
}

const Read = struct { hare: u32, sign: u32, read: *const story_data.Read };

/// `document` as a story has it, and where its texts are.
fn read_document(arena: std.mem.Allocator) !Read {
    const story = try line_testing.story_of(arena, &.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "a.ziggy", .bytes = document },
        .{ .path = "a.ziggy-schema", .bytes = "$ = A\nstruct A {\n" ++
            "    /// kreate: plural\n    hare: []bytes,\n" ++
            "    /// kreate: text\n    sign: bytes,\n}\n" },
    });
    const read = &story.units.linked.documents.reads[0].?;
    var hare: u32 = none;
    var sign: u32 = none;
    for (0..read.document.nodes.len) |node| {
        const place: u32 = @intCast(node);
        switch (read.document.node(place).tag) {
            .array => hare = place,
            .string => sign = place,
            else => {},
        }
    }
    assert(hare != none and sign > hare);
    return .{ .hare = hare, .sign = sign, .read = read };
}

test "a pack gives the forms of a file's texts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const found = try read_document(arena_state.allocator());
    const parts = parts_of(found.hare, found.sign);
    const pack = try load(try image_of(&parts));
    try testing.expectEqualStrings("de", pack.code());
    const hare = pack.find("a.ziggy", found.hare).?;
    try testing.expectEqual(2, hare.forms.count);
    try testing.expectEqualStrings("Hase", pack.form_of(hare, 0));
    try testing.expectEqualStrings("Hasen", pack.form_of(hare, 1));
    const sign = pack.find("a.ziggy", found.sign).?;
    try testing.expectEqualStrings("Gewürz", pack.form_of(sign, 0));
    try testing.expectEqual(null, pack.find("a.ziggy", found.sign + 1));
    try testing.expectEqual(null, pack.find("b.ziggy", found.sign));
    try testing.expectEqual(null, pack.find("c.ziggy", found.sign));
}

test "a pack is checked with the file it is for" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const found = try read_document(arena_state.allocator());
    const read = found.read;
    var pack = try load(try image_of(&parts_of(found.hare, found.sign)));
    try pack.check_file("a.ziggy", read);
    // It names no `c.ziggy`, and its `b.ziggy` has other bytes.
    for ([_][]const u8{ "c.ziggy", "b.ziggy" }) |path| {
        try testing.expectError(error.PackOfAnotherFile, pack.check_file(path, read));
    }
    // Past the nodes, the root, and the texts taken for each other.
    const nodes: u32 = @intCast(read.document.nodes.len);
    const wrong = [_][2]u32{
        .{ found.hare, nodes },
        .{ 0, found.sign },
        .{ found.sign, found.sign + 1 },
        .{ found.hare - 1, found.hare },
    };
    for (wrong) |places| {
        pack = try load(try image_of(&parts_of(places[0], places[1])));
        try testing.expectError(error.InvalidDataText, pack.check_file("a.ziggy", read));
    }
}

/// The pack with `name` as `records` is a fault.
fn expect_fault(
    comptime name: []const u8,
    records: @FieldType(Parts, name),
    fault: Fault,
) !void {
    var parts = parts_of(2, 5);
    @field(parts, name) = records;
    testing.expectError(fault, load(try image_of(&parts))) catch |failure| {
        std.debug.print("{s}: {any}\n", .{ name, records });
        return failure;
    };
}

test "the faults of the header, the counts, the language and the strings" {
    try testing.expectError(error.NotADataPack, load(""));
    try testing.expectError(error.NotADataPack, load("KREATEPK0123456789abcdef"));
    const bytes = try image_of(&parts_of(2, 5));
    try testing.expectError(error.ImageTruncated, load(bytes[0 .. bytes.len - 8]));
    bytes[8] += 1;
    try testing.expectError(error.UnsupportedFormatVersion, load(bytes));

    const unknown: core.languages.Code = .{ .bytes = "xq".* ++ @as([10]u8, @splat(0)) };
    try expect_fault("languages", &.{unknown}, error.InvalidLanguage);
    // The strings are more than the paths and the forms, or a path is a form's.
    try expect_fault("files", &.{7}, error.InvalidDataText);
    try expect_fault("files", &.{ 7, 7, 7 }, error.InvalidDataText);
    try expect_fault("string_ends", &.{ 7, 7, 18, 23, 30 }, error.InvalidStrings);
    try expect_fault("string_ends", &.{ 7, 14, 18, 23, 29 }, error.InvalidStrings);
    try expect_fault("string_ends", &.{ 7, 14, 18, 23, 31 }, error.InvalidStrings);
    try expect_fault("string_ends", &.{ 7, 14, 18, 27, 30 }, error.InvalidStrings);
    try expect_fault("string_ends", &.{ 7, 14, 18, 30 }, error.InvalidDataText);
}

test "the texts' faults" {
    const texts = parts_of(2, 5).texts[0..2].*;
    const changes = [_]struct { u32, Text }{
        .{ 1, .{ .file = 2, .node = 5, .forms = texts[1].forms } },
        // Out of order, and the same one twice.
        .{ 1, .{ .file = 0, .node = 1, .forms = texts[1].forms } },
        .{ 1, .{ .file = 0, .node = 2, .forms = texts[1].forms } },
        .{ 1, .{ .file = 0, .node = 5, .forms = .{ .start = 3, .count = 1 } } },
        .{ 1, .{ .file = 0, .node = 5, .forms = .{ .start = 4, .count = 2 } } },
        .{ 0, .{ .file = 0, .node = 2, .forms = .{ .start = 2, .count = 3 } } },
        .{ 0, .{ .file = 0, .node = 2, .forms = .{ .start = 2, .count = 0 } } },
    };
    for (changes) |change| {
        var changed = texts;
        changed[change[0]] = change[1];
        try expect_fault("texts", &changed, error.InvalidDataText);
    }
}

/// `bytes` load as a named fault, or as a pack whose image they are. Whether they load.
fn expect_fault_or_same(bytes: []const u8) !bool {
    const pack = load(bytes) catch return false;
    var rewritten: [room]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&rewritten);
    try data_pack.write(&pack.parts, &writer);
    try testing.expectEqualSlices(u8, bytes, writer.buffered());
    for (pack.parts.texts) |*text| {
        for (0..text.forms.count) |form| assert(pack.form_of(text, @intCast(form)).len > 0);
    }
    return true;
}

test "a pack with any byte changed loads as the pack it now is, or is refused" {
    var bytes: [room]u8 = undefined;
    const written = try image_of(&parts_of(2, 5));
    @memcpy(bytes[0..written.len], written);
    try testing.expect(try expect_fault_or_same(bytes[0..written.len]));
    var loaded: u32 = 0;
    for (bytes[0..written.len]) |*byte| {
        const before = byte.*;
        defer byte.* = before;
        for ([_]u8{ before ^ 1, before +% 0x10, ~before, 0xff }) |changed| {
            byte.* = changed;
            loaded += @intFromBool(try expect_fault_or_same(bytes[0..written.len]));
        }
    }
    try testing.expect(loaded > 0 and loaded < 4 * written.len);
}

fn load_mutated(bytes: []const u8, smith: *testing.Smith) anyerror!void {
    var buffer: [room]u8 = undefined;
    @memcpy(buffer[0..bytes.len], bytes);
    const length = sample_testing.mutate(smith, &buffer, bytes.len);
    _ = try expect_fault_or_same(buffer[0..length]);
}

test "fuzz: a mutated pack loads as a named fault or as the pack it now is" {
    var bytes: [room]u8 = undefined;
    const written = try image_of(&parts_of(2, 5));
    assert(written.len + sample_testing.mutations_max <= room);
    @memcpy(bytes[0..written.len], written);
    const corpus = &.{ "", "\x05\x00\x01", "abcdefgh" };
    try testing.fuzz(@as([]const u8, bytes[0..written.len]), load_mutated, .{ .corpus = corpus });
}
