//! `bundle.Bundle.load`'s faults: each field of the header and of an entry set wrong in turn
//! gives the fault that names it, and an image that its own load refuses names its entry. A
//! bundle that loads is written back as it was. Two fuzz targets load any bytes, and a
//! story's bundle with a few bytes changed.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const bundle_module = @import("bundle.zig");
const bundle_table = @import("bundle_table.zig");
const memory_carver = @import("memory_carver.zig");
const pack_image = @import("pack_image.zig");
const pack_testing = @import("pack_testing.zig");
const sample_testing = @import("sample_testing.zig");
const story_files = @import("story_files.zig");
const story_templates = @import("story_templates.zig");

const Allocator = std.mem.Allocator;
const Bundle = bundle_module.Bundle;
const Code = core.languages.Code;
const Diagnostic = bundle_module.Diagnostic;
const Entry = bundle_table.Entry;
const Fault = bundle_module.Fault;
const File = story_files.Entry;
const Fixture = pack_testing.Fixture;
const Header = bundle_table.Header;
const Parts = bundle_module.Parts;

const cast = [_]File{
    .{ .path = "cast.ziggy", .bytes = "{ \"gull\": .{ .tones = [\"dry\"] } }\n" },
    .{ .path = "cast.ziggy-schema", .bytes = story_templates.cast.schema },
};

/// The places of the entries in the bundle of `story_of`.
pub const entry_linked = 0;
pub const entry_german = 1;
pub const entry_japanese = 3;
pub const entry_cast = 4;
pub const entry_schema = 5;
pub const entries_count = 6;

/// The story of pack_testing.zig in its four languages, with a cast.
pub const Story = struct {
    fixture: Fixture,
    parts: Parts,
    bytes: []align(8) u8,

    pub fn init(arena: Allocator) !Story {
        const files = try std.mem.concat(arena, File, &.{ &cast, &pack_testing.files });
        var fixture: Fixture = try .init_files(arena, files);
        try fixture.translate("de", &pack_testing.german);
        try fixture.translate("de_AT", &pack_testing.austrian);
        try fixture.add_catalog(pack_testing.words_path, pack_testing.german_words);
        const languages = fixture.linked.languages[1..];
        const packs = try arena.alloc(pack_image.Parts, languages.len);
        for (packs, languages) |*pack, *code| {
            pack.* = (try fixture.load(try fixture.pack_bytes(code.text()))).parts;
        }
        const parts: Parts = .{ .linked = fixture.linked, .packs = packs, .files = &cast };
        const bytes = try bytes_of(arena, &parts);
        assert(header_of(bytes).entries_count == entries_count);
        return .{ .fixture = fixture, .parts = parts, .bytes = bytes };
    }
};

pub fn bytes_of(arena: Allocator, parts: *const Parts) ![]align(8) u8 {
    const size: usize = @intCast(bundle_module.image_bytes(parts));
    const bytes = try arena.alignedAlloc(u8, .@"8", size);
    var writer: std.Io.Writer = .fixed(bytes);
    try bundle_module.write(parts, &writer);
    try testing.expectEqual(size, writer.end);
    return bytes;
}

pub fn header_of(bytes: []align(8) u8) *Header {
    return std.mem.bytesAsValue(Header, bytes[0..@sizeOf(Header)]);
}

pub fn entries_of(bytes: []align(8) u8) []Entry {
    const end = bundle_table.names_start(header_of(bytes).entries_count);
    return @alignCast(std.mem.bytesAsSlice(Entry, bytes[@sizeOf(Header)..end]));
}

/// Makes the header's size and hash those of `bytes`, so that a check past them finds what
/// is wrong.
pub fn seal(bytes: []align(8) u8) void {
    assert(bytes.len >= @sizeOf(Header));
    const header = header_of(bytes);
    header.bundle_bytes = bytes.len;
    header.hash = std.hash.Wyhash.hash(0, bytes[@sizeOf(Header)..]);
}

pub fn load_bundle(arena: Allocator, bytes: []const u8, diagnostic: ?*Diagnostic) !Bundle {
    const size = try Bundle.memory_bytes(bytes, diagnostic);
    const memory = try arena.alignedAlloc(u8, .@"8", @intCast(size));
    return Bundle.load(bytes, memory, diagnostic);
}

