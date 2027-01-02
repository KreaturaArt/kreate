//! A mod's bundle (bundle_mod.zig): its packs load as they were written, stored and deflated,
//! and what isn't one is a named fault. A fuzz target loads one with a few bytes changed.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const bundle_mod = @import("bundle_mod.zig");
const bundle_table = @import("bundle_table.zig");
const bundle_testing = @import("bundle_test.zig");
const data_pack = @import("data_pack.zig");
const memory_carver = @import("memory_carver.zig");
const sample_testing = @import("sample_testing.zig");

const Code = core.languages.Code;
const Diagnostic = bundle_mod.Diagnostic;
const ModBundle = bundle_mod.ModBundle;
const Parts = bundle_mod.Parts;

/// A pack of the two texts of `wares.ziggy`, each of one form, in the language `code`.
fn pack_of(comptime code: []const u8, comptime sign: []const u8) data_pack.Parts {
    const start = "wares.ziggy".len;
    return .{
        .languages = &.{comptime Code.of(code)},
        .files = &.{7},
        .texts = &.{
            .{ .file = 0, .node = 2, .forms = .{ .start = 1, .count = 1 } },
            .{ .file = 0, .node = 4, .forms = .{ .start = 2, .count = 1 } },
        },
        .string_bytes = "wares.ziggy" ++ sign ++ sign,
        .string_ends = &.{ start, start + sign.len, start + 2 * sign.len },
    };
}

/// Long enough that deflate makes both smaller.
const packs = [_]data_pack.Parts{
    pack_of("de", "Gewürze aus allen Häfen, Gewürze aus allen Häfen"),
    pack_of("fr", "Des épices de tous les ports, des épices de tous les ports"),
};

const room = 4096;
var image: [room]u8 align(8) = undefined;
var load_memory: [64 * 1024]u8 align(memory_carver.alignment_max) = undefined;

fn bytes_of(parts: *const Parts, buffer: []align(8) u8) ![]align(8) u8 {
    try testing.expect(bundle_mod.fits_limits(parts));
    var writer: std.Io.Writer = .fixed(buffer);
    try bundle_mod.write(parts, &writer);
    try testing.expectEqual(bundle_mod.image_bytes(parts), writer.end);
    return buffer[0..writer.end];
}

fn load_mod(bytes: []const u8, diagnostic: ?*Diagnostic) bundle_mod.Fault!ModBundle {
    const size = try ModBundle.memory_bytes(bytes, diagnostic);
    assert(size <= load_memory.len);
    return ModBundle.load(bytes, load_memory[0..@intCast(size)], diagnostic);
}

test "a mod's bundle loads as it was written, stored and deflated" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const stored: Parts = .{ .packs = &packs };
    const deflated: Parts = .{
        .packs = &packs,
        .deflated = try bundle_mod.deflate(arena_state.allocator(), &stored),
    };
    for (deflated.deflated) |bytes| try testing.expect(bytes != null);
    try testing.expect(bundle_mod.image_bytes(&deflated) < bundle_mod.image_bytes(&stored));
    for ([_]*const Parts{ &stored, &deflated }) |parts| {
        const bundle = try load_mod(try bytes_of(parts, &image), null);
        try testing.expectEqual(packs.len, bundle.packs.len);
        for (packs, bundle.packs) |expected, pack| {
            try testing.expectEqualDeep(expected, pack.parts);
        }
        try testing.expectEqualStrings("fr", bundle.packs[1].code());
    }
}

test "what is no mod's bundle, or has a pack that isn't right, is a named fault" {
    var diagnostic: Diagnostic = .{};
    try testing.expectError(error.NotABundle, load_mod("KREATEDP", &diagnostic));
    try testing.expectEqual(null, diagnostic.entry);
    const bytes = try bytes_of(&.{ .packs = &packs }, &image);
    const entries = bundle_testing.entries_of(bytes);

    // A story's bundle and a mod's are told apart.
    const as_story = bundle_testing.load_bundle(testing.allocator, bytes, &diagnostic);
    try testing.expectError(error.WrongBundleKind, as_story);
    const header = bundle_testing.header_of(bytes);
    header.kind = @backingInt(bundle_table.Kind.story);
    try testing.expectError(error.WrongBundleKind, load_mod(bytes, &diagnostic));
    header.kind = @backingInt(bundle_table.Kind.mod);

    // A pack's own fault names its entry, and so does a language that isn't the pack's.
    bytes[entries[1].offset] ^= 1;
    bundle_testing.seal(bytes);
    try testing.expectError(error.NotADataPack, load_mod(bytes, &diagnostic));
    try testing.expectEqual(1, diagnostic.entry);
    bytes[entries[1].offset] ^= 1;
    entries[0].language = .of("ja");
    bundle_testing.seal(bytes);
    try testing.expectError(error.InvalidEntry, load_mod(bytes, &diagnostic));
    try testing.expectEqual(0, diagnostic.entry);
}

/// `bytes` load as a named fault, or as a bundle that is written back as one that loads the
/// same.
fn expect_fault_or_same(bytes: []const u8) !void {
    const size = ModBundle.memory_bytes(bytes, null) catch return;
    // A deflated entry may ask for more than there is.
    if (size > load_memory.len) return;
    const bundle = load_mod(bytes, null) catch return;
    var parts: [bundle_table.packs_max]data_pack.Parts = undefined;
    for (bundle.packs, parts[0..bundle.packs.len]) |pack, *slot| slot.* = pack.parts;
    var first: [2 * room]u8 align(8) = undefined;
    const own: Parts = .{ .packs = parts[0..bundle.packs.len] };
    if (bundle_mod.image_bytes(&own) > first.len) return;
    const written = try bytes_of(&own, &first);
    if (std.mem.eql(u8, bytes, written)) return;
    // Only a deflated entry has another form.
    try testing.expect(bytes.len < written.len);
    const again = try load_mod(written, null);
    try testing.expectEqual(bundle.packs.len, again.packs.len);
}

fn load_mutated(source: []const u8, smith: *testing.Smith) anyerror!void {
    var buffer: [room]u8 align(8) = undefined;
    @memcpy(buffer[0..source.len], source);
    const bytes: []align(8) u8 = buffer[0..sample_testing.mutate(smith, &buffer, source.len)];
    try expect_fault_or_same(bytes);
    bundle_testing.seal(bytes);
    try expect_fault_or_same(bytes);
}

test "fuzz: a mutated mod's bundle loads as a named fault or as the bundle it now is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var parts: Parts = .{ .packs = &packs };
    const deflated = try bundle_mod.deflate(arena_state.allocator(), &parts);
    // One of each coding.
    parts.deflated = &.{ null, deflated[1] };
    const bytes = try bytes_of(&parts, &image);
    assert(bytes.len + sample_testing.mutations_max <= room);
    const corpus = &.{ "", "\x05\x00\x01", "abcdefgh", "\x07\x40\x20\x00\x01\x10\x02\x03" };
    try testing.fuzz(@as([]const u8, bytes), load_mutated, .{ .corpus = corpus });
}
