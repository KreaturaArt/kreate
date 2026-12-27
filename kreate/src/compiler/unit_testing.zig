//! What the unit tests share: static buffers, given at exactly the lengths a source of a
//! given size gets (`UnitLengths.of`), so a test fails when a unit needs more.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const UnitLengths = unit_module.UnitLengths;

/// The longest source the unit tests build from: the samples, the fuzz inputs.
pub const source_bytes_max = 16 * 1024;
const lengths_max: UnitLengths = .of(source_bytes_max);

pub const Storage = struct {
    string_bytes: [lengths_max.string_bytes]u8 = undefined,
    string_ends: [lengths_max.strings]u32 = undefined,
    string_slots: [lengths_max.string_slots()]u32 = undefined,
    positions: [lengths_max.positions]unit_module.Position = undefined,

    pub fn buffers(storage: *Storage, source_bytes: usize) unit_module.Buffers {
        assert(source_bytes <= source_bytes_max);
        const lengths: UnitLengths = .of(@intCast(source_bytes));
        assert(lengths.positions <= lengths_max.positions);
        return .{
            .string_bytes = storage.string_bytes[0..lengths.string_bytes],
            .string_ends = storage.string_ends[0..lengths.strings],
            .string_slots = storage.string_slots[0..lengths.string_slots()],
            .positions = storage.positions[0..lengths.positions],
        };
    }
};

/// Two storages: one a unit is built in, one it is loaded into.
pub var built: Storage = .{};
pub var loaded: Storage = .{};

/// Whether two units hold the same: their scalars and every section.
pub fn expect_equal_units(
    expected: *const unit_module.Unit,
    actual: *const unit_module.Unit,
) !void {
    const testing = std.testing;
    try testing.expectEqual(expected.path, actual.path);
    try testing.expectEqual(expected.source_hash, actual.source_hash);
    try testing.expectEqual(expected.source_bytes, actual.source_bytes);
    try testing.expectEqualSlices(u8, expected.strings.bytes, actual.strings.bytes);
    try testing.expectEqualSlices(u32, expected.strings.ends, actual.strings.ends);
    try testing.expectEqualSlices(unit_module.Position, expected.positions, actual.positions);
}