/// The sealed `bytes` are a fault, of the entry `entry` or of the bundle as a whole.
pub fn expect_fault(arena: Allocator, bytes: []align(8) u8, fault: Fault, entry: ?u32) !void {
    seal(bytes);
    var diagnostic: Diagnostic = .{};
    try testing.expectError(fault, load_bundle(arena, bytes, &diagnostic));
    try testing.expectEqual(entry, diagnostic.entry);
}

/// What `bundle` was written from.
pub fn parts_of(arena: Allocator, bundle: *const Bundle) !Parts {
    const packs = try arena.alloc(pack_image.Parts, bundle.packs.len);
    for (packs, bundle.packs) |*parts, *pack| parts.* = pack.parts;
    return .{ .linked = bundle.linked, .packs = packs, .files = bundle.files };
}

test "a bundle loads what it was written from, and is written back as it was" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    try testing.expectEqualSlices(u8, story.bytes, try bytes_of(arena, &story.parts));
    const size = try Bundle.memory_bytes(story.bytes, null);
    const memory = try arena.alignedAlloc(u8, .@"8", @intCast(size));
    const trusted = try Bundle.load_trusted(story.bytes, memory);
    const loaded = try load_bundle(arena, story.bytes, null);
    for ([_]*const Bundle{ &trusted, &loaded }) |bundle| {
        const parts = try parts_of(arena, bundle);
        try testing.expectEqualSlices(u8, story.bytes, try bytes_of(arena, &parts));
        try testing.expectEqual(null, bundle.pack("en"));
        try testing.expectEqual(null, bundle.pack("fr"));
        try testing.expectEqual(&bundle.packs[1], bundle.pack("de_AT").?);
        try testing.expectEqualDeep(@as([]const File, &cast), bundle.files);
        // A stored file is read where it stands.
        const offset = entries_of(story.bytes)[entry_cast].offset;
        try testing.expectEqual(story.bytes[offset..].ptr, bundle.files[0].bytes.ptr);
    }
}

test "a story in one language without a cast is a bundle of one entry" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture: Fixture = try .init_files(arena, &.{.{
        .path = "story.krt",
        .bytes = "area pier\ncue ferry\n    | No ferry today.\nend cue\nend area\n",
    }});
    const parts: Parts = .{ .linked = fixture.linked, .packs = &.{}, .files = &.{} };
    const bytes = try bytes_of(arena, &parts);
    try testing.expectEqual(1, header_of(bytes).entries_count);
    const bundle = try load_bundle(arena, bytes, null);
    try testing.expectEqual(0, bundle.packs.len);
    try testing.expectEqual(0, bundle.files.len);
}

test "the header's faults, in order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const bytes = story.bytes;
    const header = header_of(bytes);
    const right = header.*;
    try testing.expectError(error.NotABundle, load_bundle(arena, "", null));
    const cuts = [_]struct { u32, Fault }{
        .{ @sizeOf(Header) - 1, error.NotABundle },
        .{ @sizeOf(Header), error.BundleTruncated },
        .{ @intCast(bytes.len - 8), error.BundleTruncated },
    };
    for (cuts) |cut| {
        const length, const fault = cut;
        try testing.expectError(fault, load_bundle(arena, bytes[0..length], null));
    }
    // From the last that is checked to the first: each fault comes before those after it.
    header.hash ^= 1;
    try testing.expectError(error.BundleDamaged, load_bundle(arena, bytes, null));
    header.bundle_bytes += 8;
    try testing.expectError(error.BundleTruncated, load_bundle(arena, bytes, null));
    for ([_]u32{ @backingInt(bundle_table.Kind.mod), 2 }) |kind| {
        header.kind = kind;
        try testing.expectError(error.WrongBundleKind, load_bundle(arena, bytes, null));
    }
    header.format_version += 1;
    try testing.expectError(error.UnsupportedFormatVersion, load_bundle(arena, bytes, null));
    header.endianness = @byteSwap(header.endianness);
    try testing.expectError(error.UnsupportedEndianness, load_bundle(arena, bytes, null));
    header.magic[7] = 'X';
    try testing.expectError(error.NotABundle, load_bundle(arena, bytes, null));
    header.* = right;
    for ([_]u32{ 0, entries_count - 1, entries_count + 1, 67, 0xffff_ffff }) |count| {
        header.entries_count = count;
        seal(bytes);
        const failed = load_bundle(arena, bytes, null);
        try testing.expectError(error.InvalidEntry, failed);
    }
    header.* = right;
    _ = try load_bundle(arena, bytes, null);
    bytes[bytes.len - 1] ^= 1;
    try testing.expectError(error.BundleDamaged, load_bundle(arena, bytes, null));
}

