//! What the unit tests share: static buffers, given at exactly the lengths a source of a
//! given size gets (`UnitLengths.of`), so a test fails when a unit needs more.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const unit_dump = @import("unit_dump.zig");
const UnitLengths = unit_module.UnitLengths;
const unit_tables = unit_module.unit_tables;

/// The longest source the unit tests build from: the samples, the fuzz inputs.
pub const source_bytes_max = 16 * 1024;
const lengths_max: UnitLengths = .of(source_bytes_max);

pub const Storage = struct {
    string_bytes: [lengths_max.string_bytes]u8 = undefined,
    string_ends: [lengths_max.strings]u32 = undefined,
    string_slots: [lengths_max.string_slots()]u32 = undefined,
    positions: [lengths_max.positions]unit_module.Position = undefined,
    diagnostics: [unit_module.diagnostics_max]unit_module.Diagnostic = undefined,
    declarations: [lengths_max.declarations]unit_module.Declaration = undefined,
    references: [lengths_max.references]unit_module.Reference = undefined,
    reference_names: [lengths_max.reference_names]unit_module.StringId = undefined,
    tables: unit_tables.Storage(lengths_max.tables) = undefined,

    pub fn buffers(storage: *Storage, source_bytes: usize) unit_module.Buffers {
        assert(source_bytes <= source_bytes_max);
        const lengths: UnitLengths = .of(@intCast(source_bytes));
        assert(lengths.positions <= lengths_max.positions);
        return .{
            .string_bytes = storage.string_bytes[0..lengths.string_bytes],
            .string_ends = storage.string_ends[0..lengths.strings],
            .string_slots = storage.string_slots[0..lengths.string_slots()],
            .positions = storage.positions[0..lengths.positions],
            .diagnostics = &storage.diagnostics,
            .declarations = storage.declarations[0..lengths.declarations],
            .references = storage.references[0..lengths.references],
            .reference_names = storage.reference_names[0..lengths.reference_names],
            .tables = unit_tables.buffers_of(&storage.tables, lengths.tables),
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
    const Diagnostic = unit_module.Diagnostic;
    try testing.expectEqualSlices(Diagnostic, expected.diagnostics, actual.diagnostics);
    try testing.expectEqual(expected.diagnostics_dropped, actual.diagnostics_dropped);
    const Declaration = unit_module.Declaration;
    try testing.expectEqualSlices(Declaration, expected.declarations, actual.declarations);
    const Reference = unit_module.Reference;
    try testing.expectEqualSlices(Reference, expected.references, actual.references);
    const StringId = unit_module.StringId;
    try testing.expectEqualSlices(StringId, expected.reference_names, actual.reference_names);
    inline for (unit_tables.tables) |table| {
        const name = @tagName(table);
        const Record = table.Element();
        const records = @field(expected.tables, name);
        try testing.expectEqualSlices(Record, records, @field(actual.tables, name));
    }
}

pub const hand_built_source =
    "area market\n    cue greet\n        | \"Morning,\" said Wren. Café.\n    end cue\nend area\n";

/// A unit built by hand in `built`: a few strings and positions, as the later steps will add
/// them.
pub fn hand_built() !unit_module.Unit {
    const source = hand_built_source;
    const buffers = built.buffers(source.len);
    var builder: unit_module.Builder = try .init(buffers, "market/market.krt", source);
    _ = try builder.strings.intern("market");
    _ = try builder.strings.intern("greet");
    _ = try builder.strings.intern("moth");
    _ = try builder.strings.intern("hare");
    // 63 string bytes in all, so the section ends in padding (unit_image_test.zig).
    _ = try builder.strings.intern("\"Morning,\" said Wren. Café");
    const first = try builder.add_position(.{ .offset = 0, .line = 1, .column = 1 });
    const cue = try builder.add_position(.{ .offset = 16, .line = 2, .column = 5 });
    try builder.add_diagnostic(.syntax, cue, "expected a name");
    try builder.add_diagnostic(.syntax, first, "a \"quoted\" message");
    try builder.add_diagnostic(.too_dense, .none, "too dense to read");
    const market = try builder.add_position(.{ .offset = 5, .line = 1, .column = 6 });
    const area = try builder.add_declaration(.area, "market", .none, market);
    _ = try builder.add_declaration(.cue, "greet", area, cue);
    // `go market.greet(hare = …)`, hand-made: a path of two names, then a setting.
    try builder.add_reference_name("market");
    try builder.add_reference_name("greet");
    const go = try builder.add_reference(.go, area, 0, cue);
    try builder.add_reference_name("hare");
    _ = try builder.add_reference(.setting, area, go.to_int(), first);
    const unit = builder.unit();
    assert(unit.strings.count() == 10);
    return unit;
}

/// The golden files of unit dumps (unit_dump.zig), each `NAME.dump`.
pub const golden_path = "test/units";
const dump_bytes_max = 64 * 1024;

/// Whether `unit`'s dump is the golden file `name` under `golden_path`. A mismatch prints what
/// the dump gave, so a golden file is written by running its test once and reading the output.
pub fn expect_golden(unit: *const unit_module.Unit, name: []const u8) !void {
    assert(name.len > 0);
    var buffer: [dump_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try unit_dump.write(unit, &writer);
    const actual = writer.buffered();

    const io = std.testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, golden_path, .{});
    defer directory.close(io);
    var expected_buffer: [dump_bytes_max]u8 = undefined;
    const expected = directory.readFile(io, name, &expected_buffer) catch |failure| {
        const format = "{s}/{s}: {t}; the dump gave:\n{s}";
        std.debug.print(format, .{ golden_path, name, failure, actual });
        return failure;
    };
    if (!std.mem.eql(u8, expected, actual)) {
        std.debug.print("{s}/{s} differs; the dump gave:\n{s}", .{ golden_path, name, actual });
        return error.TestUnexpectedResult;
    }
}
