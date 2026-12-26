//! The differential oracle (issue M1.5): kreate's parser (the `compiler` module) and
//! tree-sitter-kreate's grammar, run by the tree-sitter runtime, read the same inputs and
//! must agree whether each has errors, and when both find some, on the line of the first.
//! Columns may differ. The inputs: every sample, every ```krt block of design/spec.md
//! (tree-sitter-kreate/scripts/check_spec.py's extraction), every case of tree-sitter-kreate's
//! test corpus, and a fuzz target that mutates samples.
//!
//! An error for tree-sitter is an `ERROR` or `MISSING` node, or an `unclosed_*` node
//! (tree-sitter-kreate/README.md, "Recovering from half-written files"). `known_differences`
//! lists where the two may differ, each with its reason; any other disagreement is a bug in
//! one of the parsers.
//!
//! The runtime's C API is declared by hand, as in tree-sitter-kreate's bindings/zig/test.zig.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const grammar = @import("tree-sitter-kreate");
const ast = compiler.ast;
const Parser = compiler.parser.Parser;

const TreeSitterParser = opaque {};
const Tree = opaque {};

const Node = extern struct {
    context: [4]u32,
    id: ?*const anyopaque,
    tree: ?*const Tree,
};

const Point = extern struct { row: u32, column: u32 };

const TreeCursor = extern struct {
    tree: ?*const anyopaque,
    id: ?*const anyopaque,
    context: [3]u32,
};

extern fn ts_parser_new() callconv(.c) ?*TreeSitterParser;
extern fn ts_parser_set_language(
    parser: *TreeSitterParser,
    language: *const grammar.Language,
) callconv(.c) bool;
extern fn ts_parser_parse_string(
    parser: *TreeSitterParser,
    old_tree: ?*const Tree,
    source: [*]const u8,
    length: u32,
) callconv(.c) ?*Tree;
extern fn ts_tree_delete(tree: *Tree) callconv(.c) void;
extern fn ts_tree_root_node(tree: *const Tree) callconv(.c) Node;
extern fn ts_node_is_error(node: Node) callconv(.c) bool;
extern fn ts_node_is_missing(node: Node) callconv(.c) bool;
extern fn ts_node_type(node: Node) callconv(.c) [*:0]const u8;
extern fn ts_node_start_point(node: Node) callconv(.c) Point;
extern fn ts_node_end_point(node: Node) callconv(.c) Point;
extern fn ts_node_start_byte(node: Node) callconv(.c) u32;
extern fn ts_node_end_byte(node: Node) callconv(.c) u32;
extern fn ts_node_child_count(node: Node) callconv(.c) u32;
extern fn ts_node_child(node: Node, index: u32) callconv(.c) Node;
extern fn ts_tree_cursor_new(node: Node) callconv(.c) TreeCursor;
extern fn ts_tree_cursor_delete(cursor: *TreeCursor) callconv(.c) void;
extern fn ts_tree_cursor_current_node(cursor: *const TreeCursor) callconv(.c) Node;
extern fn ts_tree_cursor_goto_first_child(cursor: *TreeCursor) callconv(.c) bool;
extern fn ts_tree_cursor_goto_next_sibling(cursor: *TreeCursor) callconv(.c) bool;
extern fn ts_tree_cursor_goto_parent(cursor: *TreeCursor) callconv(.c) bool;

/// What a parser found: no error, or the line of its first one, from 1.
const Finding = struct {
    line: ?u32,
    /// The last line of tree-sitter's error node (known difference 3); `line` for kreate.
    last_line: u32 = 0,
    /// tree-sitter's error node's bytes; kreate's error's byte and its token's end.
    start: u32 = 0,
    end: u32 = 0,
    /// tree-sitter's error is an ERROR that starts with `true` or `false` (difference 8).
    boolean: bool = false,
    /// kreate's error is at a NOTE token (difference 6).
    note: bool = false,
    /// What stands there: tree-sitter's node type, or the parser's error tag.
    what: []const u8,
};