/// One field of one entry set to a wrong value.
const Wrong = struct { u32, []const u8, u32 };

test "each field of an entry set wrong is a fault that names it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const entries = entries_of(story.bytes);
    const long = core.limits.bundle_entry_bytes_max + 1;
    const wrongs = [_]Wrong{
        .{ entry_linked, "kind", 1 },         .{ entry_german, "kind", 0 },
        .{ entry_german, "kind", 2 },         .{ entry_german, "kind", 3 },
        .{ entry_german, "kind", 4 },         .{ entry_cast, "kind", 1 },
        .{ entry_schema, "kind", 1 },         .{ entry_linked, "coding", 1 },
        .{ entry_german, "coding", 2 },       .{ entry_linked, "offset", 0 },
        .{ entry_german, "offset", 1 },       .{ entry_cast, "offset", 0xffff_ffff },
        .{ entry_linked, "stored_bytes", 8 }, .{ entry_cast, "stored_bytes", 0 },
        .{ entry_german, "bytes", 0 },        .{ entry_german, "bytes", 0xffff_ffff },
    };
    inline for (wrongs) |wrong| {
        const index, const name, const value = wrong;
        const before = entries[index];
        @field(entries[index], name) = value;
        try expect_fault(arena, story.bytes, error.InvalidEntry, index);
        entries[index] = before;
    }
    // Both lengths of one entry: past the file's end, past the limit, and short by a word, so
    // that the next one stands elsewhere.
    const sizes = [_]struct { u32, u32, u32 }{
        .{ entry_linked, long - 1, entry_linked },
        .{ entry_linked, long, entry_linked },
        .{ entry_cast, core.limits.data_file_bytes_max + 1, entry_cast },
        .{ entry_german, entries[entry_german].bytes - 8, entry_german + 1 },
    };
    for (sizes) |size| {
        const index, const bytes, const named = size;
        const before = entries[index];
        entries[index].stored_bytes = bytes;
        entries[index].bytes = bytes;
        try expect_fault(arena, story.bytes, error.InvalidEntry, named);
        entries[index] = before;
    }
}

test "the languages' and the names' faults" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const entries = entries_of(story.bytes);
    var unpadded: Code = .of("de");
    unpadded.bytes[11] = 'x';
    const codes = [_]struct { u32, Code }{
        .{ entry_linked, .of("en") },      .{ entry_cast, .of("de") },
        .{ entry_german, unpadded },       .{ entry_german, Entry.no_language },
        // Known, and not the story's next: `de_AT` is there twice then.
        .{ entry_german, .of("fr") },      .{ entry_japanese, .of("fr") },
        .{ entry_japanese, .of("de_AT") }, .{ entry_german, .of("en") },
    };
    for (codes) |code| {
        const index, const language = code;
        const before = entries[index];
        entries[index].language = language;
        try expect_fault(arena, story.bytes, error.InvalidEntry, index);
        entries[index] = before;
    }
    const Name = @FieldType(Entry, "name");
    const path_bytes = entries[entry_cast].name.count;
    const names = [_]struct { u32, Name }{
        .{ entry_linked, .{ .start = 0, .count = 1 } },
        .{ entry_japanese, .{ .start = 1, .count = 0 } },
        .{ entry_cast, .{ .start = 0, .count = 0 } },
        .{ entry_cast, .{ .start = 1, .count = path_bytes } },
        .{ entry_cast, .{ .start = 0, .count = 0xffff_ffff } },
        .{ entry_schema, .{ .start = 0, .count = path_bytes } },
        .{ entry_schema, .{ .start = path_bytes, .count = 0xffff_fff0 } },
    };
    for (names) |name| {
        const index, const range = name;
        const before = entries[index];
        entries[index].name = range;
        try expect_fault(arena, story.bytes, error.InvalidEntry, index);
        entries[index] = before;
    }
    // `dast.ziggy` sorts after `cast.ziggy-schema`.
    const first = &story.bytes[bundle_table.names_start(entries_count)];
    try testing.expectEqual('c', first.*);
    first.* = 'd';
    try expect_fault(arena, story.bytes, error.InvalidEntry, entry_schema);
}

