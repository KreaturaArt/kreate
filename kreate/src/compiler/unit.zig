//! A unit: one `.krt` file compiled alone (M2), in the manner of Zig's AstGen. It is a pure
//! function of the file's path in the story and its bytes: names stay unresolved, and no
//! other file is read. The linker (M3) joins a story's units, and the Godot importer stores
//! one per file, as bytes (unit_image.zig).
//!
//! A unit holds only indices into its own sections, never pointers, so its sections are the
//! whole unit. It holds no source, tokens or tree: whatever must be reported later carries a
//! position (line, column and byte offset), so a unit's errors print without the source.
//!
//! The sections so far: the string table (unit_strings.zig), the positions and the
//! diagnostics. Each later step of M2 adds its own.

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

/// At most this many diagnostics are kept per unit, in source order; past it they are only
/// counted (`Unit.diagnostics_dropped`), and printed as one line saying how many.
pub const diagnostics_max: u32 = 256;
/// The longest diagnostic message, in bytes.
pub const message_bytes_max: u32 = 256;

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

/// What kind of problem a diagnostic is; its message says the rest.
pub const DiagnosticCode = enum(u32) {
    /// What the grammar rejects, lexical errors included (spec §13.2.1, §13.2.2).
    syntax,
    /// A parser buffer filled: the file is denser than its size allows (parser.BufferLengths).
    too_dense,
};

