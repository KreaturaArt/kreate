//! The block and row parser's tests: the shape of cues, options, asks and every row kind as
//! s-expressions (after tree-sitter-kreate's test/corpus/cues_options.txt and rows.txt), every
//! syntax error once at its token, recovery, the cue bodies of the samples, and a fuzz target.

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

fn expect_cues(source: []const u8, expected: []const u8) !void {
    var parser = try Parser.init(source, static_storage.buffers());
    _ = try parser.parse_cues();
    const tree = parser.tree();
    if (tree.errors.len > 0) {
        print_errors(&tree);
        return error.TestUnexpectedError;
    }
    testing_support.check_tree(&tree);
    var buffer: [4096]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    try testing.expectEqualStrings(expected, rendered);
}

test "cue words" {
    try expect_cues(
        \\cue plain
        \\end cue
        \\cue first once
        \\end cue
        \\cue aside side
        \\end cue
        \\cue chatter side again
        \\end cue
    , "(root (cue plain) (cue first once) (cue aside side) (cue chatter side again))");
}

test "a cue with notes, needs, rows and options" {
    try expect_cues(
        \\cue booth again
        \\    /// The booth by the pier.
        \\    needs not harbour.left
        \\    | A clerk sat behind the glass.
        \\    do ? Knock on the glass
        \\        | I knocked.
        \\        # sfx: knock
        \\        go clerk
        \\    do wander once ? Walk along the pier first
        \\        go pier
        \\    say ? 'The gulls seem restless.'
        \\        needs harbour.wander
        \\        | 'They always are,' she said.
        \\    do
        \\        | There was nothing more to see out here.
        \\        go harbour
        \\end cue
    , "(root (cue booth again /// (needs (not harbour.left)) (text |) " ++
        "(do ? (text | #) (go clerk)) (do wander once ? (go pier)) " ++
        "(say ? (needs harbour.wander) (text |)) (do (text |) (go harbour))))");
}

test "an option with wants and a refusal" {
    try expect_cues(
        \\cue stall
        \\    do bought_lantern again ? Buy a lantern for {lantern_price} coins
        \\        /// The price changes with haggling.
        \\        # mood: hopeful
        \\        wants coins >= lantern_price
        \\        needs open
        \\        else: fenn: (gentle) | You're short, love.
        \\            also: feud + 1
        \\        coins - lantern_price
        \\        give(.lantern)
        \\end cue
    , "(root (cue stall (do bought_lantern again (? lantern_price) /// # " ++
        "(wants (>= coins lantern_price)) (needs open) " ++
        "(else (spoken(gentle) fenn |) (+= feud 1)) (-= coins lantern_price) " ++
        "(call give .lantern))))");
}

test "fallbacks: named, and starting with a row (k = 2)" {
    try expect_cues(
        \\cue b
        \\    do pier_left
        \\        | Nothing left.
        \\    do
        \\        coins = 0
        \\    do
        \\        market.wren.trust + 1
        \\    do x
        \\        y = 1
        \\    do
        \\        wren: | Bye.
        \\end cue
    , "(root (cue b (do pier_left (text |)) (do (= coins 0)) " ++
        "(do (+= market.wren.trust 1)) (do x (= y 1)) (do (spoken wren |))))");
}

test "with lines among the options" {
    try expect_cues(
        \\cue centre
        \\    | Here.
        \\    do ? Look around
        \\        | Stalls everywhere.
        \\    with chatter, market.gossip
        \\    do ? Leave
        \\        finish
        \\    with more
        \\end cue
    , "(root (cue centre (text |) (do ? (text |)) (with chatter market.gossip) " ++
        "(do ? finish) (with more)))");
}

test "ask in place, nested" {
    try expect_cues(
        \\cue face_off once
        \\    oskar: (booming) | Whose stall is the better one?
        \\    ask
        \\        do ? Side with Wren
        \\            sided = .wren
        \\            ask
        \\                say ? Truly.
        \\                say ? Mostly.
        \\            end ask
        \\        do ? Stay out of it
        \\            sided = .neither
        \\    end ask
        \\    | Old Hilde pushed between them.
        \\    do ? Leave
        \\        ask
        \\            do
        \\                finish
        \\        end ask
        \\        | Gone.
        \\end cue
    , "(root (cue face_off once (spoken(booming) oskar |) " ++
        "(ask (do ? (= sided .wren) (ask (say ?) (say ?))) (do ? (= sided .neither))) " ++
        "(text |) (do ? (ask (do finish)) (text |))))");
}

