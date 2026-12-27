//! A unit: one `.krt` file compiled alone (M2), in the manner of Zig's AstGen. It is a pure
//! function of the file's path in the story and its bytes: names stay unresolved, and no
//! other file is read. The linker (M3) joins a story's units, and the Godot importer stores
//! one per file, as bytes (unit_image.zig).
//!
//! A unit holds only indices into its own sections, never pointers, so its sections are the
//! whole unit. It holds no source, tokens or tree: whatever must be reported later carries a
//! position (line, column and byte offset), so a unit's errors print without the source.
//!
//! The sections so far: the string table (unit_strings.zig) and the positions. Each later
//! step of M2 adds its own.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const unit_strings = @import("unit_strings.zig");

pub const StringId = unit_strings.StringId;
pub const Strings = unit_strings.Strings;
pub const PositionIndex = core.Index("position");

/// The longest path a unit takes: a story's folders (at most `limits.folder_depth_max`) and
/// the file's name, joined by `/`.
pub const path_bytes_max: u32 = 1024;

/// Where something stands in the source: its byte offset, and its line and column counted
/// from 1, the column in code points (core.source_place).
pub const Position = extern struct {
    offset: u32,
    line: u32,
    column: u32,

    /// Whether the position can stand in a source of `source_bytes` bytes: a line or column
    /// is never more than one past its offset.
    pub fn fits(position: Position, source_bytes: u32) bool {
        assert(source_bytes <= limits.file_bytes_max);
        if (position.offset > source_bytes) return false;
        if (position.line == 0 or position.column == 0) return false;
        return position.line <= position.offset + 1 and position.column <= position.offset + 1;
    }
};

pub const Unit = struct {
    /// The file's path in the story, as `story.krt` or `market/square.krt`.
    path: StringId,
    /// `std.hash.Wyhash` with seed 0 over the file's bytes: what the unit was built from.
    source_hash: u64,
    source_bytes: u32,
    strings: Strings,
    positions: []const Position,

    pub fn path_text(unit: *const Unit) []const u8 {
        assert(unit.path.to_int() < unit.strings.count());
        return unit.strings.get(unit.path);
    }

    pub fn position(unit: *const Unit, index: PositionIndex) Position {
        assert(index.to_int() < unit.positions.len);
        const result = unit.positions[index.to_int()];
        assert(result.fits(unit.source_bytes));
        return result;
    }
};

/// How long a unit's buffers are for a file of `source_bytes` bytes. Every string is a piece
/// of the source or the path, and each position stands for a token or a node at most; M2.9
/// measures these against the densest inputs, as parser.BufferLengths was.
pub const UnitLengths = struct {
    string_bytes: u32,
    strings: u32,
    positions: u32,

    pub const base = 64;

    pub fn of(source_bytes: u32) UnitLengths {
        assert(source_bytes <= limits.file_bytes_max);
        const lengths: UnitLengths = .{
            .string_bytes = source_bytes + path_bytes_max + base,
            .strings = source_bytes + base,
            .positions = 2 * source_bytes + base,
        };
        assert(lengths.strings >= 2 and lengths.positions >= 1);
        return lengths;
    }

    pub fn string_slots(lengths: UnitLengths) u32 {
        return unit_strings.slots_for(lengths.strings);
    }
};

/// The caller's storage for one unit, at least `UnitLengths.of(source_bytes)` long each.
pub const Buffers = struct {
    string_bytes: []u8,
    string_ends: []u32,
    string_slots: []u32,
    positions: []Position,

    pub fn fit(buffers: *const Buffers, lengths: UnitLengths) bool {
        return buffers.string_bytes.len >= lengths.string_bytes and
            buffers.string_ends.len >= lengths.strings and
            buffers.string_slots.len >= lengths.string_slots() and
            buffers.positions.len >= lengths.positions;
    }
};

pub const Error = unit_strings.Builder.Error || error{ PathTooLong, PositionBufferFull };

