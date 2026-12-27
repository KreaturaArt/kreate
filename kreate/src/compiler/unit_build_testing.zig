//! What the tests of whole units share: buffers for `unit_build.build` at exactly the lengths
//! a source gets (`unit_build.Lengths`), in static storage, and a build in them.

const std = @import("std");
const assert = std.debug.assert;
const parser_module = @import("parser.zig");
const parser_testing = @import("parser_testing.zig");
const unit_module = @import("unit.zig");
const unit_build = @import("unit_build.zig");
const unit_names = @import("unit_names.zig");
const unit_testing = @import("unit_testing.zig");
const diagnostics = @import("diagnostics.zig");

pub const source_bytes_max = @min(parser_testing.source_bytes_max, unit_testing.source_bytes_max);
var line_starts_buffer: [source_bytes_max + 1]u32 = undefined;
const nodes_max = parser_module.BufferLengths.of(source_bytes_max).nodes;
var node_declarations_buffer: [nodes_max]unit_module.DeclarationIndex = undefined;
var unquoted_buffer: [source_bytes_max]u8 = undefined;
const declarations_max = unit_module.UnitLengths.of(source_bytes_max).declarations;
var slots_buffer: [unit_names.slots_for(declarations_max)]u32 = undefined;
var parents_buffer: [nodes_max]u32 = undefined;
var blocks_buffer: [nodes_max]u32 = undefined;
var parts_buffer: [nodes_max]@import("unit_references.zig").Part = undefined;
var references_buffer: [nodes_max]unit_module.ReferenceIndex = undefined;
var records_buffer: [nodes_max]u32 = undefined;
var declaration_nodes_buffer: [declarations_max]u32 = undefined;

/// The buffers of a source of `source_bytes` bytes, at exactly their lengths.
pub fn buffers_for(source_bytes: usize) unit_build.Buffers {
    assert(source_bytes <= source_bytes_max);
    const lengths: unit_build.Lengths = .of(@intCast(source_bytes));
    return .{
        .parse = parser_testing.static_storage.buffers(source_bytes),
        .unit = unit_testing.built.buffers(source_bytes),
        .line_starts = line_starts_buffer[0..lengths.line_starts],
        .node_declarations = node_declarations_buffer[0..lengths.node_declarations],
        .name_buffer = unquoted_buffer[0..lengths.name_buffer],
        .declaration_slots = slots_buffer[0..lengths.declaration_slots],
        .node_parents = parents_buffer[0..lengths.node_places],
        .node_blocks = blocks_buffer[0..lengths.node_places],
        .node_parts = parts_buffer[0..lengths.node_places],
        .node_references = references_buffer[0..lengths.node_places],
        .node_records = records_buffer[0..lengths.node_places],
        .declaration_nodes = declaration_nodes_buffer[0..lengths.unit.declarations],
    };
}

/// The unit of `source`, built in the static storage: the next build overwrites it.
pub fn build(path: []const u8, source: []const u8) unit_module.Error!unit_module.Unit {
    const buffers = buffers_for(source.len);
    assert(buffers.unit.fit(.of(@intCast(source.len))));
    return unit_build.build(path, source, buffers);
}

/// Whether `source`'s unit, as `a.krt`, prints exactly `expected`, one diagnostic a line.
pub fn expect_diagnostics(source: []const u8, expected: []const u8) !void {
    return expect_diagnostics_at("a.krt", source, expected);
}

/// As `expect_diagnostics`, for the file at `path` in its story.
pub fn expect_diagnostics_at(path: []const u8, source: []const u8, expected: []const u8) !void {
    const unit = try build(path, source);
    var buffer: [16 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_unit(&writer, &unit);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}
