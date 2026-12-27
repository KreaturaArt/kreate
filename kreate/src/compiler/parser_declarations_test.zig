//! The declaration parser's tests: the shape of every declaration form as s-expressions
//! (after tree-sitter-kreate's test/corpus/declarations.txt, answers.txt, lexical.txt and
//! errors.txt), every declaration error once at its token, every sample file and every
//! ```krt block of design/spec.md without an error, and a fuzz target over whole files.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const Parser = parser_module.Parser;
const limits = @import("core").limits;
const testing_support = @import("parser_testing.zig");
const static_storage = &testing_support.static_storage;
const print_errors = testing_support.print_errors;
const diagnostics = @import("diagnostics.zig");

fn expect_file(source: []const u8, expected: []const u8) !void {
    var parser = try Parser.init(source, static_storage.buffers());
    _ = try parser.parse_file();
    const tree = parser.tree();
    if (tree.errors.len > 0) {
        print_errors(&tree);
        return error.TestUnexpectedError;
    }
    testing_support.check_tree(&tree);
    var buffer: [4096]u8 = undefined;
    try testing.expectEqualStrings(expected, try testing_support.render(&tree, 0, &buffer));
}

test "variables, and names that never change as functions without inputs" {
    try expect_file(
        \\var coins = 7
        \\var carrying = .ribbon
        \\function days = 3
        \\function start_price = base_price(.saffron) * 2
    , "(root (var coins 7) (var carrying .ribbon) (function days 3) " ++
        "(function start_price (* (call base_price .saffron) 2)))");
}

test "enums" {
    try expect_file(
        \\enum Lamp: .dark, .lit, .bright
        \\enum Tide: .low = 1, .rising = 2, .high = -3
    , "(root (enum Lamp .dark .lit .bright) (enum Tide .low=1 .rising=2 .high=-3))");
}

test "one-line and table functions" {
    try expect_file(
        \\function price_of(spice) = base_price(spice) + day
        \\function profit = coins - start_coins
        \\function stall_name = | Wren's Spice Stall
        \\/// The sign above the stall.
        \\function coin_text(n)
        \\    if n == 0: | no coins
        \\    else if n == 1: | one coin
        \\    else: | {n} coins
        \\end function
    , "(root (function price_of(spice) (+ (call base_price spice) day)) " ++
        "(function profit (- coins start_coins)) (function stall_name (text | ///)) " ++
        "(function coin_text(n) (arm (== n 0) (text |)) (arm (== n 1) (text |)) " ++
        "(arm (text (| n)))))");
}

test "routines" {
    try expect_file(
        \\routine weigh(measures)
        \\    | I weighed out {measures} measures.
        \\    @seed_random(7)
        \\end routine
        \\
        \\routine check_stock
        \\    if stock == 0: go sold_out
        \\end routine
    , "(root (routine weigh(measures) (text (| measures)) (@seed_random 7)) " ++
        "(routine check_stock (if (branch (== stock 0) (go sold_out)))))");
}

test "extern routines and functions, with and without a fallback" {
    try expect_file(
        \\extern routine play_sound(name)
        \\/// The host binds it.
        \\extern routine give(what)
        \\    carrying + what
        \\end routine
        \\var after = 1
        \\extern function hp = 80
        \\extern function has_relic(relic)
        \\    if relic == .bell: true
        \\    else: false
        \\end function
        \\extern routine fight(foe) @wait
        \\/// The game plays the fight, then resumes.
        \\extern routine seed_all() @wait
        \\    @seed_random(7)
        \\end routine
        \\extern routine reseed()
        \\    @seed_random(7)
        \\end routine
        \\extern routine apply(outcome: .OutcomeId, n) @wait
        \\extern function cost(o: .OutcomeId) = 0
    , "(root (extern routine play_sound(name) ///) " ++
        "(extern routine give(what) (+= carrying what)) (var after 1) " ++
        "(extern function hp 80) " ++
        "(extern function has_relic(relic) (arm (== relic .bell) true) (arm false)) " ++
        "(extern routine fight(foe) @wait ///) " ++
        "(extern routine seed_all() @wait (@seed_random 7)) " ++
        "(extern routine reseed() (@seed_random 7)) " ++
        "(extern routine apply(outcome: .OutcomeId, n) @wait) " ++
        "(extern function cost(o: .OutcomeId) 0))");
}