/// Fills a unit's sections; nothing is allocated.
pub const Builder = struct {
    buffers: Buffers,
    strings: unit_strings.Builder,
    path: StringId,
    source_hash: u64,
    source_bytes: u32,
    positions_count: u32 = 0,

    pub fn init(buffers: Buffers, path: []const u8, source: []const u8) Error!Builder {
        assert(source.len <= limits.file_bytes_max);
        assert(path.len > 0);
        if (path.len > path_bytes_max) return error.PathTooLong;
        var strings: unit_strings.Builder = .init(.{
            .bytes = buffers.string_bytes,
            .ends = buffers.string_ends,
            .slots = buffers.string_slots,
        });
        const path_id = try strings.intern(path);
        return .{
            .buffers = buffers,
            .strings = strings,
            .path = path_id,
            .source_hash = std.hash.Wyhash.hash(0, source),
            .source_bytes = @intCast(source.len),
        };
    }

    pub fn add_position(builder: *Builder, position: Position) Error!PositionIndex {
        assert(position.fits(builder.source_bytes));
        assert(builder.positions_count <= builder.buffers.positions.len);
        if (builder.positions_count == builder.buffers.positions.len) {
            return error.PositionBufferFull;
        }
        builder.buffers.positions[builder.positions_count] = position;
        builder.positions_count += 1;
        return .from_int(builder.positions_count - 1);
    }

    /// The unit so far.
    pub fn unit(builder: *const Builder) Unit {
        assert(builder.positions_count <= builder.buffers.positions.len);
        const strings = builder.strings.strings();
        assert(builder.path.to_int() < strings.count());
        return .{
            .path = builder.path,
            .source_hash = builder.source_hash,
            .source_bytes = builder.source_bytes,
            .strings = strings,
            .positions = builder.buffers.positions[0..builder.positions_count],
        };
    }
};

const testing = std.testing;

test "a unit holds its path, its source's hash and size, and its positions" {
    const source = "var coins = 7\n";
    const lengths: UnitLengths = .of(source.len);
    var string_bytes: [2048]u8 = undefined;
    var string_ends: [128]u32 = undefined;
    var string_slots: [256]u32 = undefined;
    var positions: [128]Position = undefined;
    const buffers: Buffers = .{
        .string_bytes = &string_bytes,
        .string_ends = &string_ends,
        .string_slots = &string_slots,
        .positions = &positions,
    };
    try testing.expect(buffers.fit(lengths));
    var builder: Builder = try .init(buffers, "story.krt", source);
    const at = try builder.add_position(.{ .offset = 4, .line = 1, .column = 5 });
    const unit = builder.unit();
    try testing.expectEqualStrings("story.krt", unit.path_text());
    try testing.expectEqual(std.hash.Wyhash.hash(0, source), unit.source_hash);
    try testing.expectEqual(@as(u32, 14), unit.source_bytes);
    try testing.expectEqual(@as(u32, 5), unit.position(at).column);
}

test "a full position buffer and a long path are errors" {
    var string_bytes: [2048]u8 = undefined;
    var string_ends: [4]u32 = undefined;
    var string_slots: [8]u32 = undefined;
    var positions: [1]Position = undefined;
    const buffers: Buffers = .{
        .string_bytes = &string_bytes,
        .string_ends = &string_ends,
        .string_slots = &string_slots,
        .positions = &positions,
    };
    var builder: Builder = try .init(buffers, "a.krt", "x");
    _ = try builder.add_position(.{ .offset = 0, .line = 1, .column = 1 });
    const second = builder.add_position(.{ .offset = 1, .line = 1, .column = 2 });
    try testing.expectError(error.PositionBufferFull, second);
    const long: [path_bytes_max + 1]u8 = @splat('a');
    try testing.expectError(error.PathTooLong, Builder.init(buffers, &long, "x"));
}

test "a position fits a source when its line and column can stand at its offset" {
    try testing.expect((Position{ .offset = 0, .line = 1, .column = 1 }).fits(0));
    try testing.expect(!(Position{ .offset = 1, .line = 1, .column = 1 }).fits(0));
    try testing.expect(!(Position{ .offset = 0, .line = 0, .column = 1 }).fits(5));
    try testing.expect(!(Position{ .offset = 2, .line = 4, .column = 1 }).fits(5));
}