/// At most this many nodes are visited per tree.
const tree_sitter_nodes_max: u32 = 1 << 22;

const Lines = struct { first: u32, last: u32, start: u32, end: u32 };

/// The lines of a node that is an error, or null.
fn error_lines(node: Node) ?Lines {
    const kind = std.mem.span(ts_node_type(node));
    const marked = ts_node_is_error(node) or ts_node_is_missing(node) or
        std.mem.startsWith(u8, kind, "unclosed_");
    if (!marked) return null;
    return .{
        .first = ts_node_start_point(node).row + 1,
        .last = ts_node_end_point(node).row + 1,
        .start = ts_node_start_byte(node),
        .end = ts_node_end_byte(node),
    };
}

var tree_sitter_parser: ?*TreeSitterParser = null;

/// tree-sitter's first error, and its first leaving out an ERROR that holds only `true` or
/// `false` (known difference 8).
const TreeSitterFindings = struct { all: Finding, without_booleans: Finding };

/// Keeps the error node that starts on the earliest line; nodes that start on one line
/// make one region, from the first byte of any to the last.
fn take_first(finding: *Finding, lines: Lines, node: Node) void {
    if (finding.line != null and lines.first == finding.line.?) {
        finding.start = @min(finding.start, lines.start);
        finding.end = @max(finding.end, lines.end);
        finding.last_line = @max(finding.last_line, lines.last);
        finding.boolean = finding.boolean or boolean_error(node);
        return;
    }
    const first = finding.line == null or lines.first < finding.line.?;
    if (first) finding.* = .{
        .line = lines.first,
        .last_line = lines.last,
        .start = lines.start,
        .end = lines.end,
        .what = std.mem.span(ts_node_type(node)),
        .boolean = boolean_error(node),
    };
}

/// An ERROR node that starts with a `boolean`: `true` or `false` before `(` or `.name`.
fn boolean_error(node: Node) bool {
    if (!ts_node_is_error(node) or ts_node_child_count(node) == 0) return false;
    return std.mem.eql(u8, std.mem.span(ts_node_type(ts_node_child(node, 0))), "boolean");
}

/// tree-sitter's first errors, by an explicit walk of its tree with a cursor.
fn tree_sitter_findings(source: []const u8) !TreeSitterFindings {
    assert(source.len <= std.math.maxInt(u32));
    if (tree_sitter_parser == null) {
        const created = ts_parser_new() orelse return error.OutOfMemory;
        if (!ts_parser_set_language(created, grammar.language())) return error.Incompatible;
        tree_sitter_parser = created;
    }
    const length: u32 = @intCast(source.len);
    const tree = ts_parser_parse_string(tree_sitter_parser.?, null, source.ptr, length) orelse
        return error.ParseFailed;
    defer ts_tree_delete(tree);
    var cursor = ts_tree_cursor_new(ts_tree_root_node(tree));
    defer ts_tree_cursor_delete(&cursor);
    var findings: TreeSitterFindings = .{
        .all = .{ .line = null, .what = "" },
        .without_booleans = .{ .line = null, .what = "" },
    };
    var steps: u32 = 0;
    while (true) {
        steps += 1;
        assert(steps < tree_sitter_nodes_max);
        const node = ts_tree_cursor_current_node(&cursor);
        if (error_lines(node)) |lines| {
            take_first(&findings.all, lines, node);
            if (!boolean_error(node)) take_first(&findings.without_booleans, lines, node);
        }
        if (ts_tree_cursor_goto_first_child(&cursor)) continue;
        while (!ts_tree_cursor_goto_next_sibling(&cursor)) : (steps += 1) {
            assert(steps < tree_sitter_nodes_max);
            if (!ts_tree_cursor_goto_parent(&cursor)) return findings;
        }
    }
}