test "areas" {
    try expect_file(
        \\area customer
        \\    var who = .nobody
        \\    var offer = price_of(.pepper)
        \\    cue greet
        \\    end cue
        \\end area
        \\
        \\area next_customer @shuffle
        \\end area
        \\
        \\area oskar_calls bark @shuffle
        \\end area
        \\area talk
        \\cue near
        \\end cue
        \\end area
    , "(root (area customer (var who .nobody) (var offer (call price_of .pepper)) " ++
        "(cue greet)) (area next_customer @shuffle) (area oskar_calls bark @shuffle) " ++
        "(area talk (cue near)))");
}

test "characters, props and answers" {
    try expect_file(
        \\character hilde
        \\    | Old Hilde
        \\    /// Old-fashioned and polite, a little dry.
        \\    # voice: alto
        \\    actor "Hilde"
        \\    var trust = 0
        \\    on talk: hilde_stall
        \\    cue aside side
        \\        | Hilde sniffed.
        \\    end cue
        \\end character
        \\actor gate "MarketGate"
        \\character wren
        \\    | Wren
        \\    on talk: standoff or wren_stall
        \\    on use(.herring): wren_herring
        \\end character
        \\on enter(gate): standoff or square
        \\on happen(.fireworks): fireworks_show
        \\on talk(harbour.pip): pip_at_fair
        \\on use(board, .lantern): board_read
        \\on @"talk": a
    , "(root (character hilde | /// # (actor \"Hilde\") (var trust 0) " ++
        "(on talk hilde_stall) (cue aside side (text |))) (prop gate \"MarketGate\") " ++
        "(character wren | (on talk standoff wren_stall) " ++
        "(on use (key .herring) wren_herring)) (on enter (key gate) standoff square) " ++
        "(on happen (key .fireworks) fireworks_show) " ++
        "(on talk (key harbour.pip) pip_at_fair) (on use (key board .lantern) board_read) " ++
        "(on @\"talk\" a))");
}

test "lexical: story tags and notes, comments, names, numbers, strings" {
    try expect_file(
        \\# title: The Last Ferry
        \\# author: kreate design samples
        \\/// A note on the story.
        \\// a comment
        \\/// a note for translators
        \\////////// a ruler is a comment
        \\//
        \\///
        \\var day = 1
    , "(root # # /// /// /// (var day 1))");
    try expect_file(
        \\var @"cue" = .@"end"
        \\var talk = market.wren.trust
        \\var x_1 = @times(booth)
        \\var a = 42
        \\var b = 0.5
        \\var c = "a \"quoted\" \\ string"
        \\var on_pier = true
    , "(root (var @\"cue\" .@\"end\") (var talk market.wren.trust) " ++
        "(var x_1 (@times booth)) (var a 42) (var b 0.5) " ++
        "(var c \"a \\\"quoted\\\" \\\\ string\") (var on_pier true))");
    try expect_file(comptime "// " ++ long_comment() ++ "\nvar y = 1", "(root (var y 1))");
}