/// A problem the unit found, in the file at `position`, or in the whole file when `position`
/// is `none`. The message is written when the unit is built, so printing it needs no source.
pub const Diagnostic = extern struct {
    /// A `DiagnosticCode`, kept as a word so a loaded image's bytes are checked before they
    /// are read as one (`code_of`).
    code: u32,
    position: PositionIndex,
    message: StringId,

    pub fn code_of(diagnostic: Diagnostic) DiagnosticCode {
        const code = std.enums.fromInt(DiagnosticCode, diagnostic.code);
        assert(code != null);
        return code.?;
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
    /// In source order, those for the whole file first.
    diagnostics: []const Diagnostic,
    /// The diagnostics past `diagnostics_max`, counted but not kept.
    diagnostics_dropped: u32,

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
        var lengths: UnitLengths = .{
            .string_bytes = source_bytes + path_bytes_max + base,
            .strings = source_bytes + base,
            .positions = 2 * source_bytes + base,
        };
        lengths.string_bytes += diagnostics_max * message_bytes_max;
        lengths.strings += diagnostics_max;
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
    diagnostics: []Diagnostic,

    pub fn fit(buffers: *const Buffers, lengths: UnitLengths) bool {
        return buffers.string_bytes.len >= lengths.string_bytes and
            buffers.string_ends.len >= lengths.strings and
            buffers.string_slots.len >= lengths.string_slots() and
            buffers.positions.len >= lengths.positions and
            buffers.diagnostics.len >= diagnostics_max;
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
    diagnostics_count: u32 = 0,
    diagnostics_dropped: u32 = 0,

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

    /// Adds a diagnostic where it belongs in source order, after those at the same offset;
    /// one for the whole file (`position` `none`) goes after the others of its kind. Past
    /// `diagnostics_max` it is only counted.
    pub fn add_diagnostic(
        builder: *Builder,
        code: DiagnosticCode,
        position: PositionIndex,
        message: []const u8,
    ) Error!void {
        assert(message.len > 0 and message.len <= message_bytes_max);
        assert(position.is_none() or position.to_int() < builder.positions_count);
        assert(builder.diagnostics_count <= diagnostics_max);
        if (builder.diagnostics_count == diagnostics_max) {
            builder.diagnostics_dropped += 1;
            return;
        }
        const diagnostic: Diagnostic = .{
            .code = @backingInt(code),
            .position = position,
            .message = try builder.strings.intern(message),
        };
        const diagnostics = builder.buffers.diagnostics;
        var at = builder.diagnostics_count;
        while (at > 0 and builder.comes_before(diagnostic, diagnostics[at - 1])) : (at -= 1) {
            diagnostics[at] = diagnostics[at - 1];
        }
        diagnostics[at] = diagnostic;
        builder.diagnostics_count += 1;
    }

    /// Counts `count` diagnostics past the cap, which were not added: kept, they would only
    /// be counted (`add_diagnostic`).
    pub fn add_dropped(builder: *Builder, count: u32) void {
        assert(count == 0 or builder.diagnostics_count == diagnostics_max);
        assert(builder.diagnostics_dropped <= std.math.maxInt(u32) - count);
        builder.diagnostics_dropped += count;
    }

    /// Whether `a` goes before `b`: the whole file's first, then by offset.
    fn comes_before(builder: *const Builder, a: Diagnostic, b: Diagnostic) bool {
        assert(builder.positions_count <= builder.buffers.positions.len);
        if (a.position.is_none()) return !b.position.is_none();
        if (b.position.is_none()) return false;
        const positions = builder.buffers.positions;
        return positions[a.position.to_int()].offset < positions[b.position.to_int()].offset;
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
            .diagnostics = builder.buffers.diagnostics[0..builder.diagnostics_count],
            .diagnostics_dropped = builder.diagnostics_dropped,
        };
    }
};

const testing = std.testing;

/// Buffers for the tests below: room for a source of `source_bytes_max` bytes.
const TestStorage = struct {
    const source_bytes_max = 64;
    const lengths: UnitLengths = .of(source_bytes_max);

    string_bytes: [lengths.string_bytes]u8 = undefined,
    string_ends: [lengths.strings]u32 = undefined,
    string_slots: [lengths.string_slots()]u32 = undefined,
    positions: [lengths.positions]Position = undefined,
    diagnostics: [diagnostics_max]Diagnostic = undefined,

    fn buffers(storage: *TestStorage) Buffers {
        return .{
            .string_bytes = &storage.string_bytes,
            .string_ends = &storage.string_ends,
            .string_slots = &storage.string_slots,
            .positions = &storage.positions,
            .diagnostics = &storage.diagnostics,
        };
    }
};

var test_storage: TestStorage = .{};

test "a unit holds its path, its source's hash and size, and its positions" {
    const source = "var coins = 7\n";
    const buffers = test_storage.buffers();
    try testing.expect(buffers.fit(.of(source.len)));
    var builder: Builder = try .init(buffers, "story.krt", source);
    const at = try builder.add_position(.{ .offset = 4, .line = 1, .column = 5 });
    const unit = builder.unit();
    try testing.expectEqualStrings("story.krt", unit.path_text());
    try testing.expectEqual(std.hash.Wyhash.hash(0, source), unit.source_hash);
    try testing.expectEqual(@as(u32, 14), unit.source_bytes);
    try testing.expectEqual(@as(u32, 5), unit.position(at).column);
}

test "a full position buffer and a long path are errors" {
    var buffers = test_storage.buffers();
    buffers.positions = test_storage.positions[0..1];
    var builder: Builder = try .init(buffers, "a.krt", "x");
    _ = try builder.add_position(.{ .offset = 0, .line = 1, .column = 1 });
    const second = builder.add_position(.{ .offset = 1, .line = 1, .column = 2 });
    try testing.expectError(error.PositionBufferFull, second);
    const long: [path_bytes_max + 1]u8 = @splat('a');
    try testing.expectError(error.PathTooLong, Builder.init(buffers, &long, "x"));
}

test "diagnostics stay in source order, the whole file's first, and past the cap are counted" {
    const source = "a\nbb\nccc\n";
    var builder: Builder = try .init(test_storage.buffers(), "a.krt", source);
    const late = try builder.add_position(.{ .offset = 5, .line = 3, .column = 1 });
    const early = try builder.add_position(.{ .offset = 2, .line = 2, .column = 1 });
    try builder.add_diagnostic(.syntax, late, "late");
    try builder.add_diagnostic(.syntax, early, "early");
    try builder.add_diagnostic(.syntax, early, "early, second");
    try builder.add_diagnostic(.too_dense, .none, "the file");
    const unit = builder.unit();
    const expected = [_][]const u8{ "the file", "early", "early, second", "late" };
    for (expected, unit.diagnostics) |message, diagnostic| {
        try testing.expectEqualStrings(message, unit.strings.get(diagnostic.message));
    }
    try testing.expectEqual(DiagnosticCode.too_dense, unit.diagnostics[0].code_of());

    for (unit.diagnostics.len..diagnostics_max + 3) |_| {
        try builder.add_diagnostic(.syntax, early, "more");
    }
    try testing.expectEqual(@as(usize, diagnostics_max), builder.unit().diagnostics.len);
    try testing.expectEqual(@as(u32, 3), builder.unit().diagnostics_dropped);
}

test "a position fits a source when its line and column can stand at its offset" {
    try testing.expect((Position{ .offset = 0, .line = 1, .column = 1 }).fits(0));
    try testing.expect(!(Position{ .offset = 1, .line = 1, .column = 1 }).fits(0));
    try testing.expect(!(Position{ .offset = 0, .line = 0, .column = 1 }).fits(5));
    try testing.expect(!(Position{ .offset = 2, .line = 4, .column = 1 }).fits(5));
}