test "padding that isn't zero, and bytes after the last entry" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const entries = entries_of(story.bytes);
    // After the names, after an entry, and after the last.
    const names_end = entries[entry_linked].offset - 1;
    const cast_end = entries[entry_schema].offset - 1;
    const ends = [_]struct { u32, ?u32 }{
        .{ names_end, null },
        .{ cast_end, entry_cast },
        .{ @intCast(story.bytes.len - 1), entry_schema },
    };
    for (ends) |end| {
        const at, const entry = end;
        try testing.expectEqual(0, story.bytes[at]);
        story.bytes[at] = 1;
        try expect_fault(arena, story.bytes, error.InvalidPadding, entry);
        story.bytes[at] = 0;
    }
    const longer = try arena.alignedAlloc(u8, .@"8", story.bytes.len + 8);
    @memset(longer, 0);
    @memcpy(longer[0..story.bytes.len], story.bytes);
    try expect_fault(arena, longer, error.InvalidEntry, null);
    const shorter = story.bytes[0 .. story.bytes.len - 8];
    try expect_fault(arena, shorter, error.InvalidEntry, entry_schema);
}

test "an image's own fault names its entry" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const entries = entries_of(story.bytes);
    const linked = entries[entry_linked].offset;
    const german = entries[entry_german].offset;
    const japanese = entries[entry_japanese].offset;
    // An image starts with its magic, and its version comes next.
    const faults = [_]struct { u32, Fault, u32 }{
        .{ linked, error.NotALinkedImage, entry_linked },
        .{ linked + 8, error.UnsupportedFormatVersion, entry_linked },
        .{ german, error.NotALanguagePack, entry_german },
        .{ german + 8, error.UnsupportedFormatVersion, entry_german },
        .{ japanese + 12, error.UnsupportedEndianness, entry_japanese },
        // Its first section is the hash of its story, after the header and the table.
        .{ japanese + 24 + 15 * 8, error.PackOfAnotherStory, entry_japanese },
    };
    for (faults) |wrong| {
        const at, const fault, const entry = wrong;
        story.bytes[at] ^= 1;
        try expect_fault(arena, story.bytes, fault, entry);
        story.bytes[at] ^= 1;
    }
    // A pack in the place of another's, which its entry doesn't say.
    const packs = try arena.dupe(pack_image.Parts, story.parts.packs);
    std.mem.swap(pack_image.Parts, &packs[0], &packs[2]);
    var parts = story.parts;
    parts.packs = packs;
    const swapped = try swapped_bytes(arena, &story, &parts);
    try expect_fault(arena, swapped, error.InvalidEntry, entry_german);
}

/// The bundle of `parts`, whose packs are out of order, with the languages of `story`'s in
/// its table: `write` writes none that is wrong.
fn swapped_bytes(arena: Allocator, story: *const Story, parts: *const Parts) ![]align(8) u8 {
    var ordered = parts.*;
    ordered.packs = story.parts.packs;
    const bytes = try arena.alignedAlloc(u8, .@"8", story.bytes.len);
    @memcpy(bytes, story.bytes);
    const entries = entries_of(bytes);
    var offset = entries[entry_german].offset;
    for (parts.packs, entries[entry_german..][0..parts.packs.len]) |*pack, *entry| {
        const size: u32 = @intCast(pack_image.image_bytes(pack));
        var writer: std.Io.Writer = .fixed(bytes[offset..][0..size]);
        try pack_image.write(pack, &writer);
        entry.offset = offset;
        entry.stored_bytes = size;
        entry.bytes = size;
        offset += size;
    }
    assert(offset == entries[entry_cast].offset);
    return bytes;
}