test "expressions.txt: expressions as starting values" {
    const cases = [_][2][]const u8{
        .{ "var x = a or b and not c == d", "(var x (or a (and b (not (== c d)))))" },
        .{ "var x = not a == b", "(var x (not (== a b)))" },
        .{ "var x = not not a", "(var x (not (not a)))" },
        .{ "var x = a - b - c * d / e", "(var x (- (- a b) (/ (* c d) e)))" },
        .{ "var x = -1 - -a", "(var x (- (- 1) (- a)))" },
        .{
            "var x = carrying has .ribbon and known lacks .Clue",
            "(var x (and (has carrying .ribbon) (lacks known .Clue)))",
        },
        .{ "var x = [.kitchen, .Clue, .Tide.high]", "(var x (set .kitchen .Clue .Tide.high))" },
        .{
            "var x = .moth.power + .CardKind.moth.power",
            "(var x (+ .moth.power .CardKind.moth.power))",
        },
        .{ "var x = []", "(var x (set))" },
        .{
            "var x = price_of(.pepper, day + 1) + @max(3 - @this_visit(stall.haggled), 1)",
            "(var x (+ (call price_of .pepper (+ day 1)) " ++
                "(@max (- 3 (@this_visit stall.haggled)) 1)))",
        },
        .{ "var x = (a + b) * c", "(var x (* (paren (+ a b)) c))" },
    };
    try expect_cases(&cases);
}

test "inline.txt: inline heads of a function's text value" {
    const cases = [_][2][]const u8{
        .{ "function f = | You have {coins} coins.", "(function f (text (| coins)))" },
        .{
            "function f = | A clerk{if @times(booth) > 1: , still} sat {if late: late / early}.",
            "(function f (text (| (if (> (@times booth) 1)) (if late))))",
        },
        .{
            "function f = | {@shuffle: lamps / horn / ropes} {@em: tragedy} " ++
                "{@plural(n): coin / coins}",
            "(function f (text (| @shuffle @em (@plural n))))",
        },
        .{ "function f = | Wait{@pause(0.5)} there.", "(function f (text (| (@pause 0.5))))" },
        .{
            "function f = | Visit {@times(booth) + 1}.",
            "(function f (text (| (+ (@times booth) 1))))",
        },
        .{
            "function f = | {if c: {name_of(who)} waved / {@once: a / {x}}}",
            "(function f (text (| (if c) (call name_of who) @once x)))",
        },
        .{
            "function f = | {@once: a / / b} {if c:} {@em:}",
            "(function f (text (| @once (if c) @em)))",
        },
        .{
            "function f = | Braces \\{ and \\} and a backslash \\\\ and a slash \\/ here.",
            "(function f (text |))",
        },
        .{
            "function f = | See http://x.org/#a | b ? [c] -> d <- e // not a comment",
            "(function f (text |))",
        },
        .{ "function f = | either/or {if c: and/or}", "(function f (text (| (if c))))" },
        .{ "function f = | Hello, \\", "(function f (text |))" },
        .{ "function f = | \\", "(function f (text |))" },
        .{ "function f = | Hello, \\   ", "(function f (text |))" },
    };
    try expect_cases(&cases);
}

/// Each source parses without an error to `(root …)` around its expected declaration.
fn expect_cases(cases: []const [2][]const u8) !void {
    for (cases) |case| {
        var expected: [512]u8 = undefined;
        const root = try std.fmt.bufPrint(&expected, "(root {s})", .{case[1]});
        try expect_file(case[0], root);
    }
}

fn long_comment() []const u8 {
    comptime {
        var text: [1100]u8 = undefined;
        @memset(&text, 'x');
        const final = text;
        return &final;
    }
}

test "the wrong closer: a missing end cue, then a stray end" {
    var parser = try Parser.init(
        "area a\ncue b\n    | text\nend area\nend cue\nvar x = 1",
        static_storage.buffers(),
    );
    _ = try parser.parse_file();
    const tree = parser.tree();
    try testing.expectEqual(@as(usize, 2), tree.errors.len);
    try testing.expectEqual(ast.Error.Tag.missing_end_cue, tree.errors[0].tag);
    try testing.expectEqual(ast.Error.Tag.expected_declaration, tree.errors[1].tag);
    var buffer: [256]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    try testing.expectEqualStrings("(root (area a (cue b (text |))) (broken) (var x 1))", rendered);
}