const tokens_max = 64 * 1024;

const Storage = struct {
    token_tags: [tokens_max]compiler.tokenizer.Tag = undefined,
    token_starts: [tokens_max]u32 = undefined,
    node_tags: [tokens_max]ast.Node.Tag = undefined,
    node_main_tokens: [tokens_max]u32 = undefined,
    node_data: [tokens_max]ast.Node.Data = undefined,
    extra_data: [4 * tokens_max]u32 = undefined,
    errors: [tokens_max]ast.Error = undefined,
    scratch: [tokens_max]u32 = undefined,
    pieces: [1024]compiler.line_text.Piece = undefined,

    fn buffers(storage: *Storage) compiler.parser.Buffers {
        return .{
            .token_tags = &storage.token_tags,
            .token_starts = &storage.token_starts,
            .node_tags = &storage.node_tags,
            .node_main_tokens = &storage.node_main_tokens,
            .node_data = &storage.node_data,
            .extra_data = &storage.extra_data,
            .errors = &storage.errors,
            .scratch = &storage.scratch,
            .pieces = &storage.pieces,
        };
    }
};

var parser_storage: Storage = .{};

/// The errors of kreate that tree-sitter may or may not see as errors (known differences 5
/// and 6); a reading of kreate's errors leaves out a set of these classes.
const Doubtful = enum(u8) { order, note };

/// The readings the comparison tries: every set of `Doubtful` classes, as a bit mask.
const readings: u8 = 1 << @typeInfo(Doubtful).@"enum".field_names.len;

fn doubtful(tree: *const ast.Ast, failure: ast.Error) ?Doubtful {
    if (failure.tag == .misplaced_needs or failure.tag == .misplaced_wants) return .order;
    if (refusal_in_option(tree, failure)) return .order;
    if (tree.token_tags[failure.token] == .note) return .note;
    return null;
}

/// Known difference 4: a number that runs into a letter, one invalid token for kreate.
fn number_into_letter(tree: *const ast.Ast) bool {
    for (tree.errors) |failure| {
        if (failure.tag != .invalid_token) continue;
        const start = tree.token_starts[failure.token];
        const reason = compiler.tokenizer.invalid_reason(tree.source, start);
        if (reason == .number_then_letter) return true;
    }
    return false;
}

/// Known difference 9: an error for a limit of spec §13.1, which tree-sitter doesn't check.
fn over_a_limit(tree: *const ast.Ast) bool {
    for (tree.errors) |failure| {
        switch (failure.tag) {
            .nesting_too_deep, .ask_too_deep, .line_too_deep => return true,
            .invalid_token => {
                const start = tree.token_starts[failure.token];
                const reason = compiler.tokenizer.invalid_reason(tree.source, start);
                if (reason == .line_token_too_long) return true;
            },
            else => {},
        }
    }
    return false;
}

/// Known difference 7: a line token or comment that is invalid for its tabs alone.
fn tab_in_line_token(tree: *const ast.Ast) bool {
    for (tree.errors) |failure| {
        if (failure.tag != .invalid_token) continue;
        const start = tree.token_starts[failure.token];
        if (compiler.tokenizer.invalid_reason(tree.source, start) != .control_byte) continue;
        const text = tree.source[start..compiler.tokenizer.token_end(tree.source, start)];
        const line_token = text[0] == '|' or text[0] == '?' or text[0] == '#' or
            std.mem.startsWith(u8, text, "//");
        if (!line_token) continue;
        var tabs_only = true;
        for (text) |byte| {
            if (byte < 0x20 and byte != '\t') tabs_only = false;
        }
        if (tabs_only) return true;
    }
    return false;
}