test "a bundle without a pack, or with a tool file that no host reads, is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story: Story = try .init(arena);
    const all = try entries_with_bytes(arena, story.bytes);
    const bytes = try bundle_of(arena, .story, all);
    try testing.expectEqualSlices(u8, story.bytes, bytes);
    const short = try bundle_of(arena, .story, all[0..entry_japanese]);
    try expect_fault(arena, short, error.InvalidEntry, null);
    const alone = try bundle_of(arena, .story, all[0..entry_schema]);
    try expect_fault(arena, alone, error.InvalidToolFile, entry_cast);
    const more = try arena.dupe(Made, all);
    more[entry_schema].name = "cast.ziggy-schemas";
    const renamed = try bundle_of(arena, .story, more);
    try expect_fault(arena, renamed, error.InvalidToolFile, entry_schema);
    more[entry_schema] = all[entry_schema];
    more[entry_cast].bytes = "{ \"gull\": .{ .tones = 3 } }";
    const broken = try bundle_of(arena, .story, more);
    try expect_fault(arena, broken, error.InvalidToolFile, entry_cast);
    more[entry_cast] = all[entry_cast];
    more[entry_schema].bytes = "$ = Nothing\n";
    const schema = try bundle_of(arena, .story, more);
    try expect_fault(arena, schema, error.InvalidToolFile, entry_schema);
    more[entry_schema] = all[entry_cast];
    const twice = try bundle_of(arena, .story, more);
    try expect_fault(arena, twice, error.InvalidEntry, entry_schema);
    const third = try std.mem.concat(arena, Made, &.{ all, &.{
        .{ .kind = .tool_file, .name = "snippets.ziggy", .bytes = "" },
    } });
    try expect_fault(
        arena,
        try bundle_of(arena, .story, third),
        error.InvalidToolFile,
        entries_count,
    );
}

/// An entry to make a bundle of that `bundle.write` doesn't: of any kind, in any order.
pub const Made = struct {
    kind: bundle_table.EntryKind,
    language: Code = Entry.no_language,
    name: []const u8 = "",
    /// As the file has them.
    bytes: []const u8,
    /// Once unpacked, for a deflated entry.
    unpacked_bytes: ?u32 = null,
};

pub fn entries_with_bytes(arena: Allocator, bytes: []align(8) u8) ![]Made {
    const entries = entries_of(bytes);
    const made = try arena.alloc(Made, entries.len);
    const names = bytes[bundle_table.names_start(@intCast(entries.len))..];
    for (made, entries) |*own, *entry| own.* = .{
        .kind = entry.kind_of(),
        .language = entry.language,
        .name = names[entry.name.start..][0..entry.name.count],
        .bytes = bytes[entry.offset..][0..entry.stored_bytes],
        .unpacked_bytes = if (entry.is_deflated()) entry.bytes else null,
    };
    return made;
}

pub fn bundle_of(arena: Allocator, kind: bundle_table.Kind, made: []const Made) ![]align(8) u8 {
    const zeros: [8]u8 = @splat(0);
    var names: std.ArrayList(u8) = .empty;
    for (made) |*own| try names.appendSlice(arena, own.name);
    const names_bytes = names.items.len;
    try names.appendSlice(arena, zeros[0 .. (8 - names_bytes % 8) % 8]);
    var payload: std.ArrayList(u8) = .empty;
    const entries = try arena.alloc(Entry, made.len);
    const start = bundle_table.names_start(@intCast(made.len)) + names.items.len;
    var name_start: u32 = 0;
    for (made, entries) |*own, *entry| {
        const size: u32 = @intCast(own.bytes.len);
        const name_bytes: u32 = @intCast(own.name.len);
        entry.* = .{
            .kind = @backingInt(own.kind),
            .coding = @intFromBool(own.unpacked_bytes != null),
            .language = own.language,
            .name = if (name_bytes == 0) .empty else .{ .start = name_start, .count = name_bytes },
            .offset = @intCast(start + payload.items.len),
            .stored_bytes = size,
            .bytes = own.unpacked_bytes orelse size,
        };
        name_start += name_bytes;
        try payload.appendSlice(arena, own.bytes);
        try payload.appendSlice(arena, zeros[0 .. (8 - own.bytes.len % 8) % 8]);
    }
    const header: Header = .{
        .magic = bundle_table.magic.*,
        .format_version = bundle_table.format_version,
        .endianness = 0x0102_0304,
        .kind = @backingInt(kind),
        .entries_count = @intCast(made.len),
        .bundle_bytes = 0,
        .hash = 0,
    };
    const bytes = try arena.alignedAlloc(u8, .@"8", start + payload.items.len);
    var writer: std.Io.Writer = .fixed(bytes);
    try writer.writeAll(std.mem.asBytes(&header));
    try writer.writeAll(std.mem.sliceAsBytes(entries));
    try writer.writeAll(names.items);
    try writer.writeAll(payload.items);
    assert(writer.end == bytes.len);
    seal(bytes);
    return bytes;
}

