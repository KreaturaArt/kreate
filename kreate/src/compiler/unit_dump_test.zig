//! unit_dump.zig's tests: a unit's dump against a golden file in `test/units/`. A mismatch
//! prints what the dump gave, so a golden file is written by running its test once and
//! reading the output.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const unit_dump = @import("unit_dump.zig");
const unit_testing = @import("unit_testing.zig");

const golden_path = "test/units";
const dump_bytes_max = 64 * 1024;

/// Whether `unit`'s dump is the golden file `name`.
fn expect_golden(unit: *const @import("unit.zig").Unit, name: []const u8) !void {
    assert(name.len > 0);
    var buffer: [dump_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try unit_dump.write(unit, &writer);
    const actual = writer.buffered();

    const io = testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, golden_path, .{});
    defer directory.close(io);
    var expected_buffer: [dump_bytes_max]u8 = undefined;
    const expected = try directory.readFile(io, name, &expected_buffer);
    if (!std.mem.eql(u8, expected, actual)) {
        std.debug.print("{s}/{s} differs; the dump gave:\n{s}", .{ golden_path, name, actual });
        return error.TestUnexpectedResult;
    }
}

test "a hand-built unit's dump is its golden file" {
    const unit = try unit_testing.hand_built();
    try expect_golden(&unit, "hand_built.dump");
}