/// kreate's first error in a reading of the tree, leaving out the classes `leaving` names.
fn kreate_finding(tree: *const ast.Ast, leaving: u8) Finding {
    var finding: Finding = .{ .line = null, .what = "" };
    var least: u32 = std.math.maxInt(u32);
    for (tree.errors) |failure| {
        if (doubtful(tree, failure)) |class| {
            if (leaving & (@as(u8, 1) << @as(u3, @intCast(@backingInt(class)))) != 0) continue;
        }
        // A missing `end` counts where the block ends, as tree-sitter's `unclosed_block`
        // does (known difference 1).
        const offset = if (failure.closer != ast.none)
            tree.token_starts[failure.closer]
        else
            compiler.diagnostics.offset_of(tree, failure);
        if (offset >= least) continue;
        least = offset;
        const line = compiler.diagnostics.place_of(tree.source, offset).line;
        const start = tree.token_starts[failure.token];
        const token_end = compiler.tokenizer.token_end(tree.source, start);
        finding = .{
            .line = line,
            .last_line = line,
            .start = offset,
            .end = @max(offset, token_end),
            .what = @tagName(failure.tag),
            .note = tree.token_tags[failure.token] == .note,
        };
    }
    return finding;
}

const Difference = struct {
    /// An input's name (its path, or a corpus file and case), or "" for a rule.
    input: []const u8,
    reason: []const u8,
};

/// Where the two parsers may differ, each with its reason.
const known_differences = [_]Difference{
    .{ .input = "", .reason = order_reason },
    .{
        .input = "",
        .reason = "1. A block without its `end`: kreate's diagnostic stands at its opener " ++
            "(the `cue` of errors.txt's \"Missing end cue\", as M1.4.4 asks) and names where " ++
            "the block ends; tree-sitter puts a zero-width `unclosed_block` there. Spec " ++
            "§13.2.2 fixes no place. The oracle compares where the block ends: the error's " ++
            "`closer`.",
    },
    .{
        .input = "",
        .reason = "2. Invalid UTF-8 in a comment, a string, an `@\"…\"` name or a text, title " ++
            "or " ++
            "tag line: kreate reports the token (spec §2.1.2, goals §1.7: source is UTF-8; " ++
            "InvalidReason.not_utf8); tree-sitter accepts it (in a note and in code it reports " ++
            "it), and the two recover differently after it. Reported to the maintainer as a " ++
            "tree-sitter departure, minimal input `// a\\xffb`; until it is decided, the oracle " ++
            "doesn't compare an input that isn't UTF-8.",
    },
    .{
        .input = "",
        .reason = "3. tree-sitter's recovery may wrap valid tokens before the one it failed " ++
            "at into its ERROR node (`on near: crowd` then `cuø aside`: the ERROR starts at " ++
            "`crowd`), or blame the token before the one kreate blames (`candles = 3` then " ++
            "`etern function`: tree-sitter's ERROR is the `3`, kreate's error the `etern`; " ++
            "a stray `///` after `var coins = 7`, which tree-sitter's recovery lexes as `/` " ++
            "and a comment, its MISSING operand after the comments that follow). " ++
            "kreate's first error agrees when it lies on a line of tree-sitter's first error " ++
            "node, or on the token right before or right after that node.",
    },
    .{
        .input = "",
        .reason = "4. A number that runs into a letter (`1var`, `1e3`): kreate's tokenizer " ++
            "makes it one invalid token (goals §1.8 and spec §2.4.1: a number is never a name; " ++
            "Zig rejects `1var` too); tree-sitter reads INT `1` then IDENT `var`. §13.2.1 " ++
            "doesn't list the error, so the spec is ambiguous; reported to the maintainer. " ++
            "Its invalid token runs to the end of the line, so the two recover differently: " ++
            "until it is decided, the oracle doesn't compare an input with one.",
    },
    .{
        .input = "",
        .reason = "6. `///` where a NOTE can't stand but `/` can: kreate reads a NOTE, as " ++
            "everywhere " ++
            "(spec §2.2: exactly three slashes start a NOTE; goals §1.5: no parser state " ++
            "decides how a line lexes), and reports it there; tree-sitter's lexer, which only " ++
            "tries the tokens the parse state allows, reads `/` and a `//` comment, so " ++
            "`var x = f(a` / `/// note` / `2)` parses as `a / 2` without an error. Reported to " ++
            "the maintainer as a tree-sitter departure; until it is decided, the oracle also " ++
            "compares kreate's errors without those at a NOTE token, and a NOTE error of " ++
            "kreate agrees with a tree-sitter error up to the end of the next code line, " ++
            "which tree-sitter takes as the `/`'s operand.",
    },
    .{
        .input = "",
        .reason = "7. A tab in a text, title, tag or note line or a comment: kreate reports " ++
            "the token (spec " ++
            "§2.1.4, goals §1.2 and §1.6: a line token runs to the end of its line, and a tab " ++
            "in it is an error; inline code is inside its line token, §2.3). tree-sitter ends " ++
            "the text at the tab and reads the rest of the line as code, so `| x\\tend cue` " ++
            "closes its cue without an error, and reads a tab in inline code (`| {a\\t+ b}`) " ++
            "as space; its README says tabs in line tokens are errors. Reported to the " ++
            "maintainer as a tree-sitter departure; until it is decided, the oracle doesn't " ++
            "compare an input with such a line token.",
    },
    .{
        .input = "",
        .reason = "8. `true` or `false` before `(` or a dot name: spec §2.5 reads them as paths " ++
            "like any name, so `true(1)` and `true.y` parse and are name errors at the link; " ++
            "tree-sitter makes them `boolean` nodes and reports a syntax error " ++
            "(tree-sitter-kreate/README.md, \"What the grammar leaves to the linker\"). The " ++
            "oracle also compares tree-sitter's errors without an ERROR that starts with a " ++
            "`boolean`, and when tree-sitter's first error is one, kreate agrees with no " ++
            "error before it (it reads `true(O` on as a call and may find an error later).",
    },
    .{
        .input = "",
        .reason = "9. Limits of spec §13.1: kreate reports nesting deeper than 32 (75 `-` in a " ++
            "row), asks deeper than 8, inline logic deeper than 3 braces and a line token " ++
            "longer than 1024 bytes; tree-sitter checks no limit (its README, \"What the " ++
            "grammar leaves to the linker\"). The parse after such an error goes on " ++
            "differently, so the oracle doesn't compare an input with one.",
    },
};