const ErrorCase = struct {
    source: []const u8,
    tag: ast.Error.Tag,
    /// The text the error's token starts with, at its first place after `after`.
    at: []const u8,
    after: u32 = 0,
};

const error_cases = [_]ErrorCase{
    .{ .source = "do ? Knock\nvar x = 1", .tag = .expected_declaration, .at = "do" },
    .{ .source = "cue a\nend cue\nvar x = 1", .tag = .expected_declaration, .at = "cue" },
    .{ .source = "var x = 1\n# late tag", .tag = .expected_declaration, .at = "#" },
    .{ .source = "var cue = 1", .tag = .expected_name, .at = "cue =" },
    .{ .source = "var x 1", .tag = .expected_equal, .at = "1" },
    .{ .source = "//! reserved\n// the next line is fine", .tag = .invalid_token, .at = "//!" },
    .{ .source = "var x = \"a\tb\"", .tag = .invalid_token, .at = "\"a" },
    .{ .source = "// a\tb\nvar x = 1", .tag = .invalid_token, .at = "//" },
    .{ .source = "/// a\tb\nvar x = 1", .tag = .invalid_token, .at = "///" },
    .{
        .source = "area a\ncue b\n    | a\tb\nend cue\nend area",
        .tag = .invalid_token,
        .at = "| a",
    },
    .{
        .source = "area a\ncue c\n    x = \"abc\n    y = 1\nend cue\nend area",
        .tag = .invalid_token,
        .at = "\"abc",
    },
    .{ .source = "area a\ncue b\n    | text\nend area", .tag = .missing_end_cue, .at = "cue" },
    .{ .source = "extern var x = 1", .tag = .expected_function_or_routine, .at = "var" },
    .{ .source = "function f(x) x", .tag = .expected_function_value, .at = "x", .after = 13 },
    .{ .source = "area a\n| x\nend area", .tag = .expected_area_line, .at = "| x" },
    .{
        .source = "character c\n| C\n| D\nend character",
        .tag = .expected_character_line,
        .at = "| D",
    },
    .{
        .source = "function f\nif a: 1\nif b: 2\nelse: 3\nend function",
        .tag = .expected_table_line,
        .at = "if b",
    },
    .{
        .source = "function f\nelse: 3\nend function",
        .tag = .expected_function_value,
        .at = "else",
    },
    .{
        .source = "function f\nif a: 1\nelse: 3\nelse: 4\nend function",
        .tag = .expected_table_line,
        .at = "else: 4",
    },
    .{
        .source = "function f\nif a: 1\nelse b: 3\nend function",
        .tag = .expected_if_or_colon,
        .at = "b",
    },
    .{ .source = "function f\nif a 1\nelse: 3\nend function", .tag = .expected_colon, .at = "1" },
    .{
        .source = "area a\ncue b\nend cue\nvar x = 1\nend area",
        .tag = .misplaced_var,
        .at = "var",
    },
    .{
        .source = "character c\n| C\ncue b side\nend cue\nvar x = 1\nend character",
        .tag = .misplaced_var,
        .at = "var",
    },
    .{
        .source = "character c\n| C\ncue b side\nend cue\non talk: a\nend character",
        .tag = .misplaced_answer,
        .at = "on",
    },
    .{
        .source = "character c\n| C\nvar x = 1\nactor \"C\"\nend character",
        .tag = .misplaced_actor,
        .at = "actor",
    },
    .{
        .source = "character c\n| C\nactor \"C\"\nactor \"D\"\nend character",
        .tag = .misplaced_actor,
        .at = "actor \"D",
    },
    .{ .source = "area a\nvar x = 1\narea b\nend area", .tag = .missing_end_area, .at = "area a" },
    .{
        .source = "character c\n| C\narea b\nend area",
        .tag = .missing_end_character,
        .at = "character",
    },
    .{ .source = "routine r\n| x\nvar y = 1", .tag = .missing_end_routine, .at = "routine" },
    .{
        .source = "routine r\n| x\nend function\nend routine",
        .tag = .unmatched_end,
        .at = "function",
    },
    .{
        .source = "function f\nif a: 1\nelse: 2\nvar y = 1",
        .tag = .missing_end_function,
        .at = "function",
    },
    .{ .source = "actor gate gate", .tag = .expected_string, .at = "gate", .after = 7 },
    .{
        .source = "character c\n| C\nactor c\nend character",
        .tag = .expected_string,
        .at = "c\ne",
    },
    .{ .source = "enum E: x", .tag = .expected_dot_name, .at = "x" },
    .{ .source = "enum E .a", .tag = .expected_colon, .at = ".a" },
    .{ .source = "enum E: .a = b", .tag = .expected_integer, .at = "b" },
    .{ .source = "function f(x: y) = 1", .tag = .expected_dot_name, .at = "y" },
    .{ .source = "function f(x y) = 1", .tag = .expected_comma_or_paren_right, .at = "y" },
    .{ .source = "routine r(1)\nend routine", .tag = .expected_name, .at = "1" },
    .{
        .source = "routine r\nask\ndo ? x\nend ask\nend routine",
        .tag = .ask_in_routine,
        .at = "ask",
    },
    .{ .source = "routine r\ndo ? x\nend routine", .tag = .expected_body_line, .at = "do" },
    .{
        .source = "routine r\nelse: x\nend routine",
        .tag = .continuation_without_group,
        .at = "else",
    },
    .{ .source = "extern routine r\nend routine", .tag = .empty_routine_body, .at = "end" },
    .{ .source = "extern routine r\ndo ? x", .tag = .expected_declaration, .at = "do" },
    .{ .source = "function f\nif a: 1\nend function", .tag = .expected_else_arm, .at = "end" },
    .{
        .source = "character c\nactor \"C\"\nend character",
        .tag = .expected_name_line,
        .at = "actor",
    },
    .{ .source = "on talk(1): a", .tag = .expected_answer_key, .at = "1" },
    .{ .source = "on use(b, c): a", .tag = .expected_dot_name, .at = "c" },
    .{ .source = "on use(b: a", .tag = .expected_paren_right, .at = ":" },
    .{ .source = "on talk b", .tag = .expected_colon, .at = "b" },
    .{ .source = "on talk: 1", .tag = .expected_name, .at = "1" },
    .{ .source = "on 1: a", .tag = .expected_name, .at = "1" },
};

