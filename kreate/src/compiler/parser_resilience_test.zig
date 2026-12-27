//! The resilience corpus (after zirp's corpus/resilience): broken scripts in
//! `test/resilience/`, each `NAME.krt` with a `NAME.expected` beside it that holds what the
//! front end must make of it: its unit's diagnostics as `kreate` writes them
//! (`NAME.krt:line:column: message`), then the tree as an s-expression
//! (`parser_testing.render`). A case fails when either differs, and prints what it gave, so a
//! new case is written by running it.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const diagnostics = @import("diagnostics.zig");
const build_testing = @import("unit_build_testing.zig");
const testing_support = @import("parser_testing.zig");
const limits = @import("core").limits;

const corpus_path = "test/resilience";
const output_bytes_max = 16 * 1024;
const cases_max = 256;

test "the resilience corpus: each broken script's errors and tree" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var directory = try std.Io.Dir.cwd().openDir(io, corpus_path, .{ .iterate = true });
    defer directory.close(io);
    var iterator = directory.iterate();
    var count: u32 = 0;
    var failed: u32 = 0;
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".krt")) continue;
        assert(count < cases_max);
        count += 1;
        const limit: std.Io.Limit = .limited(limits.file_bytes_max);
        const source = try directory.readFileAlloc(io, entry.name, arena, limit);
        const stem = entry.name[0 .. entry.name.len - ".krt".len];
        const expected_name = try std.fmt.allocPrint(arena, "{s}.expected", .{stem});
        const expected = try directory.readFileAlloc(io, expected_name, arena, limit);
        var buffer: [output_bytes_max]u8 = undefined;
        const actual = try parse_case(source, entry.name, &buffer);
        if (!std.mem.eql(u8, std.mem.trimEnd(u8, expected, "\n"), actual)) {
            const format = "{s}/{s}: the parser gave\n{s}\n";
            std.debug.print(format, .{ corpus_path, entry.name, actual });
            failed += 1;
        }
    }
    try testing.expect(count > 0);
    try testing.expectEqual(@as(u32, 0), failed);
}

/// The diagnostics of `source`'s unit, then its tree, each line ending in a newline but the
/// last.
fn parse_case(source: []const u8, name: []const u8, buffer: []u8) ![]const u8 {
    assert(buffer.len == output_bytes_max);
    var writer: std.Io.Writer = .fixed(buffer);
    // A broken script without a diagnostic belongs among the other tests.
    const unit = try build_testing.build(name, source);
    assert(unit.diagnostics.len > 0);
    try diagnostics.write_unit(&writer, &unit);
    // The unit's build used the parser's storage: the tree is parsed again.
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    const tree = parser.tree();
    testing_support.check_tree(&tree);
    const rendered = try testing_support.render(&tree, 0, buffer[writer.end..]);
    return buffer[0 .. writer.end + rendered.len];
}