const order_reason = "5. Order inside cues and options: spec §4.7 and §4.8 fix it (needs, then " ++
    "rows; needs and wants, then the refusal, then rows), and kreate reports a line out of " ++
    "order; tree-sitter lets them mix and reads an option's `else:` as its refusal wherever " ++
    "it stands, leaving both to the linker (tree-sitter-kreate/README.md, \"What the " ++
    "grammar leaves to the linker\"). A `wants` in a cue is no order: both report it. The " ++
    "oracle also compares kreate's errors without those out of order.";

/// Known difference 5: `else:` that continues no group, among an option's rows, where
/// tree-sitter reads a refusal. The option is the nearest line opener before it.
fn refusal_in_option(tree: *const ast.Ast, failure: ast.Error) bool {
    if (failure.tag != .continuation_without_group) return false;
    if (tree.token_tags[failure.token] != .keyword_else) return false;
    // `else:` reads as a refusal; `else if` continues no group for tree-sitter either.
    if (tree.token_tags[failure.token + 1] != .colon) return false;
    var token = failure.token;
    while (token > 0) {
        token -= 1;
        switch (tree.token_tags[token]) {
            .keyword_do, .keyword_say => return true,
            .keyword_cue, .keyword_with, .keyword_area, .keyword_character => return false,
            .keyword_routine, .keyword_function => return false,
            else => {},
        }
    }
    return false;
}

fn known(input: []const u8) bool {
    for (known_differences) |difference| {
        if (difference.input.len > 0 and std.mem.eql(u8, difference.input, input)) return true;
    }
    return false;
}

