//! unit_build.zig's tests: a unit's diagnostics print as the tree's errors do, every sample
//! builds a unit without diagnostics whose dump is a golden file, and fuzz targets build
//! units from any bytes and from mutated samples.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const limits = core.limits;
const diagnostics = @import("diagnostics.zig");
const parser_module = @import("parser.zig");
const parser_testing = @import("parser_testing.zig");
const sample_testing = @import("sample_testing.zig");
const unit_build = @import("unit_build.zig");
const unit_image = @import("unit_image.zig");
const unit_testing = @import("unit_testing.zig");
const Unit = @import("unit.zig").Unit;

const build_testing = @import("unit_build_testing.zig");
const source_bytes_max = build_testing.source_bytes_max;
const buffers_for = build_testing.buffers_for;
const build = build_testing.build;

const output_bytes_max = 64 * 1024;

/// What `write_errors` writes of `source`'s tree, then what `write_unit` writes of its unit.
/// A unit with diagnostics the tree doesn't have (names, M2.3) is not compared: false.
fn expect_same_lines(path: []const u8, source: []const u8) !bool {
    const unit = try build(path, source);
    try testing.expect(unit.diagnostics.len > 0);
    for (unit.diagnostics) |diagnostic| {
        switch (diagnostic.code_of()) {
            .syntax, .too_dense => {},
            else => return false,
        }
    }
    var unit_buffer: [output_bytes_max]u8 = undefined;
    var unit_writer: std.Io.Writer = .fixed(&unit_buffer);
    try diagnostics.write_unit(&unit_writer, &unit);

    var tree_buffer: [output_bytes_max]u8 = undefined;
    var tree_writer: std.Io.Writer = .fixed(&tree_buffer);
    var parser = try parser_testing.parser_for(source);
    _ = try parser.parse_file();
    const tree = parser.tree();
    try diagnostics.write_errors(&tree_writer, &tree, path);
    try testing.expectEqualStrings(tree_writer.buffered(), unit_writer.buffered());
    return true;
}

test "every resilience case gives the same lines through its unit as through its tree" {
    const io = testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "test/resilience", .{ .iterate = true });
    defer directory.close(io);
    var iterator = directory.iterate();
    var count: u32 = 0;
    var compared: u32 = 0;
    var source_buffer: [source_bytes_max]u8 = undefined;
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".krt")) continue;
        assert(count < 256);
        count += 1;
        const source = try directory.readFile(io, entry.name, &source_buffer);
        if (try expect_same_lines(entry.name, source)) compared += 1;
    }
    try testing.expect(compared > 0 and compared <= count);
}

test "past the cap a unit counts its errors, and prints them as the tree's" {
    // Each `go (` lacks its name: one error a line.
    const head = "area a\n    cue b\n";
    const line = "        go (\n";
    const tail = "    end cue\nend area\n";
    const lines = 300;
    var source_buffer: [head.len + line.len * lines + tail.len]u8 = undefined;
    @memcpy(source_buffer[0..head.len], head);
    for (0..lines) |index| {
        @memcpy(source_buffer[head.len + index * line.len ..][0..line.len], line);
    }
    @memcpy(source_buffer[source_buffer.len - tail.len ..], tail);
    try testing.expect(try expect_same_lines("many.krt", &source_buffer));
    const unit = try build("many.krt", &source_buffer);
    try testing.expectEqual(@as(usize, 256), unit.diagnostics.len);
    try testing.expectEqual(@as(u32, lines - 256), unit.diagnostics_dropped);
}

test "a parse that fills a buffer gives one diagnostic of the whole file" {
    const line = "var a = 1\n";
    var source: [line.len * 16]u8 = undefined;
    for (0..16) |index| @memcpy(source[index * line.len ..][0..line.len], line);
    var buffers = buffers_for(source.len);
    // An empty file's lengths: too short for this one's tokens.
    const short: parser_module.BufferLengths = .of(0);
    buffers.parse.token_tags = buffers.parse.token_tags[0..short.tokens];
    buffers.parse.token_starts = buffers.parse.token_starts[0..short.tokens];
    const unit = try unit_build.build("dense.krt", &source, buffers);
    try testing.expectEqual(@as(usize, 1), unit.diagnostics.len);
    try testing.expect(unit.diagnostics[0].position.is_none());

    var expected_buffer: [256]u8 = undefined;
    var expected: std.Io.Writer = .fixed(&expected_buffer);
    try diagnostics.write_buffer_full(&expected, "dense.krt", error.TokenBufferFull);
    var actual_buffer: [256]u8 = undefined;
    var actual: std.Io.Writer = .fixed(&actual_buffer);
    try diagnostics.write_unit(&actual, &unit);
    try testing.expectEqualStrings(expected.buffered(), actual.buffered());
}

