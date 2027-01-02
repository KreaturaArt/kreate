//! The block and row parser's tests: the shape of cues, options, asks and every row kind as
//! s-expressions (after tree-sitter-kreate's test/corpus/cues_options.txt and rows.txt), and
//! every block and row error once at its token. Each case is a cue, read inside an area.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const ast = @import("ast.zig");
const limits = @import("core").limits;
const testing_support = @import("parser_testing.zig");
const static_storage = &testing_support.static_storage;
const print_errors = testing_support.print_errors;

/// A cue's lines inside an area, as a file.
fn in_area(comptime source: []const u8) []const u8 {
    return area_open ++ source ++ "\nend area\n";
}

const area_open = "area test\n";

/// Parses `source` inside an area; `expected` is its root as `(root …)`, without the area.
fn expect_cues(comptime source: []const u8, comptime expected: []const u8) !void {
    comptime assert(std.mem.startsWith(u8, expected, "(root "));
    var parser = try testing_support.parser_for(comptime in_area(source));
    _ = try parser.parse_file();
    const tree = parser.tree();
    if (tree.errors.len > 0) {
        print_errors(&tree);
        return error.TestUnexpectedError;
    }
    testing_support.check_tree(&tree);
    var buffer: [4096]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    const wrapped = comptime "(root (area test " ++ expected["(root ".len..] ++ ")";
    try testing.expectEqualStrings(wrapped, rendered);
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
    var parser = try testing_support.parser_for(comptime in_area(nested_asks(8)));
    _ = try parser.parse_file();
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
    .{ .source = "| x\ncue a\nend cue", .tag = .expected_area_line, .at = "| x" },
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
    .{ .source = "cue a\nend routine\nend cue", .tag = .unmatched_end, .at = "routine" },
    .{ .source = "cue a\n| x\n", .tag = .missing_end_cue, .at = "cue" },
    .{ .source = "cue a\n| x\ncue b\nend cue", .tag = .missing_end_cue, .at = "cue a" },
    .{ .source = "cue a\ndo ? x\nask\ndo ? y\nend cue", .tag = .missing_end_ask, .at = "ask" },
    .{ .source = "cue a\nx y\nend cue", .tag = .expected_text_line, .at = "y" },
    .{ .source = "cue a\nThe lamp is lit.\nend cue", .tag = .expected_text_line, .at = "lamp" },
    .{ .source = "cue a\nx on y\nend cue", .tag = .expected_text_line, .at = "on" },
    .{ .source = "cue a\nx 3\nend cue", .tag = .expected_path_row, .at = "3" },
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
    .{ .source = "cue a\nstock - price - 1\nend cue", .tag = .effect_one_term, .at = "- 1" },
    .{ .source = "cue a\nstock + price * 2 + 1\nend cue", .tag = .effect_one_term, .at = "+ 1" },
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
    inline for (error_cases) |case| {
        const source = comptime in_area(case.source);
        var parser = try testing_support.parser_for(source);
        _ = try parser.parse_file();
        const tree = parser.tree();
        const offset = std.mem.indexOfPos(u8, source, case.after + area_open.len, case.at).?;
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
    // The errors of cues and rows; parser_declarations_test.zig covers the rest.
    const first = @backingInt(ast.Error.Tag.expected_body_line);
    const last = @backingInt(ast.Error.Tag.expected_form_head);
    for (seen, 0..) |found, index| {
        const declaration_error = index >= @backingInt(ast.Error.Tag.expected_declaration) and
            index < first;
        if (index <= last or declaration_error) continue;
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
    var parser = try testing_support.parser_for(comptime in_area(source));
    _ = try parser.parse_file();
    const tree = parser.tree();
    const expected = [_]ast.Error.Tag{
        .expected_text_line,
        .expected_body_line,
        .tone_is_keyword,
        .expected_name,
        .expected_area_line,
    };
    try testing.expectEqual(expected.len, tree.errors.len);
    for (tree.errors, expected) |failure, tag| try testing.expectEqual(tag, failure.tag);
    var buffer: [256]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    try testing.expectEqualStrings(
        "(root (area test (cue a (broken x) (text |) (broken) (broken mara) " ++
            "(do ? (broken) (text |))) (broken) (cue b)))",
        rendered,
    );
}

test "a line out of order is reported and read on, so the next error is found too" {
    // Found by the oracle (M1.5): after a misplaced `needs`, recovery skipped the next line.
    const source =
        \\cue bell
        \\    | Deep under the water a bell tolls.
        \\    needs has_relic(.drowned_bell)
        \\    ? The tolling stops.
        \\    do ? Ring
        \\        | Rung.
        \\        needs rung
        \\        else: | Late refusal.
        \\    with aside
        \\    | After the options.
        \\end cue
    ;
    var parser = try testing_support.parser_for(comptime in_area(source));
    _ = try parser.parse_file();
    const tree = parser.tree();
    const expected = [_]ast.Error.Tag{
        .misplaced_needs,
        .expected_body_line,
        .misplaced_needs,
        .continuation_without_group,
        .row_after_options,
    };
    if (tree.errors.len != expected.len) print_errors(&tree);
    try testing.expectEqual(expected.len, tree.errors.len);
    for (tree.errors, expected) |failure, tag| try testing.expectEqual(tag, failure.tag);
    var buffer: [512]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    try testing.expectEqualStrings("(root (area test (cue bell (text |) " ++
        "(needs (call has_relic .drowned_bell)) (broken) " ++
        "(do ? (text |) (needs rung) (else (text |))) " ++
        "(with aside) (text |))))", rendered);
}

test "a broken line stays as a broken node with what it read, where it stood" {
    const source =
        \\var x = 1 +
        \\area market
        \\    var y = (2
        \\    cue c
        \\        z = f(a,
        \\        | Hello {name +} there
        \\        do ? Go
        \\            w = .
        \\    end cue
        \\end area
    ;
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    const tree = parser.tree();
    try testing.expectEqual(@as(usize, 5), tree.errors.len);
    testing_support.check_tree(&tree);
    var buffer: [512]u8 = undefined;
    const rendered = try testing_support.render(&tree, 0, &buffer);
    try testing.expectEqualStrings("(root (broken 1) (area market (broken 2) " ++
        "(cue c (broken z f a) (text (| (broken name))) (do ? (broken w)))))", rendered);
    // Each broken node has an error of its own, at or after its first token: newlines
    // aren't grammar, so `var x = 1 +` is reported at the next line's `area`.
    var errors_seen: [5]bool = @splat(false);
    var broken_count: u32 = 0;
    for (tree.node_tags, 0..) |tag, index| {
        if (tag != .broken) continue;
        broken_count += 1;
        const node = tree.node(@intCast(index));
        try testing.expect(!errors_seen[node.data.rhs]);
        errors_seen[node.data.rhs] = true;
        const failure = tree.errors[node.data.rhs];
        try testing.expect(tree.token_starts[failure.token] >= tree.token_starts[node.main_token]);
    }
    try testing.expectEqual(@as(u32, 5), broken_count);
}