const Tally = struct {
    inputs: u32 = 0,
    with_errors: u32 = 0,
    known: u32 = 0,
    disagreements: u32 = 0,
};

fn agrees(source: []const u8, kreate: Finding, tree_sitter: Finding) bool {
    if (kreate.line == null or tree_sitter.line == null) {
        return kreate.line == null and tree_sitter.line == null;
    }
    return same_place(source, kreate, tree_sitter);
}

/// Known difference 3: kreate's first error on a line of tree-sitter's first error node, or
/// at the token right before or right after it, with only spaces and comments between.
fn same_place(source: []const u8, kreate: Finding, tree_sitter: Finding) bool {
    assert(kreate.line != null and tree_sitter.line != null);
    const line = kreate.line.?;
    if (line >= tree_sitter.line.? and line <= tree_sitter.last_line) return true;
    // Adjacent: only spaces, newlines and comments between the two.
    if (skip_gap(source, kreate.start) == skip_gap(source, tree_sitter.end)) return true;
    if (skip_gap(source, kreate.end) == skip_gap(source, tree_sitter.start)) return true;
    // Known difference 6: tree-sitter reads a stray NOTE as `/` with the next code as its
    // operand, so its error comes after that, on the line where the code goes on.
    if (!kreate.note or tree_sitter.start < kreate.start) return false;
    const next = skip_gap(source, kreate.end);
    const line_end = std.mem.indexOfScalarPos(u8, source, next, '\n') orelse source.len;
    return tree_sitter.start <= line_end;
}

/// The first byte at or after `index` that isn't a space, a newline or a plain comment.
fn skip_gap(source: []const u8, start: u32) u32 {
    var index = start;
    while (index < source.len) {
        const byte = source[index];
        if (byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r') {
            index += 1;
        } else if (std.mem.startsWith(u8, source[index..], "//") and
            !std.mem.startsWith(u8, source[index..], "///"))
        {
            index = @intCast(std.mem.indexOfScalarPos(u8, source, index, '\n') orelse source.len);
        } else break;
    }
    return index;
}

/// tree-sitter's error bytes and kreate's errors, for a disagreement.
fn print_details(source: []const u8, tree: *const ast.Ast, tree_sitter: Finding) void {
    std.debug.print("  tree-sitter: bytes {d} to {d}; kreate:\n", .{
        tree_sitter.start,
        tree_sitter.end,
    });
    for (tree.errors) |failure| {
        const offset = compiler.diagnostics.offset_of(tree, failure);
        const place = compiler.diagnostics.place_of(source, offset);
        std.debug.print("    {d}:{d} {t}\n", .{ place.line, place.column, failure.tag });
    }
}

/// Reads `source` with both parsers; prints and counts a disagreement.
fn compare(input: []const u8, source: []const u8, tally: *Tally) !void {
    tally.inputs += 1;
    if (!std.unicode.utf8ValidateSlice(source)) {
        tally.known += 1;
        return;
    }
    const tree_sitter_both = try tree_sitter_findings(source);
    const tree_sitter = tree_sitter_both.all;
    var parser = try Parser.init(source, parser_storage.buffers());
    _ = try parser.parse_file();
    const tree = parser.tree();
    const skipped = tab_in_line_token(&tree) or number_into_letter(&tree) or over_a_limit(&tree);
    if (skipped) {
        tally.known += 1;
        return;
    }
    // Known differences 5 and 6 are errors tree-sitter may or may not see: each reading of
    // kreate's errors, with and without them, may agree.
    const kreate = kreate_finding(&tree, 0);
    if (kreate.line != null or tree_sitter.line != null) tally.with_errors += 1;
    var agree = false;
    for (0..readings) |leaving| {
        const reading = kreate_finding(&tree, @intCast(leaving));
        if (agrees(source, reading, tree_sitter)) agree = true;
        if (agrees(source, reading, tree_sitter_both.without_booleans)) agree = true;
        // tree-sitter stops at `true(`; kreate reads on and may find an error later.
        const later = reading.line == null or reading.start >= tree_sitter.start;
        if (tree_sitter.boolean and later) agree = true;
    }
    if (agree and !known(input)) return;
    if (!agree and known(input)) {
        tally.known += 1;
        return;
    }
    tally.disagreements += 1;
    print_details(source, &tree, tree_sitter);
    std.debug.print("{s}: kreate {?d} ({s}), tree-sitter {?d} to {d} ({s}){s}\n", .{
        input,
        kreate.line,
        kreate.what,
        tree_sitter.line,
        tree_sitter.last_line,
        tree_sitter.what,
        if (agree) ", a stale known difference" else "",
    });
}

