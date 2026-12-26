//! Every case of tree-sitter-kreate's test corpus (../tree-sitter-kreate/test/corpus/*.txt),
//! read at test time and parsed whole: where tree-sitter's expected tree has an `ERROR`,
//! `MISSING` or `unclosed_` node (an error, README "Recovering from half-written files"), the
//! parser reports an error whose line is that of tree-sitter's first one; elsewhere it reports
//! none. The cases' shapes are checked by hand in parser_test.zig, parser_rows_test.zig and
//! parser_declarations_test.zig.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const ast = @import("ast.zig");
const Parser = @import("parser.zig").Parser;
const diagnostics = @import("diagnostics.zig");
const limits = @import("core").limits;
const testing_support = @import("parser_testing.zig");
const static_storage = &testing_support.static_storage;

const Case = struct {
    file: []const u8,
    name: []const u8,
    /// tree-sitter's first error node, as a line from 1.
    line: u32,
};

/// The line of tree-sitter's first `ERROR`, `MISSING` or `unclosed_` node in each case whose
/// expected tree has one, from `tree-sitter parse` (0.27.2) on the case's source. The corpus
/// files hold no positions; a new error case needs its line here.
const tree_sitter_error_lines = [_]Case{
    .{
        .file = "cues_options.txt",
        .name = "A say title may end in glue, a do title may not",
        .line = 4,
    },
    .{ .file = "cues_options.txt", .name = "Glue at the end of a tag is an error", .line = 3 },
    .{ .file = "errors.txt", .name = "Missing end cue", .line = 4 },
    .{ .file = "errors.txt", .name = "Wrong closer", .line = 4 },
    .{ .file = "errors.txt", .name = "A do outside a cue", .line = 1 },
    .{ .file = "errors.txt", .name = "A stray else", .line = 4 },
    .{ .file = "errors.txt", .name = "A keyword as a tone", .line = 3 },
    .{ .file = "errors.txt", .name = "An unclosed string ends at its line", .line = 3 },
    .{ .file = "expressions.txt", .name = "Chained comparison is an error", .line = 1 },
    .{ .file = "expressions.txt", .name = "&& is not an operator", .line = 1 },
    .{ .file = "inline.txt", .name = "Unclosed inline logic ends at the line", .line = 3 },
    .{ .file = "inline.txt", .name = "Unclosed text form ends at the line", .line = 3 },
    .{ .file = "inline.txt", .name = "A lone brace closes at its line", .line = 3 },
    .{ .file = "inline.txt", .name = "Bad escape", .line = 1 },
    .{
        .file = "inline.txt",
        .name = "An inline form ends at its line even mid-expression",
        .line = 3,
    },
    .{
        .file = "inline.txt",
        .name = "A brace on the next line does not join the text above",
        .line = 4,
    },
    .{ .file = "inline.txt", .name = "// inside inline code is no comment", .line = 3 },
    .{ .file = "lexical.txt", .name = "A reserved //! line is an error", .line = 1 },
    .{ .file = "lexical.txt", .name = "A keyword is not a name", .line = 1 },
    .{ .file = "lexical.txt", .name = "A tab inside text is an error", .line = 3 },
    .{ .file = "lexical.txt", .name = "A tab inside a string is an error", .line = 1 },
    .{ .file = "lexical.txt", .name = "A tab inside a comment is an error", .line = 1 },
    .{ .file = "lexical.txt", .name = "A tab inside a note is an error", .line = 1 },
    .{ .file = "rows.txt", .name = "also: after such a tag is an error", .line = 5 },
    .{ .file = "rows.txt", .name = "At most three also rows", .line = 7 },
};

const Difference = struct {
    file: []const u8,
    name: []const u8,
    /// The parser's first error line, or 0 for none.
    line: u32,
    /// Why the two differ, and which side spec.md takes.
    reason: []const u8,
};

const opener_reason = "a missing `end` is reported at its block's opener (the `cue` on line " ++
    "2), so the error names the block it is about; tree-sitter puts its zero-width " ++
    "`unclosed_block` where the block ends, before `end area` on line 4. Both see the same " ++
    "error; spec §13.2.2 fixes no place, and M1.4.4 asks for the opener's.";

/// The cases where the parser and tree-sitter disagree, each with its reason.
const known_differences = [_]Difference{
    .{ .file = "errors.txt", .name = "Missing end cue", .line = 2, .reason = opener_reason },
    .{ .file = "errors.txt", .name = "Wrong closer", .line = 2, .reason = opener_reason },
};

const Outcome = struct {
    cases: u32 = 0,
    error_cases: u32 = 0,
    differences: u32 = 0,
    /// Disagreements that aren't known differences.
    disagreements: u32 = 0,
};

/// The parser's first error, as a line from 1, or 0 when it reports none.
fn first_error_line(source: []const u8) !u32 {
    var parser = try Parser.init(source, static_storage.buffers());
    _ = try parser.parse_file();
    const tree = parser.tree();
    testing_support.check_tree(&tree);
    var least: ?u32 = null;
    for (tree.errors) |failure| {
        const offset = diagnostics.offset_of(&tree, failure);
        if (least == null or offset < least.?) least = offset;
    }
    const offset = least orelse return 0;
    return diagnostics.place_of(source, offset).line;
}