test "glue on a say title (on a do title or a tag it is an error)" {
    try expect_cues(
        \\cue b
        \\    say ? Hello\
        \\    | world.
        \\end cue
    , "(root (cue b (say ? (text |))))");
}

test "text runs join across tags, notes and comments" {
    try expect_cues(
        \\cue b
        \\    # scene: harbour
        \\    | The wind came off the water.
        \\    # mood: cold
        \\    /// Read slowly.
        \\
        \\    // a comment between the lines
        \\    | The last ferry rocked at the pier, {name}.
        \\    /// A note of the line above.
        \\    wave()
        \\    ///
        \\end cue
    , "(root (cue b # (text | # /// (| name) ///) (call wave) ///))");
}

test "spoken lines" {
    try expect_cues(
        \\cue b
        \\    mara: (stern) | You're late.
        \\    # mood: cold
        \\    /// Dry.
        \\    | Narration.
        \\    harbour.pip: | Hello!
        \\    @"bark": (@"once") | Escaped.
        \\end cue
    , "(root (cue b (spoken(stern) mara | # ///) (text |) (spoken harbour.pip |) " ++
        "(spoken(@\"once\") @\"bark\" |)))");
}

test "effects, uses and moves" {
    try expect_cues(
        \\cue b
        \\    coins = 7
        \\    coins + offer
        \\    stock - price * 2
        \\    carrying + .oil_can
        \\    weigh(2)
        \\    @seed_random(42)
        \\    @reset()
        \\    go customer(who = .ned, budget = 4)
        \\    go market.square
        \\    finish
        \\end cue
    , "(root (cue b (= coins 7) (+= coins offer) (-= stock (* price 2)) " ++
        "(+= carrying .oil_can) (call weigh 2) (@seed_random 42) (@reset) " ++
        "(go customer (who .ned) (budget 4)) (go market.square) finish))");
}

test "rows end without a terminator; a minus continues an expression" {
    try expect_cues(
        \\cue b
        \\    coins + offer
        \\    stock - 1
        \\    x = a
        \\    -1
        \\    y + -2 * z
        \\end cue
    , "(root (cue b (+= coins offer) (-= stock 1) (= x (- a 1)) (+= y (* (- 2) z))))");
}

test "conditional rows with also" {
    try expect_cues(
        \\cue b
        \\    if day == 1: | The first morning of the fair.
        \\    else if day == DAYS: | The last morning.
        \\        # mood: wistful
        \\    else: | Day {day}.
        \\    if mara.trust >= 1: mara: (warm) | Glad it's you.
        \\        also: mara.trust + 1
        \\        also: go square
        \\        also: @nudge(1)
        \\    if done:
        \\        finish
        \\    if late: | It was late.
        \\    | This always prints.
        \\    if a: x = 1
        \\    # t
        \\end cue
    , "(root (cue b (if (branch (== day 1) (text |)) (branch (== day DAYS) (text | #)) " ++
        "(branch (text (| day)))) (if (branch (>= mara.trust 1) (spoken(warm) mara |) " ++
        "(+= mara.trust 1) (go square) (@nudge 1))) (if (branch done finish)) " ++
        "(if (branch late (text |))) (text |) (if (branch a (= x 1))) #))");
}

test "variation rows" {
    try expect_cues(
        \\cue b
        \\    @stopping: | The square was still empty.
        \\    else: | A few early stalls were open.
        \\    else: | The square was full.
        \\    @shuffle: wren: | Fish!
        \\    else: coins + 1
        \\    @once: # a
        \\end cue
    , "(root (cue b (@stopping (branch (text |)) (branch (text |)) (branch (text |))) " ++
        "(@shuffle (branch (spoken wren |)) (branch (+= coins 1))) (@once (branch #))))");
}