/// Every .krt file under ../samples, read into `samples`.
var samples_text: [512 * 1024]u8 = undefined;
var samples: [64]struct { path: []const u8, text: []const u8 } = undefined;
var paths_text: [8 * 1024]u8 = undefined;
var samples_count: u32 = 0;

fn load_samples() !void {
    if (samples_count > 0) return;
    const io = testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer directory.close(io);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var walker = try directory.walk(arena_state.allocator());
    defer walker.deinit();
    var text_used: usize = 0;
    var paths_used: usize = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".krt")) continue;
        assert(samples_count < samples.len);
        const text = try directory.readFile(io, entry.path, samples_text[text_used..]);
        const path = paths_text[paths_used..][0..entry.path.len];
        @memcpy(path, entry.path);
        samples[samples_count] = .{ .path = path, .text = text };
        samples_count += 1;
        text_used += text.len;
        paths_used += path.len;
    }
    assert(samples_count >= 20);
}

test "oracle: every sample" {
    try load_samples();
    var tally: Tally = .{};
    for (samples[0..samples_count]) |sample| try compare(sample.path, sample.text, &tally);
    try testing.expectEqual(@as(u32, 0), tally.disagreements);
}

/// The next ```krt block of a Markdown file (not ```krt fragment), as check_spec.py reads
/// it: each line loses a list item's three-space indent. Returns its opening line.
fn next_block(lines: *std.mem.SplitIterator(u8, .scalar), line: *u32, body: *std.Io.Writer) !?u32 {
    while (lines.next()) |text| {
        line.* += 1;
        if (!std.mem.eql(u8, std.mem.trim(u8, text, " "), "```krt")) continue;
        const opening = line.*;
        while (lines.next()) |inner| {
            line.* += 1;
            if (std.mem.eql(u8, std.mem.trim(u8, inner, " "), "```")) return opening;
            try body.writeAll(if (std.mem.startsWith(u8, inner, "   ")) inner[3..] else inner);
            try body.writeByte('\n');
        }
        return error.UnclosedBlock;
    }
    return null;
}

test "oracle: every krt block of the spec" {
    const io = testing.io;
    const limit: std.Io.Limit = .limited(1024 * 1024);
    const directory = std.Io.Dir.cwd();
    const spec = try directory.readFileAlloc(io, "../design/spec.md", testing.allocator, limit);
    defer testing.allocator.free(spec);
    var lines = std.mem.splitScalar(u8, spec, '\n');
    var line: u32 = 0;
    var buffer: [64 * 1024]u8 = undefined;
    var tally: Tally = .{};
    var blocks: u32 = 0;
    while (blocks < 256) : (blocks += 1) {
        var body: std.Io.Writer = .fixed(&buffer);
        const opening = try next_block(&lines, &line, &body) orelse break;
        var name_buffer: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "spec.md:{d}", .{opening});
        try compare(name, body.buffered(), &tally);
    }
    assert(blocks > 0);
    try testing.expectEqual(@as(u32, 0), tally.disagreements);
}

const Reading = enum { between, name, name_rule, source, expected };