test "a mod's table has data packs alone, one for a language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const german: Made = .{ .kind = .data_pack, .language = .of("de"), .bytes = "abc" };
    const french: Made = .{ .kind = .data_pack, .language = .of("fr"), .bytes = "" };
    const file: Made = .{ .kind = .tool_file, .name = "cast.ziggy", .bytes = "" };
    const bytes = try bundle_of(arena, .mod, &.{ german, french });
    var diagnostic: Diagnostic = .{};
    const table = try bundle_table.read(bytes, .mod, &diagnostic);
    try testing.expectEqual(2, table.count_of(.data_pack));
    try testing.expectEqualStrings("abc", table.stored_of(&table.entries()[0]));
    try testing.expectEqual(.data_pack, table.entries()[1].kind_of());
    const wrong = error.WrongBundleKind;
    try testing.expectError(wrong, bundle_table.read(bytes, .story, &diagnostic));
    for ([_][]const Made{ &.{ german, german }, &.{ german, file } }) |made| {
        const refused = try bundle_of(arena, .mod, made);
        const failed = bundle_table.read(refused, .mod, &diagnostic);
        try testing.expectError(error.InvalidEntry, failed);
        try testing.expectEqual(1, diagnostic.entry);
    }
    // A story has a linked story first.
    const headless = try bundle_of(arena, .story, &.{file});
    try expect_fault(arena, headless, error.InvalidEntry, 0);
}

const room = 64 * 1024;
var load_memory: [2 * 1024 * 1024]u8 align(memory_carver.alignment_max) = undefined;
var rewritten: [1024 * 1024]u8 = undefined;
var rewritten_again: [1024 * 1024]u8 = undefined;

/// `bytes` load as a named fault, or as a bundle that is written back as they are; with a
/// deflated entry, as one that loads from what it is written back as, every entry stored.
/// Whether they load.
pub fn expect_fault_or_same(bytes: []const u8) !bool {
    const first = try rewrite(bytes, &rewritten) orelse return false;
    if (std.mem.eql(u8, bytes, first)) return true;
    try testing.expect(has_deflated(bytes));
    const again = try rewrite(first, &rewritten_again) orelse return error.TestUnexpectedResult;
    try testing.expectEqualSlices(u8, first, again);
    return true;
}

fn has_deflated(bytes: []const u8) bool {
    var diagnostic: Diagnostic = .{};
    const table = bundle_table.read(bytes, .story, &diagnostic) catch unreachable;
    for (table.entries()) |*entry| if (entry.is_deflated()) return true;
    return false;
}

/// What the bundle `bytes` is written back as, every entry stored, into `buffer`; null for
/// one that is a fault, or is deflated and larger than the buffers.
fn rewrite(bytes: []const u8, buffer: []u8) !?[]const u8 {
    const size = Bundle.memory_bytes(bytes, null) catch return null;
    if (size > load_memory.len) {
        try testing.expect(has_deflated(bytes));
        return null;
    }
    const memory = load_memory[0..@intCast(size)];
    const bundle = Bundle.load(bytes, memory, null) catch return null;
    var packs: [bundle_table.packs_max]pack_image.Parts = undefined;
    for (bundle.packs, packs[0..bundle.packs.len]) |*pack, *parts| parts.* = pack.parts;
    const parts: Parts = .{
        .linked = bundle.linked,
        .packs = packs[0..bundle.packs.len],
        .files = bundle.files,
    };
    if (bundle_module.image_bytes(&parts) > buffer.len) return null;
    var writer: std.Io.Writer = .fixed(buffer);
    try bundle_module.write(&parts, &writer);
    return writer.buffered();
}