test "every declaration error once, at its token" {
    var seen: [@typeInfo(ast.Error.Tag).@"enum".field_names.len]bool = @splat(false);
    for (error_cases) |case| {
        var parser = try Parser.init(case.source, static_storage.buffers());
        _ = try parser.parse_file();
        const tree = parser.tree();
        const offset = std.mem.indexOfPos(u8, case.source, case.after, case.at).?;
        const right = tree.errors.len == 1 and tree.errors[0].tag == case.tag and
            tree.token_starts[tree.errors[0].token] == offset;
        if (!right) {
            std.debug.print("expected {t} at {d}:\n", .{ case.tag, offset });
            print_errors(&tree);
            return error.TestUnexpectedResult;
        }
        testing_support.check_tree(&tree);
        seen[@backingInt(case.tag)] = true;
    }
    const first = @backingInt(ast.Error.Tag.expected_declaration);
    const last = @backingInt(ast.Error.Tag.expected_answer_key);
    for (seen[first .. last + 1], first..) |found, index| {
        if (!found) {
            const tag: ast.Error.Tag = @fromBackingInt(@intCast(index));
            std.debug.print("no case for {t}\n", .{tag});
            return error.TestMissingCase;
        }
    }
}

fn expect_no_errors(path: []const u8, source: []const u8) !void {
    var parser = try Parser.init(source, static_storage.buffers());
    _ = try parser.parse_file();
    const tree = parser.tree();
    if (tree.errors.len > 0) {
        std.debug.print("{s}:\n", .{path});
        print_errors(&tree);
        return error.TestUnexpectedError;
    }
    testing_support.check_tree(&tree);
}

