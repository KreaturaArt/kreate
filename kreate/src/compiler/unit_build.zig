//! A unit from a file (M2.2): `build` parses the file and records what the parse found: its
//! syntax errors as diagnostics, its declarations (unit_declare.zig) and its references
//! (unit_references.zig). Each later step of M2 records more of the tree.
//!
//! `build` is a pure function of the file's path in the story and its bytes: the same two
//! give the same unit, byte for byte, in its image.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const diagnostics = @import("diagnostics.zig");
const unit_module = @import("unit.zig");
const unit_declare = @import("unit_declare.zig");
const unit_names = @import("unit_names.zig");
const unit_references = @import("unit_references.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_placement = @import("unit_placement.zig");
const unit_limits = @import("unit_limits.zig");
const unit_structure = @import("unit_structure.zig");
const memory_carver = @import("memory_carver.zig");

const Unit = unit_module.Unit;

/// The caller's storage for building one unit: the tree's, which the unit doesn't keep, and
/// the unit's. `Lengths.of` gives each buffer's length for a source length.
pub const Buffers = struct {
    parse: parser_module.Buffers,
    unit: unit_module.Buffers,
    /// The source's line starts (core.source_place.LineStarts): `source.len + 1` long.
    line_starts: []u32,
    /// Each node's declaration (unit_declare.zig): as long as the tree's node buffers.
    node_declarations: []unit_module.DeclarationIndex,
    /// A quoted name without its escapes: `source.len` long.
    name_buffer: []u8,
    /// The table that finds a name twice in one scope (unit_names.zig).
    declaration_slots: []u32,
    /// Each node's parent, block and part (unit_references.zig): as long as the node buffers.
    node_parents: []u32,
    node_blocks: []u32,
    node_parts: []unit_references.Part,
    /// Each path's reference (unit_references.zig) and each node's record in its table
    /// (unit_structure.zig): as long as the node buffers.
    node_references: []unit_module.ReferenceIndex,
    node_records: []u32,
    /// Each declaration's node: as long as the unit's declarations buffer.
    declaration_nodes: []u32,

    /// Buffers of exactly `lengths`, cut from `carver`.
    pub fn carve(carver: *memory_carver.Carver, lengths: Lengths) Buffers {
        assert(lengths.node_places == lengths.parse.nodes);
        const buffers: Buffers = .{
            .parse = .carve(carver, lengths.parse),
            .unit = .carve(carver, lengths.unit),
            .line_starts = carver.take(u32, lengths.line_starts),
            .node_declarations = carver.take(
                unit_module.DeclarationIndex,
                lengths.node_declarations,
            ),
            .name_buffer = carver.take(u8, lengths.name_buffer),
            .declaration_slots = carver.take(u32, lengths.declaration_slots),
            .node_parents = carver.take(u32, lengths.node_places),
            .node_blocks = carver.take(u32, lengths.node_places),
            .node_parts = carver.take(unit_references.Part, lengths.node_places),
            .node_references = carver.take(unit_module.ReferenceIndex, lengths.node_places),
            .node_records = carver.take(u32, lengths.node_places),
            .declaration_nodes = carver.take(u32, lengths.unit.declarations),
        };
        assert(carver.counting or buffers.line_starts.len == lengths.line_starts);
        return buffers;
    }
};

pub const Lengths = struct {
    parse: parser_module.BufferLengths,
    unit: unit_module.UnitLengths,
    line_starts: u32,
    node_declarations: u32,
    name_buffer: u32,
    declaration_slots: u32,
    /// The length of `node_parents`, `node_blocks`, `node_parts`, `node_references` and
    /// `node_records`.
    node_places: u32,

    pub fn of(source_bytes: u32) Lengths {
        assert(source_bytes <= limits.file_bytes_max);
        const parse: parser_module.BufferLengths = .of(source_bytes);
        const unit: unit_module.UnitLengths = .of(source_bytes);
        return .{
            .parse = parse,
            .unit = unit,
            .declaration_slots = unit_names.slots_for(unit.declarations),
            .node_places = parse.nodes,
            .line_starts = source_bytes + 1,
            .node_declarations = parse.nodes,
            .name_buffer = source_bytes,
        };
    }
};

pub const Error = unit_module.Error;

/// The unit of the file at `path` in the story, whose bytes are `source`. A file with
/// errors still gives a whole unit, its diagnostics saying what is wrong; only buffers
/// shorter than `Lengths.of(source.len)` are an error.
pub fn build(path: []const u8, source: []const u8, buffers: Buffers) Error!Unit {
    assert(source.len <= limits.file_bytes_max);
    assert(buffers.line_starts.len > source.len);
    assert(buffers.node_declarations.len >= buffers.parse.node_tags.len);
    assert(buffers.name_buffer.len >= source.len);
    assert(buffers.node_parents.len >= buffers.parse.node_tags.len);
    assert(buffers.node_references.len >= buffers.parse.node_tags.len);
    assert(buffers.node_records.len >= buffers.parse.node_tags.len);
    assert(buffers.declaration_nodes.len >= buffers.unit.declarations.len);
    assert(buffers.declaration_slots.len >= unit_names.slots_for(
        @intCast(buffers.unit.declarations.len),
    ));
    var builder: unit_module.Builder = try .init(buffers.unit, path, source);
    var parser = parser_module.Parser.init(source, buffers.parse) catch |failure| {
        try add_too_dense(&builder, failure);
        return builder.unit();
    };
    _ = parser.parse_file() catch |failure| {
        // The tree stops where the buffer filled, so its errors are not the file's.
        try add_too_dense(&builder, failure);
        return builder.unit();
    };
    const tree = parser.tree();
    const line_starts: core.source_place.LineStarts = .init(source, buffers.line_starts);
    try add_syntax_errors(&builder, &tree, &line_starts);
    try unit_declare.declare(&.{
        .tree = &tree,
        .builder = &builder,
        .line_starts = &line_starts,
        .node_declarations = buffers.node_declarations,
        .name_buffer = buffers.name_buffer,
        .declaration_nodes = buffers.declaration_nodes,
    });
    try unit_names.check_duplicates(&builder, buffers.declaration_slots);
    try unit_names.check_enums(&tree, buffers.node_declarations, &builder);
    const references: unit_references.Context = .{
        .tree = &tree,
        .builder = &builder,
        .line_starts = &line_starts,
        .node_declarations = buffers.node_declarations,
        .node_parents = buffers.node_parents,
        .node_blocks = buffers.node_blocks,
        .node_parts = buffers.node_parts,
        .node_references = buffers.node_references,
        .node_records = buffers.node_records,
        .declaration_nodes = buffers.declaration_nodes,
        .name_buffer = buffers.name_buffer,
        .line_pieces = buffers.parse.pieces,
    };
    unit_references.place_nodes(&references);
    try unit_references.record(&references);
    try unit_builtins.check(&references);
    try unit_placement.check(&references, buffers.declaration_slots);
    try unit_limits.check(&references);
    try unit_structure.build(&references);
    const unit = builder.unit();
    assert(unit.diagnostics.len + unit.diagnostics_dropped >= tree.errors.len);
    return unit;
}

/// One diagnostic of the whole file for a parse that a full buffer stopped.
fn add_too_dense(builder: *unit_module.Builder, failure: parser_module.ParseError) Error!void {
    assert(builder.diagnostics_count == 0);
    // Only a full buffer stops a parse: a syntax error is recorded in the tree.
    assert(failure != error.SyntaxError);
    const message = diagnostics.buffer_full_message(failure);
    try builder.add_diagnostic(.too_dense, .none, message);
    assert(builder.diagnostics_count == 1);
}

/// The tree's errors, the first `diagnostics_max` in the order they were recorded, as
/// `diagnostics.write_errors` writes them; the rest are counted.
fn add_syntax_errors(
    builder: *unit_module.Builder,
    tree: *const ast.Ast,
    line_starts: *const core.source_place.LineStarts,
) Error!void {
    assert(builder.diagnostics_count == 0);
    const count: u32 = @intCast(@min(tree.errors.len, unit_module.diagnostics_max));
    var message_buffer: [unit_module.message_bytes_max]u8 = undefined;
    for (tree.errors[0..count]) |failure| {
        const offset = diagnostics.offset_of(tree, failure);
        const place = line_starts.place(offset);
        const position = try builder.add_position(.{
            .offset = offset,
            .line = place.line,
            .column = place.column,
        });
        const message = diagnostics.message_of(tree, failure, &message_buffer);
        try builder.add_diagnostic(.syntax, position, message);
    }
    const past: u32 = @intCast(tree.errors.len - count);
    builder.add_dropped(past + tree.errors_dropped);
    assert(builder.diagnostics_count == count);
}