test "every sample builds a unit without diagnostics, whose dump is its golden file" {
    const samples = try sample_testing.load_samples();
    for (samples) |sample| {
        const unit = try build(sample.story_path, sample.text);
        if (unit.diagnostics.len > 0) {
            var buffer: [4096]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            try diagnostics.write_unit(&writer, &unit);
            std.debug.print("{s}:\n{s}", .{ sample.path, writer.buffered() });
            return error.TestUnexpectedResult;
        }
        try testing.expectEqualStrings(sample.story_path, unit.path_text());
        // `samples/story/market/market.krt` has the golden file
        // `samples/story/market/market.dump`.
        var name_buffer: [256]u8 = undefined;
        const stem = sample.path[0 .. sample.path.len - ".krt".len];
        const name = try std.fmt.bufPrint(&name_buffer, "samples/{s}.dump", .{stem});
        try unit_testing.expect_golden(&unit, name);
    }
}

var image_buffer: [256 * 1024]u8 align(unit_image.section_alignment) = undefined;
var again_buffer: [256 * 1024]u8 = undefined;

/// The hash of `source`'s image, built at `path`.
fn image_hash(path: []const u8, source: []const u8) !u64 {
    const unit = try build(path, source);
    assert(unit_image.image_bytes(&unit) <= image_buffer.len);
    var writer: std.Io.Writer = .fixed(&image_buffer);
    try unit_image.write(&unit, &writer);
    return std.hash.Wyhash.hash(0, writer.buffered());
}

test "every sample builds the same image each time, and round-trips through it" {
    const samples = try sample_testing.load_samples();
    var hashes: [sample_testing.samples_max]u64 = undefined;
    assert(samples.len <= hashes.len);
    for (samples, 0..) |sample, index| {
        hashes[index] = try image_hash(sample.story_path, sample.text);
    }
    // Backwards, so each build finds another file's leftovers in the buffers.
    var index = samples.len;
    while (index > 0) {
        index -= 1;
        const sample = samples[index];
        try testing.expectEqual(hashes[index], try image_hash(sample.story_path, sample.text));
        try expect_round_trip(sample.story_path, sample.text);
    }
}

/// Builds the unit of `source` at `path`, and loads and views it from its image: the same
/// unit, whose image is the same bytes.
fn expect_round_trip(path: []const u8, source: []const u8) !void {
    const unit = try build(path, source);
    assert(unit_image.image_bytes(&unit) <= image_buffer.len);
    var writer: std.Io.Writer = .fixed(&image_buffer);
    try unit_image.write(&unit, &writer);
    const image = writer.buffered();
    const loaded = try unit_image.load(image, unit_testing.loaded.buffers(source.len));
    try unit_testing.expect_equal_units(&unit, &loaded);
    // A view of the image, without a copy, holds the same unit too.
    const viewed = try unit_image.view_trusted(@alignCast(image));
    try unit_testing.expect_equal_units(&unit, &viewed);
    var again: std.Io.Writer = .fixed(&again_buffer);
    try unit_image.write(&loaded, &again);
    try testing.expectEqualSlices(u8, image, again.buffered());
}

fn build_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [4096]u8 = undefined;
    try expect_round_trip("fuzz.krt", input[0..smith.slice(&input)]);
}

test "fuzz: any bytes build a unit, which round-trips through its image" {
    const corpus: []const []const u8 = &.{ "", "area a\n", "| {\n\xff" };
    try testing.fuzz({}, build_any, .{ .corpus = corpus });
}

fn build_mutated_sample(samples: []const sample_testing.Sample, smith: *testing.Smith) !void {
    assert(samples.len > 0);
    const sample = samples[smith.index(samples.len)].text;
    var buffer: [source_bytes_max]u8 = undefined;
    assert(sample.len + sample_testing.mutations_max <= buffer.len);
    @memcpy(buffer[0..sample.len], sample);
    const length = sample_testing.mutate(smith, &buffer, sample.len);
    try expect_round_trip("fuzz.krt", buffer[0..length]);
}

test "fuzz: a mutated sample builds a unit, which round-trips through its image" {
    const samples = try sample_testing.load_samples();
    const corpus: []const []const u8 = &.{ "", "\x05\x00\x01", "abcdefgh" };
    try testing.fuzz(samples, build_mutated_sample, .{ .corpus = corpus });
}

comptime {
    assert(limits.file_bytes_max >= source_bytes_max);
}
