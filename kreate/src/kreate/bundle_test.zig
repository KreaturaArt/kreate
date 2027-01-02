//! Every sample as a bundle (spec §11.4.8), its entries stored and deflated: it loads, is
//! written back as it was, and plays as the story linked from its files does, in each of its
//! languages.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("root.zig");
const kreate_testing = @import("testing.zig");
const sample_testing = @import("sample_testing.zig");

const Allocator = std.mem.Allocator;
const Bundle = kreate.Bundle;
const File = kreate.File;
const Linked = kreate.Linked;
const Pack = kreate.Pack;
const Recorder = sample_testing.Recorder;
const Script = sample_testing.Script;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const bundle_image = compiler.bundle;

/// A sample linked from its files with its packs, and the same one from its bundle.
const Bundled = struct {
    linked: *const Linked,
    /// One for each language but the source.
    packs: []const *const Pack,
    bundle: Bundle,
};

/// The sample at `path`, built and loaded as a bundle.
fn bundle_sample(arena: Allocator, path: []const u8) !Bundled {
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const files = try compiler.story_walk.walk(io, arena, samples, path);
    const linking = try kreate_testing.linking_of(arena, files);
    const linked = linking.linked.?;
    const translations = try kreate_testing.translations_of(arena, samples, path);
    const made = try arena.create(kreate.Packs);
    try made.init(testing.allocator, arena, translations, &linking);
    const languages = linked.languages[@min(1, linked.languages.len)..];
    const packs = try arena.alloc(*const Pack, languages.len);
    const parts = try arena.alloc(compiler.pack_image.Parts, languages.len);
    for (packs, parts, languages) |*pack, *own, *code| {
        const bytes = try made.pack_bytes(code.text());
        pack.* = try kreate_testing.load_pack(arena, linked, bytes);
        own.* = pack.*.parts;
    }
    const bundle = try expect_round_trip(arena, &.{
        .linked = linked,
        .packs = parts,
        .files = try cast_of(arena, files),
    });
    return .{ .linked = linked, .packs = packs, .bundle = bundle };
}

/// The cast and its schema among `files`, if the story has one.
fn cast_of(arena: Allocator, files: []const File) ![]const File {
    var cast: std.ArrayList(File) = .empty;
    for ([_][]const u8{ "cast.ziggy", "cast.ziggy-schema" }) |path| {
        for (files) |file| {
            if (std.mem.eql(u8, file.path, path)) try cast.append(arena, file);
        }
    }
    assert(cast.items.len == 0 or cast.items.len == 2);
    return cast.items;
}

/// Writes `parts` stored and deflated, loads each bundle and writes it back to the same bytes.
/// Gives the deflated one: both hold the same story, byte for byte.
fn expect_round_trip(arena: Allocator, parts: *const bundle_image.Parts) !Bundle {
    const stored = try bytes_of(arena, parts);
    var deflated_parts = parts.*;
    deflated_parts.deflated = try bundle_image.deflate(arena, parts);
    const deflated = try bytes_of(arena, &deflated_parts);
    try testing.expect(deflated.len < stored.len);
    const loaded = [2]Bundle{ try load_bytes(arena, stored), try load_bytes(arena, deflated) };
    for (&loaded) |*bundle| {
        const packs = try arena.alloc(compiler.pack_image.Parts, bundle.packs.len);
        for (packs, bundle.packs) |*own, *pack| own.* = pack.parts;
        var own: bundle_image.Parts = .{
            .linked = bundle.linked,
            .packs = packs,
            .files = bundle.files,
        };
        try testing.expectEqualSlices(u8, stored, try bytes_of(arena, &own));
        own.deflated = try bundle_image.deflate(arena, &own);
        try testing.expectEqualSlices(u8, deflated, try bytes_of(arena, &own));
    }
    return loaded[1];
}

fn bytes_of(arena: Allocator, parts: *const bundle_image.Parts) ![]const u8 {
    try testing.expect(bundle_image.fits_limits(parts));
    const bytes = try arena.alloc(u8, @intCast(bundle_image.image_bytes(parts)));
    var writer: std.Io.Writer = .fixed(bytes);
    try bundle_image.write(parts, &writer);
    try testing.expectEqual(bytes.len, writer.end);
    return bytes;
}

fn load_bytes(arena: Allocator, bytes: []const u8) !Bundle {
    const size = try Bundle.memory_bytes(bytes, null);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    return Bundle.load(bytes, memory, null);
}

/// A story that plays a script, and what it printed.
const Player = struct {
    story: *kreate.Story,
    recorder: *Recorder,
    text: *std.Io.Writer.Allocating,

    fn init(arena: Allocator, linked: *const Linked, script: *const Script) !Player {
        const text = try arena.create(std.Io.Writer.Allocating);
        text.* = .init(arena);
        const recorder = try arena.create(Recorder);
        recorder.* = .init(&text.writer, linked, script.functions);
        const story = try kreate_testing.story_of(arena, linked, recorder.host());
        recorder.story = story;
        recorder.arena = arena;
        return .{ .story = story, .recorder = recorder, .text = text };
    }
};

/// The script plays alike on both, in the language of the pack at `place`, or in the source
/// language for null.
fn expect_plays_alike(
    arena: Allocator,
    bundled: *const Bundled,
    script: *const Script,
    place: ?usize,
) !void {
    const linked: Player = try .init(arena, bundled.linked, script);
    const loaded: Player = try .init(arena, bundled.bundle.linked, script);
    if (place) |index| {
        const pack = bundled.packs[index];
        const code = pack.parts.languages[0].text();
        try linked.story.set_language(pack);
        try loaded.story.set_language(bundled.bundle.pack(code).?);
        try testing.expectEqualStrings(code, loaded.story.language().?);
    }
    for (script.actions) |action| {
        try sample_testing.act(linked.story, linked.recorder, action);
        try sample_testing.act(loaded.story, loaded.recorder, action);
        try testing.expectEqual(try linked.story.state_hash(), try loaded.story.state_hash());
    }
    try testing.expectEqualStrings(linked.text.written(), loaded.text.written());
    try testing.expect(loaded.text.written().len > 0);
}

test "every sample's bundle plays as the story linked from its files, in each language" {
    var languages: usize = 0;
    var casts: usize = 0;
    for (&sample_testing.scripts) |*script| {
        errdefer std.debug.print("the sample is {s}\n", .{script.stem});
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const bundled = try bundle_sample(arena, script.path);
        try expect_plays_alike(arena, &bundled, script, null);
        for (0..bundled.packs.len) |place| {
            try expect_plays_alike(arena, &bundled, script, place);
        }
        languages += bundled.packs.len;
        casts += bundled.bundle.files.len / 2;
    }
    try testing.expect(languages > 0 and casts > 0);
}