test "inline heads of text lines, titles and tags" {
    try expect_cues(
        \\cue b
        \\    | You have {coins + 1}{if day == 1: x / {@em: y}}.
        \\    # mood: {mood}
        \\    say ? Buy for {price} {@plural(price): coin / coins}\
        \\end cue
    , "(root (cue b (text (| (+ coins 1) (if (== day 1)) @em) (# mood)) " ++
        "(say (? price (@plural price)))))");
}

fn nested_asks(comptime depth: u32) []const u8 {
    comptime {
        var text: []const u8 = "cue a\n";
        for (0..depth) |_| text = text ++ "ask\ndo ? x\n";
        for (0..depth) |_| text = text ++ "end ask\n";
        return text ++ "end cue\n";
    }
}

test "asks nest 8 deep" {
    var parser = try Parser.init(comptime nested_asks(8), static_storage.buffers());
    _ = try parser.parse_cues();
    try testing.expectEqual(@as(usize, 0), parser.tree().errors.len);
}

const ErrorCase = struct {
    source: []const u8,
    tag: ast.Error.Tag,
    /// The text the error's token starts with, at its first place in the source after
    /// `after`.
    at: []const u8,
    after: u32 = 0,
};

const error_cases = [_]ErrorCase{
    .{ .source = "| x\ncue a\nend cue", .tag = .expected_cue, .at = "| x" },
    .{ .source = "cue\nend cue", .tag = .expected_name, .at = "end" },
    .{ .source = "cue a\n= 1\nend cue", .tag = .expected_body_line, .at = "=" },
    .{ .source = "cue a\n$\nend cue", .tag = .invalid_token, .at = "$" },
    .{ .source = "cue a\n| x\nneeds b\nend cue", .tag = .misplaced_needs, .at = "needs" },
    .{ .source = "cue a\ndo ? x\n| y\nneeds b\nend cue", .tag = .misplaced_needs, .at = "needs" },
    .{ .source = "cue a\nwants b\nend cue", .tag = .misplaced_wants, .at = "wants" },
    .{ .source = "cue a\ndo\n| y\nwants b\nend cue", .tag = .misplaced_wants, .at = "wants" },
    .{ .source = "cue a\nelse: | x\nend cue", .tag = .continuation_without_group, .at = "else" },
    .{
        .source = "cue a\nif b: x = 1\n# t\nalso: y + 1\nend cue",
        .tag = .continuation_without_group,
        .at = "also",
    },
    .{
        .source = "cue a\ndo ? x\n| y\nelse: | z\nend cue",
        .tag = .continuation_without_group,
        .at = "else",
    },
    .{ .source = "cue a\nwith b\n| x\nend cue", .tag = .row_after_options, .at = "| x" },
    .{ .source = "cue a\nwith b\nask\nend cue", .tag = .row_after_options, .at = "ask" },
    .{
        .source = "cue a\nask\n| x\ndo ? y\nend ask\nend cue",
        .tag = .expected_option,
        .at = "| x",
    },
    .{ .source = "cue a\nask\nend ask\nend cue", .tag = .expected_option, .at = "ask" },
    .{
        .source = "cue a\nask\ndo ? y\nwith b\nend ask\nend cue",
        .tag = .join_in_ask,
        .at = "with",
    },
    .{ .source = "cue a\nend ask\nend cue", .tag = .unmatched_end, .at = "ask" },
    .{ .source = "cue a\nend area\nend cue", .tag = .unmatched_end, .at = "area" },
    .{ .source = "cue a\n| x\n", .tag = .missing_end_cue, .at = "cue" },
    .{ .source = "cue a\n| x\ncue b\nend cue", .tag = .missing_end_cue, .at = "cue a" },
    .{ .source = "cue a\ndo ? x\nask\ndo ? y\nend cue", .tag = .missing_end_ask, .at = "ask" },
    .{ .source = "cue a\nx y\nend cue", .tag = .expected_path_row, .at = "y" },
    .{ .source = "cue a\nx.y [1]\nend cue", .tag = .expected_path_row, .at = "[" },
    .{ .source = "cue a\n@wait\nend cue", .tag = .expected_builtin_row, .at = "end" },
    .{ .source = "cue a\nif b: if c: | x\nend cue", .tag = .expected_branch_row, .at = "if c" },
    .{ .source = "cue a\nif b: @once: | x\nend cue", .tag = .expected_branch_row, .at = "@once" },
    .{ .source = "cue a\nif b: ask\nend cue", .tag = .expected_branch_row, .at = "ask" },
    .{ .source = "cue a\nif b: /// n\nend cue", .tag = .expected_branch_row, .at = "///" },
    .{ .source = "cue a\nif b: | x\nelse c\nend cue", .tag = .expected_if_or_colon, .at = "c\n" },
    .{ .source = "cue a\nif b | x\nend cue", .tag = .expected_colon, .at = "| x" },
    .{ .source = "cue a\n@once: | x\nelse if c: | y\nend cue", .tag = .expected_colon, .at = "if" },
    .{ .source = "cue a\nif b: | x\nalso | y\nend cue", .tag = .expected_colon, .at = "| y" },
    .{ .source = "cue a\ndo\nwants b\nelse | y\nend cue", .tag = .expected_colon, .at = "| y" },
    .{ .source = "cue a\nmara: (bark) | x\nend cue", .tag = .tone_is_keyword, .at = "bark" },
    .{ .source = "cue a\nmara: (1) | x\nend cue", .tag = .expected_name, .at = "1" },
    .{ .source = "cue a\nmara: (x | y\nend cue", .tag = .expected_paren_right, .at = "| y" },
    .{ .source = "cue a\nmara:\nend cue", .tag = .expected_prose, .at = "end" },
    .{ .source = "cue a\ngo b(c 1)\nend cue", .tag = .expected_equal, .at = "1" },
    .{ .source = "cue a\ngo b()\nend cue", .tag = .expected_name, .at = ")" },
    .{ .source = "cue a\ngo 1\nend cue", .tag = .expected_name, .at = "1" },
    .{ .source = "cue a\nwith 1\nend cue", .tag = .expected_name, .at = "1" },
    .{
        .source = "cue a\ngo b(c = 1 d = 2)\nend cue",
        .tag = .expected_comma_or_paren_right,
        .at = "d",
    },
    .{ .source = "cue a\nx = \nend cue", .tag = .expected_expression, .at = "end" },
    .{ .source = "cue a\nstock - price - 1\nend cue", .tag = .expected_body_line, .at = "- 1" },
    .{ .source = "cue a\nx + not b\nend cue", .tag = .expected_expression, .at = "not" },
    .{
        .source = "cue a\nif a: x = 1\n also: x = 2\n also: x = 3\n also: x = 4\n also: x = 5\n" ++
            "end cue",
        .tag = .too_many_also_rows,
        .at = "also: x = 5",
    },
    .{ .source = nested_asks(9), .tag = .ask_too_deep, .at = "ask", .after = 94 },
    .{ .source = "cue a\n| a \\q\nend cue", .tag = .line_bad_escape, .at = "| a" },
    .{ .source = "cue a\n| a {x\nend cue", .tag = .line_unclosed_inline, .at = "| a" },
    .{
        .source = "cue a\n| {if a: {if b: {if c: {x}}}}\nend cue",
        .tag = .line_too_deep,
        .at = "| {",
    },
    .{ .source = "cue a\ndo ? Knock\\\nend cue", .tag = .line_glue_not_allowed, .at = "? K" },
    .{ .source = "cue a\n# sfx: knock\\\nend cue", .tag = .line_glue_not_allowed, .at = "# s" },
    .{ .source = "cue a\n| {a ? b}\nend cue", .tag = .line_sigil_in_code, .at = "| {" },
    .{ .source = "cue a\n| {a {b}}\nend cue", .tag = .line_brace_in_code, .at = "| {" },
    .{ .source = "cue a\n| a } b\nend cue", .tag = .line_stray_close, .at = "| a" },
    .{ .source = "cue a\n| a {} b\nend cue", .tag = .line_empty_inline, .at = "| a" },
    .{ .source = "cue a\n| {@em}\nend cue", .tag = .line_builtin_without_form, .at = "| {" },
    .{ .source = "cue a\n| {a $ b}\nend cue", .tag = .line_invalid_code, .at = "| {" },
    .{ .source = "cue a\n| {a b}\nend cue", .tag = .expected_brace_right, .at = "b}" },
    .{ .source = "cue a\n| {coins: x}\nend cue", .tag = .expected_form_head, .at = "coins" },
};