test "a bundle with any byte of its header, its table or its names changed is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story: Story = try .init(arena_state.allocator());
    const bytes = story.bytes;
    assert(bytes.len <= room);
    try testing.expect(try expect_fault_or_same(bytes));
    const right = header_of(bytes).*;
    for (bytes[0..entries_of(bytes)[entry_linked].offset], 0..) |*byte, at| {
        const before = byte.*;
        for ([_]u8{ before ^ 1, before +% 0x10, ~before }) |changed| {
            byte.* = changed;
            try testing.expect(!try expect_fault_or_same(bytes));
            if (at < @sizeOf(Header)) continue;
            seal(bytes);
            try testing.expect(!try expect_fault_or_same(bytes));
        }
        byte.* = before;
        header_of(bytes).* = right;
    }
    try testing.expect(try expect_fault_or_same(bytes));
}

fn load_any(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [4096]u8 align(8) = undefined;
    const length = smith.slice(&buffer);
    _ = try expect_fault_or_same(buffer[0..length]);
    // With a header that holds and entries that nearly do, what reads them is reached too.
    const count = smith.valueRangeAtMost(u32, 1, 8);
    const start = bundle_table.names_start(count);
    @memset(buffer[@min(length, start)..start], 0);
    const end = @max(std.mem.alignForward(usize, length, 8), start);
    @memset(buffer[@max(length, start)..end], 0);
    const bytes = buffer[0..end];
    header_of(bytes).* = .{
        .magic = bundle_table.magic.*,
        .format_version = bundle_table.format_version,
        .endianness = 0x0102_0304,
        .kind = @backingInt(bundle_table.Kind.story),
        .entries_count = count,
        .bundle_bytes = 0,
        .hash = 0,
    };
    shape_entries(smith, bytes);
    seal(bytes);
    _ = try expect_fault_or_same(bytes);
}

/// Gives the entries of `bytes` kinds, languages, names and places, most of them right.
fn shape_entries(smith: *testing.Smith, bytes: []align(8) u8) void {
    const entries = entries_of(bytes);
    const codes = [_]Code{ .of("de"), .of("fr"), .of("ja"), Entry.no_language };
    // At most 7 names of a letter each, padded to a word.
    assert(entries.len <= 8);
    const has_files = smith.value(bool);
    const kind_max: u32 = if (has_files) 2 else 1;
    const start = bundle_table.names_start(@intCast(entries.len));
    var at: u32 = @min(start + @as(u32, if (has_files) 8 else 0), @as(u32, @intCast(bytes.len)));
    var name_start: u32 = 0;
    for (entries, 0..) |*entry, index| {
        if (smith.eosWeightedSimple(15, 1)) continue;
        const kind: u32 = if (index == 0) 0 else smith.valueRangeAtMost(u32, 1, kind_max);
        const is_file = kind == @backingInt(bundle_table.EntryKind.tool_file);
        const left: u32 = @intCast(bytes.len - at);
        const size = smith.valueRangeAtMost(u32, 0, left);
        entry.* = .{
            .kind = kind,
            .coding = 0,
            .language = if (kind == 1) codes[smith.index(codes.len)] else Entry.no_language,
            .name = if (is_file) .{ .start = name_start, .count = 1 } else .empty,
            .offset = at,
            .stored_bytes = size,
            .bytes = size,
        };
        name_start += entry.name.count;
        at = @min(std.mem.alignForward(u32, at + size, 8), @as(u32, @intCast(bytes.len)));
    }
}

test "fuzz: any bytes load as a named fault or as the bundle they are" {
    const words: [256]u8 = @splat(0);
    try testing.fuzz({}, load_any, .{ .corpus = &.{ "", "KREATEBN", &words } });
}

pub fn load_mutated(source: []const u8, smith: *testing.Smith) anyerror!void {
    var buffer: [room]u8 align(8) = undefined;
    @memcpy(buffer[0..source.len], source);
    const bytes = buffer[0..sample_testing.mutate(smith, &buffer, source.len)];
    _ = try expect_fault_or_same(bytes);
    // With its size and its hash right, what is past the header is read too.
    seal(bytes);
    _ = try expect_fault_or_same(bytes);
}

test "fuzz: a mutated bundle loads as a named fault or as the bundle it now is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story: Story = try .init(arena_state.allocator());
    assert(story.bytes.len + sample_testing.mutations_max <= room);
    const corpus = &.{ "", "\x05\x00\x01", "abcdefgh", "\x07\x40\x20\x00\x01\x10\x02\x03" };
    try testing.fuzz(@as([]const u8, story.bytes), load_mutated, .{ .corpus = corpus });
}