fn is_rule(line: []const u8, byte: u8) bool {
    if (line.len < 3) return false;
    for (line) |each| if (each != byte) return false;
    return true;
}

/// Compares one corpus case's source, trimmed of blank lines and ended with a newline, as
/// `tree-sitter test` reads it.
fn compare_case(file: []const u8, name: []const u8, source: []const u8, tally: *Tally) !void {
    const trimmed = std.mem.trim(u8, source, "\n");
    var buffer: [16 * 1024]u8 = undefined;
    assert(trimmed.len + 1 <= buffer.len);
    @memcpy(buffer[0..trimmed.len], trimmed);
    buffer[trimmed.len] = '\n';
    var input_buffer: [256]u8 = undefined;
    const input = try std.fmt.bufPrint(&input_buffer, "{s}: {s}", .{ file, name });
    try compare(input, buffer[0 .. trimmed.len + 1], tally);
}

/// The cases of one corpus file: a `===` line, the name, a `===` line, the source, a `---`
/// line and the expected tree, up to the next case's first `===` line.
fn compare_corpus_file(file: []const u8, text: []const u8, tally: *Tally) !void {
    var reading: Reading = .between;
    var name: []const u8 = "";
    var source_start: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const line_end = std.mem.indexOfScalarPos(u8, text, index, '\n') orelse text.len;
        const line = text[index..line_end];
        const next = @min(line_end + 1, text.len);
        switch (reading) {
            .between, .expected => if (is_rule(line, '=')) {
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
                try compare_case(file, name, text[source_start..index], tally);
                reading = .expected;
            },
        }
        index = next;
        if (line_end == text.len) break;
    }
}

test "oracle: every case of tree-sitter-kreate's corpus" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const path = "../tree-sitter-kreate/test/corpus";
    var directory = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer directory.close(io);
    var iterator = directory.iterate();
    var tally: Tally = .{};
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".txt")) continue;
        const text = try directory.readFileAlloc(io, entry.name, arena, .limited(1024 * 1024));
        try compare_corpus_file(entry.name, text, &tally);
    }
    assert(tally.inputs >= 80);
    try testing.expectEqual(@as(u32, 0), tally.disagreements);
}

/// A sample with a few bytes flipped, inserted or deleted, read by both parsers.
fn compare_mutated_sample(_: void, smith: *testing.Smith) anyerror!void {
    assert(samples_count > 0);
    const sample = samples[smith.index(samples_count)];
    var buffer: [16 * 1024]u8 = undefined;
    assert(sample.text.len + 8 <= buffer.len);
    @memcpy(buffer[0..sample.text.len], sample.text);
    var length: usize = sample.text.len;
    const mutations = smith.valueRangeAtMost(u8, 1, 8);
    for (0..mutations) |_| {
        const position = smith.index(length + 1);
        const byte = smith.value(u8);
        switch (smith.valueRangeAtMost(u8, 0, 2)) {
            0 => if (position < length) {
                buffer[position] = byte;
            },
            1 => {
                const tail = buffer[position..length];
                std.mem.copyBackwards(u8, buffer[position + 1 .. length + 1], tail);
                buffer[position] = byte;
                length += 1;
            },
            else => if (position < length) {
                const tail = buffer[position + 1 .. length];
                std.mem.copyForwards(u8, buffer[position .. length - 1], tail);
                length -= 1;
            },
        }
    }
    var tally: Tally = .{};
    try compare(sample.path, buffer[0..length], &tally);
    if (tally.disagreements > 0) {
        std.debug.print("the input, {d} bytes:\n{s}\n", .{ length, buffer[0..length] });
        return error.ParsersDisagree;
    }
}

test "fuzz oracle: mutated samples, both parsers agree" {
    try load_samples();
    try testing.fuzz({}, compare_mutated_sample, .{ .corpus = &.{ "", "seed", "abcdefgh" } });
}