test "every block and row error once, at its token" {
    var seen: [@typeInfo(ast.Error.Tag).@"enum".field_names.len]bool = @splat(false);
    for (error_cases) |case| {
        var parser = try Parser.init(case.source, static_storage.buffers());
        _ = try parser.parse_cues();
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
    const first = @backingInt(ast.Error.Tag.expected_cue);
    for (seen[first..], first..) |found, index| {
        if (!found) {
            const tag: ast.Error.Tag = @fromBackingInt(@intCast(index));
            std.debug.print("no case for {t}\n", .{tag});
            return error.TestMissingCase;
        }
    }
}

test "recovery: each bad row is one error, and the rows after it parse" {
    const source =
        \\cue a
        \\    x y
        \\    | ok
        \\    = 2
        \\    mara: (bark) | z
        \\    do ? Fine
        \\        go (
        \\        | still here
        \\end cue
        \\| stray
        \\| lines
        \\cue b
        \\end cue
    ;
    var parser = try Parser.init(source, static_storage.buffers());
    _ = try parser.parse_cues();
    const tree = parser.tree();
    const expected = [_]ast.Error.Tag{
        .expected_path_row,
        .expected_body_line,
        .tone_is_keyword,
        .expected_name,
        .expected_cue,
    };
    try testing.expectEqual(expected.len, tree.errors.len);
    for (tree.errors, expected) |failure, tag| try testing.expectEqual(tag, failure.tag);
    var buffer: [256]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    try testing.expectEqualStrings("(root (cue a (text |) (do ? (text |))) (cue b))", rendered);
}

/// Every `cue … end cue` span of `source`, by its lines, read as a file of cues.
fn parse_sample_cues(path: []const u8, source: []const u8) !u32 {
    var count: u32 = 0;
    var start: ?usize = null;
    var line_start: usize = 0;
    while (line_start < source.len) {
        const line_end = std.mem.indexOfScalarPos(u8, source, line_start, '\n') orelse source.len;
        const line = std.mem.trimStart(u8, source[line_start..line_end], " ");
        if (std.mem.startsWith(u8, line, "cue ")) start = line_start;
        if (std.mem.startsWith(u8, line, "end cue")) {
            const span = source[start.?..line_end];
            var parser = try Parser.init(span, static_storage.buffers());
            _ = try parser.parse_cues();
            if (parser.tree().errors.len > 0) {
                std.debug.print("{s}:\n", .{path});
                print_errors(&parser.tree());
                return error.TestUnexpectedError;
            }
            count += 1;
            start = null;
        }
        line_start = line_end + 1;
    }
    return count;
}

test "the cue bodies of every sample parse without an error" {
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
        count += try parse_sample_cues(entry.path, source);
    }
    assert(count >= 100);
}

/// Any bytes: no crash, the stacks end empty, the root holds only cues, and the tree is well
/// formed.
fn parse_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [4096]u8 = undefined;
    const source = input[0..smith.slice(&input)];
    var parser = Parser.init(source, static_storage.buffers()) catch return;
    const list = parser.parse_cues() catch return;
    assert(parser.blocks.is_empty() and parser.frames.is_empty());
    assert(parser.scratch_count == 0 and parser.arguments_open == 0);
    const tree = parser.tree();
    for (tree.list(list)) |cue| assert(tree.node(cue).tag == .cue);
    testing_support.check_tree(&tree);
}

test "fuzz: any bytes parse as cues, or recover, into a well-formed tree" {
    try testing.fuzz({}, parse_any, .{ .corpus = &.{
        "cue booth again\n    needs not harbour.left\n    | A clerk {if c: x / {y}}.\n" ++
            "    do wander once ? Walk {n}\n        wants a\n        else: b + 1\n" ++
            "            also: go pier(x = 1)\n    with side_a, b.c\nend cue\n",
        "cue face_off once\n    oskar: (booming) | Whose?\n    ask\n        do ? Side\n" ++
            "            ask\n                say ? Truly.\\\n            end ask\n    end ask\n" ++
            "    @stopping: | a\n    else: | b\n    if x: | y\n    else if z: finish\nend cue\n",
        "cue a\n    x y\n    mara: (bark) | z\n    = 2\n    end ask\ncue b\n| x\n",
    } });
}