fn find_line(file: []const u8, name: []const u8) ?u32 {
    for (tree_sitter_error_lines) |case| {
        if (std.mem.eql(u8, case.file, file) and std.mem.eql(u8, case.name, name)) return case.line;
    }
    return null;
}

fn find_difference(file: []const u8, name: []const u8) ?Difference {
    for (known_differences) |difference| {
        const same = std.mem.eql(u8, difference.file, file) and
            std.mem.eql(u8, difference.name, name);
        if (same) return difference;
    }
    return null;
}

fn is_rule(line: []const u8, byte: u8) bool {
    if (line.len < 3) return false;
    for (line) |each| if (each != byte) return false;
    return true;
}

/// Checks one case: its source and tree-sitter's expected tree.
fn check_case(
    file: []const u8,
    name: []const u8,
    source: []const u8,
    expected: []const u8,
    outcome: *Outcome,
) !void {
    outcome.cases += 1;
    const marked = std.mem.indexOf(u8, expected, "ERROR") != null or
        std.mem.indexOf(u8, expected, "MISSING") != null or
        std.mem.indexOf(u8, expected, "unclosed_") != null;
    var tree_sitter_line: u32 = 0;
    if (marked) {
        outcome.error_cases += 1;
        tree_sitter_line = find_line(file, name) orelse {
            std.debug.print("{s}: \"{s}\": no line in tree_sitter_error_lines\n", .{ file, name });
            return error.TestMissingLine;
        };
    }
    const line = try first_error_line(source);
    const agree = line == tree_sitter_line;
    const difference = find_difference(file, name);
    if (agree and difference == null) return;
    if (!agree and difference != null and difference.?.line == line) {
        outcome.differences += 1;
        return;
    }
    std.debug.print("{s}: \"{s}\": tree-sitter line {d}, parser line {d}{s}\n", .{
        file,
        name,
        tree_sitter_line,
        line,
        if (agree) " (a stale known difference)" else "",
    });
    outcome.disagreements += 1;
}

const Reading = enum { between, name, name_rule, source, expected };

/// Reads the cases of one corpus file: a `===` line, the name, a `===` line, the source, a
/// `---` line and the expected tree, up to the next case's first `===` line.
fn check_file(file: []const u8, text: []const u8, outcome: *Outcome) !void {
    var reading: Reading = .between;
    var name: []const u8 = "";
    var source_start: usize = 0;
    var source_end: usize = 0;
    var expected_start: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const line_end = std.mem.indexOfScalarPos(u8, text, index, '\n') orelse text.len;
        const line = text[index..line_end];
        const next = @min(line_end + 1, text.len);
        switch (reading) {
            .between, .expected => if (is_rule(line, '=')) {
                if (reading == .expected) {
                    const source = text[source_start..source_end];
                    try check_source(file, name, source, text[expected_start..index], outcome);
                }
                reading = .name;
            },
            .name => {
                name = line;
                reading = .name_rule;
            },
            .name_rule => {
                assert(is_rule(line, '='));
                source_start = next;
                reading = .source;
            },
            .source => if (is_rule(line, '-')) {
                source_end = index;
                expected_start = next;
                reading = .expected;
            },
        }
        index = next;
        if (line_end == text.len) break;
    }
    assert(reading == .expected or reading == .between);
    if (reading == .expected) {
        const source = text[source_start..source_end];
        try check_source(file, name, source, text[expected_start..], outcome);
    }
}

fn check_source(
    file: []const u8,
    name: []const u8,
    source: []const u8,
    expected: []const u8,
    outcome: *Outcome,
) !void {
    const trimmed = std.mem.trim(u8, source, "\n");
    var buffer: [16 * 1024]u8 = undefined;
    assert(trimmed.len + 1 <= buffer.len);
    @memcpy(buffer[0..trimmed.len], trimmed);
    buffer[trimmed.len] = '\n';
    try check_case(file, name, buffer[0 .. trimmed.len + 1], expected, outcome);
}

test "every tree-sitter corpus case: the same errors, on the same lines" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const path = "../tree-sitter-kreate/test/corpus";
    var directory = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer directory.close(io);
    var iterator = directory.iterate();
    var outcome: Outcome = .{};
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".txt")) continue;
        const limit: std.Io.Limit = .limited(limits.file_bytes_max);
        const text = try directory.readFileAlloc(io, entry.name, arena, limit);
        try check_file(entry.name, text, &outcome);
    }
    try testing.expectEqual(@as(u32, 0), outcome.disagreements);
    try testing.expectEqual(@as(u32, tree_sitter_error_lines.len), outcome.error_cases);
    try testing.expectEqual(@as(u32, known_differences.len), outcome.differences);
    assert(outcome.cases >= 80);
}
