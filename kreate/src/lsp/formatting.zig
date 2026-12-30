//! Formats an open script as `kreate fmt` does (spec §2.7, §11.5.7): one edit, over the whole
//! file. A Ziggy file is Ziggy's own server's to format (forwarding.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const lsp = @import("lsp");
const Block = @import("budget.zig").Block;
const Server = @import("server.zig").Server;
const ranges = @import("ranges.zig");

const format = compiler.format;
const parser_module = compiler.parser;
const Allocator = std.mem.Allocator;
const Carver = compiler.memory_carver.Carver;
const TextEdit = lsp.types.TextEdit;
const file_bytes_max = core.limits.file_bytes_max;

/// What gives the open script in `slot` its layout, nothing if it has it. Null for one with a
/// syntax error, which its diagnostics show, or one that is too long.
pub fn edits_of(server: *Server, slot: u32) Allocator.Error!?[]const TextEdit {
    assert(server.documents.documents[slot].language == .script);
    const source = server.documents.text_of(slot) orelse return null;
    const arena = server.request.allocator();
    // Indentation makes a file longer, up to the longest that kreate reads.
    const output = try arena.alloc(u8, file_bytes_max);
    const formatted = formatted_of(source, server.stories.scratch.build, output) orelse return null;
    if (std.mem.eql(u8, source, formatted)) return &.{};
    const all: ranges.Span = .{ .start = 0, .end = @intCast(source.len) };
    return try arena.dupe(TextEdit, &.{.{
        .range = ranges.range_of(source, all, server.encoding),
        .newText = formatted,
    }});
}

const Parts = struct {
    parse: parser_module.Buffers,
    format: format.Buffers,

    fn carve(carver: *Carver, source_bytes: u32) Parts {
        const lengths: parser_module.BufferLengths = .of(source_bytes);
        return .{ .parse = .carve(carver, lengths), .format = .carve(carver, lengths) };
    }
};

fn formatted_of(source: []const u8, memory: Block, output: []u8) ?[]const u8 {
    assert(output.len == file_bytes_max);
    var carver: Carver = .init(memory);
    const parts: Parts = .carve(&carver, @intCast(source.len));
    var parser = parser_module.Parser.init(source, parts.parse) catch return null;
    _ = parser.parse_file() catch return null;
    const tree = parser.tree();
    return format.format(&tree, parts.format, output) catch |failure| switch (failure) {
        error.SyntaxErrors, error.OutputFull => null,
    };
}

test "the memory that builds a unit is enough to format the longest file" {
    var carver: Carver = .counting_only;
    _ = Parts.carve(&carver, file_bytes_max);
    try std.testing.expect(carver.used > file_bytes_max);
    try std.testing.expect(
        carver.used <= compiler.story_import.build_memory_bytes(file_bytes_max),
    );
}