test "every sample file parses without an error" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var directory = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer directory.close(io);
    var walker = try directory.walk(arena);
    defer walker.deinit();
    var count: u32 = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".krt")) continue;
        const limit: std.Io.Limit = .limited(limits.file_bytes_max);
        const source = try directory.readFileAlloc(io, entry.path, arena, limit);
        try expect_no_errors(entry.path, source);
        count += 1;
    }
    assert(count >= 20);
}

/// The ```krt blocks of a Markdown file, without ```krt fragment blocks, as
/// tree-sitter-kreate/scripts/check_spec.py reads them: each line loses a list item's
/// three-space indent.
fn next_block(lines: *std.mem.SplitIterator(u8, .scalar), body: *std.Io.Writer) !?u32 {
    var line_number: u32 = 0;
    while (lines.next()) |line| {
        line_number += 1;
        if (!std.mem.eql(u8, std.mem.trim(u8, line, " "), "```krt")) continue;
        while (lines.next()) |inner| {
            line_number += 1;
            if (std.mem.eql(u8, std.mem.trim(u8, inner, " "), "```")) return line_number;
            const text = if (std.mem.startsWith(u8, inner, "   ")) inner[3..] else inner;
            try body.writeAll(text);
            try body.writeByte('\n');
        }
        return error.TestUnclosedBlock;
    }
    return null;
}

test "every krt block of the spec parses without an error" {
    const io = testing.io;
    const limit: std.Io.Limit = .limited(limits.file_bytes_max);
    const directory = std.Io.Dir.cwd();
    const spec = try directory.readFileAlloc(io, "../design/spec.md", testing.allocator, limit);
    defer testing.allocator.free(spec);
    var lines = std.mem.splitScalar(u8, spec, '\n');
    var buffer: [64 * 1024]u8 = undefined;
    var blocks: u32 = 0;
    var line_offset: u32 = 0;
    while (true) : (blocks += 1) {
        assert(blocks < 256);
        var body: std.Io.Writer = .fixed(&buffer);
        const lines_read = try next_block(&lines, &body) orelse break;
        line_offset += lines_read;
        var name_buffer: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "spec.md:{d}", .{line_offset});
        try expect_no_errors(name, body.buffered());
    }
    assert(blocks > 0);
}

/// Any bytes as a file: no crash, the stacks end empty, and the tree is well formed.
fn parse_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [4096]u8 = undefined;
    const source = input[0..smith.slice(&input)];
    var parser = Parser.init(source, static_storage.buffers()) catch return;
    _ = parser.parse_file() catch return;
    assert(parser.blocks.is_empty() and parser.frames.is_empty());
    assert(parser.scratch_count == 0 and parser.arguments_open == 0);
    assert(parser.asks_open == 0 and parser.prefix_pending == 0);
    testing_support.check_tree(&parser.tree());
}

test "fuzz: any file parses, or recovers, into a well-formed tree" {
    try testing.fuzz({}, parse_any, .{ .corpus = &.{
        "# title: x\n/// n\nvar coins = 7\nenum Tide: .low = 1, .high = -3\n" ++
            "function f(n: .Tide) = | {n}\n/// note\nfunction t\n    if a: 1\n" ++
            "    else: 2\nend function\nextern routine w(x) @wait\n/// n\n" ++
            "extern routine g()\n    x + 1\nend routine\nactor gate \"Gate\"\n" ++
            "on use(gate, .x): a or b\n",
        "area a bark @shuffle\n    var x = 1\n    cue c once\n        | t {x}\n" ++
            "        do ? go\n            ask\n                say ? y\\\n" ++
            "            end ask\n    end cue\nend area\ncharacter m\n    | M\n" ++
            "    actor \"M\"\n    on talk: a\n    cue s side\n        m: (x) | y\n" ++
            "    end cue\nend character\n",
        "area a\ncue b\n    | text\nend area\nend cue\nroutine r\nask\nfunction f\n" ++
            "if a: 1\nextern var\ncharacter c\nactor \"C\"\n",
    } });
}

/// The sample files, read once by the test below for the fuzz target that mutates them.
var samples_text: [256 * 1024]u8 = undefined;
var samples: [64][]const u8 = undefined;
var samples_count: u32 = 0;

fn load_samples() !void {
    const io = testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer directory.close(io);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var walker = try directory.walk(arena_state.allocator());
    defer walker.deinit();
    var used: usize = 0;
    samples_count = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".krt")) continue;
        const free = samples_text[used..];
        const text = try directory.readFile(io, entry.path, free);
        samples[samples_count] = text;
        samples_count += 1;
        used += text.len;
    }
    assert(samples_count >= 20);
}

/// A sample with a few bytes flipped, inserted or deleted: no crash, a well-formed tree,
/// every error at a token, and its diagnostics written.
fn parse_mutated_sample(_: void, smith: *testing.Smith) anyerror!void {
    assert(samples_count > 0);
    const sample = samples[smith.index(samples_count)];
    var buffer: [16 * 1024]u8 = undefined;
    assert(sample.len + 8 <= buffer.len);
    @memcpy(buffer[0..sample.len], sample);
    var length: usize = sample.len;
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
    const source = buffer[0..length];
    var parser = Parser.init(source, static_storage.buffers()) catch return;
    _ = parser.parse_file() catch return;
    assert(parser.blocks.is_empty() and parser.scratch_count == 0);
    const tree = parser.tree();
    testing_support.check_tree(&tree);
    var discard_buffer: [256]u8 = undefined;
    var discarding: std.Io.Writer.Discarding = .init(&discard_buffer);
    try diagnostics.write_errors(&discarding.writer, &tree, "mutated.krt");
}

test "fuzz: mutated samples parse, or recover, into a well-formed tree" {
    try load_samples();
    try testing.fuzz({}, parse_mutated_sample, .{ .corpus = &.{ "", "\x05\x00\x01", "abcdefgh" } });
}

test "a missing end records where its block ends" {
    var parser = try Parser.init("area a\ncue b\n    | text\nend area\n", static_storage.buffers());
    _ = try parser.parse_file();
    const tree = parser.tree();
    try testing.expectEqual(@as(usize, 1), tree.errors.len);
    const failure = tree.errors[0];
    try testing.expectEqual(ast.Error.Tag.missing_end_cue, failure.tag);
    try testing.expectEqualStrings("cue", tree.token_text(failure.token));
    try testing.expectEqualStrings("end", tree.token_text(failure.closer));
}

test "a function's and a routine's parameters are among their children" {
    const source =
        \\function cost(o: .OutcomeId, n) = n
        \\extern routine apply(a, b) @wait
        \\function bare = 1
    ;
    var parser = try Parser.init(source, static_storage.buffers());
    _ = try parser.parse_file();
    const tree = parser.tree();
    try testing.expectEqual(@as(usize, 0), tree.errors.len);
    testing_support.check_tree(&tree);
    const declarations = tree.list(tree.node(0).data.lhs);
    try testing.expectEqual(@as(usize, 3), declarations.len);
    const expected = [_][]const []const u8{ &.{ "o", "n" }, &.{ "a", "b" }, &.{} };
    for (declarations, expected) |declaration, names| {
        const children = testing_support.children_of(&tree, declaration);
        var parameters: u32 = 0;
        for (children) |child| {
            if (tree.node_tags[child] != .parameter) continue;
            const name = tree.token_text(tree.node_main_tokens[child]);
            try testing.expectEqualStrings(names[parameters], name);
            parameters += 1;
        }
        try testing.expectEqual(names.len, parameters);
    }
    // `cost`'s value follows its parameters.
    const cost_children = testing_support.children_of(&tree, declarations[0]);
    try testing.expectEqual(ast.Node.Tag.path, tree.node_tags[cost_children[2]]);
}
