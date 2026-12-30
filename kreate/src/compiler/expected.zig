//! What may stand at the end of a script's beginning (spec §14, §15), for the completion of
//! `kreate lsp`. The parser reads the beginning as it reads a file: where the end stopped it,
//! its error says what it needed there, and where the end stands after a whole line, the
//! blocks that are open say what may follow (token_sets.zig). So nothing here reads the
//! grammar a second time.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const ast = @import("ast.zig");
const tokenizer = @import("tokenizer.zig");
const parser_module = @import("parser.zig");
const parser_blocks = @import("parser_blocks.zig");
const token_sets = @import("token_sets.zig");
const unit_references = @import("unit_references.zig");
const builtins = core.builtins.builtins;
const Block = parser_module.Block;
const BlockKind = parser_module.BlockKind;
const ParseError = parser_module.ParseError;
const Parser = parser_module.Parser;
const Tag = tokenizer.Tag;
const TagSet = tokenizer.TagSet;
const TokenIndex = ast.TokenIndex;
const none = ast.none;

/// The names that may stand somewhere, by what refers there (spec §3.3).
pub const Names = enum {
    none,
    /// What an expression reads or calls.
    value,
    /// What a row starts with: a variable it sets, a routine, or who speaks.
    row,
    /// After `go`, and what an `on` line answers with.
    area,
    /// After `with`.
    side_cue,
    /// After `on`.
    event,
    /// The key of an `on` line: a character or a prop.
    actor,
    /// A variable of the area at `Expected.path`, in the `( )` of a `go`.
    setting,
    /// A tone of the speaker at `Expected.path`.
    tone,
    /// A parameter's type.
    parameter_type,
    /// What `@times` and its like take.
    history,
    /// What `@reset` takes.
    folder,
    /// After what the parser couldn't read: any of them.
    any,
};

/// Built-ins, by their ids.
pub const BuiltinSet = std.StaticBitSet(builtins.len);

fn of_classes(comptime classes: []const core.builtins.Class) BuiltinSet {
    return comptime set: {
        var set: BuiltinSet = .empty;
        for (builtins, 0..) |builtin, id| {
            const is_one = std.mem.findScalar(core.builtins.Class, classes, builtin.class) != null;
            if (is_one) set.set(id);
        }
        assert(set.count() >= classes.len);
        break :set set;
    };
}

fn of_names(comptime names: []const []const u8) BuiltinSet {
    return comptime set: {
        var set: BuiltinSet = .empty;
        for (names) |name| set.set(core.builtins.ids.get(name).?);
        assert(set.count() == names.len);
        break :set set;
    };
}

pub const Expected = struct {
    names: Names = .none,
    /// Whether an item or an enum may stand, `.moth`.
    items: bool = false,
    /// The keywords.
    words: TagSet = .empty,
    /// The word after an `end` that may stand.
    end_word: ?Tag = null,
    builtins: BuiltinSet = .empty,
    /// The first and the last token of the path before it that says which names they are.
    path: ?struct { first: TokenIndex, last: TokenIndex } = null,
    /// The name of the area, character, function or routine around it.
    scope: ?TokenIndex = null,

    const operators: Expected = .{ .words = .initMany(&.{
        .keyword_and, .keyword_or, .keyword_has, .keyword_lacks,
    }) };

    const value: Expected = .{
        .names = .value,
        .items = true,
        .words = .initOne(.keyword_not),
        .builtins = of_classes(&.{.value}),
    };

    /// What a set of the parser's says, for a completion.
    fn of_set(set: TagSet) Expected {
        var words: TagSet = .empty;
        var tags = set.iterator();
        while (tags.next()) |tag| {
            if (tag.keyword() != null) words.insert(tag);
        }
        const is_branch = !set.contains(.note);
        const row_builtins = if (is_branch)
            of_classes(&.{.routine})
        else
            of_classes(&.{ .routine, .variation });
        return .{
            .names = if (set.contains(.identifier)) .row else .none,
            .words = words,
            .builtins = if (set.contains(.builtin)) row_builtins else .empty,
        };
    }

    fn is_empty(expected: *const Expected) bool {
        const no_names = expected.names == .none and !expected.items;
        return no_names and expected.words.eql(.empty) and expected.builtins.count() == 0;
    }
};

/// The tokens that the end of a text belongs to: from `start` up to its `end_of_file`, `end`.
const Reading = struct {
    parser: *const Parser,
    start: TokenIndex,
    end: TokenIndex,

    /// The tag of the token `back` before the end, or `end_of_file` before `start`.
    fn tag_back(reading: Reading, back: u32) Tag {
        assert(back >= 1);
        if (reading.end < reading.start + back) return .end_of_file;
        return reading.parser.buffers.token_tags[reading.end - back];
    }

    fn first_tag(reading: Reading) Tag {
        return reading.parser.buffers.token_tags[reading.start];
    }

    /// The error at the end, if the parser stopped there.
    fn failure_at_end(reading: Reading) ?ast.Error.Tag {
        const parser = reading.parser;
        assert(parser.buffers.token_tags[reading.end] == .end_of_file);
        if (parser.error_count == 0 or parser.errors_dropped > 0) return null;
        const failure = parser.buffers.errors[parser.error_count - 1];
        return if (failure.token == reading.end) failure.tag else null;
    }

    /// The innermost `(` that is open at the end, or null within a set or outside of any.
    fn open_paren(reading: Reading) ?TokenIndex {
        const tags = reading.parser.buffers.token_tags;
        var closed: u32 = 0;
        var token = reading.end;
        while (token > reading.start) {
            token -= 1;
            switch (tags[token]) {
                .paren_right, .bracket_right => closed += 1,
                .paren_left, .bracket_left => {
                    if (closed == 0) return if (tags[token] == .paren_left) token else null;
                    closed -= 1;
                },
                else => {},
            }
        }
        return null;
    }

    /// The first token of the path that ends right before `after`.
    fn path_start(reading: Reading, after: TokenIndex) ?TokenIndex {
        const tags = reading.parser.buffers.token_tags;
        var token = after;
        while (token > reading.start) {
            token -= 1;
            if (tags[token] == .identifier) return token;
            if (tags[token] != .dot_name) return null;
        }
        return null;
    }
};

/// What may stand at the end of `parser`'s source, a script up to where a name or a word would
/// start.
pub fn at_end(parser: *Parser) ParseError!Expected {
    assert(parser.token_index == 0);
    const last_step = try parser_blocks.read_beginning(parser);
    assert(parser.peek() == .end_of_file);
    const is_new_line = starts_line(parser.source);
    const last = last_step orelse return line_of(parser);
    const reading: Reading = .{ .parser = parser, .start = last.start, .end = parser.token_index };
    const failure = reading.failure_at_end();
    if (failure == null and is_new_line) return line_of(parser);
    var expected: Expected = if (failure) |tag|
        needed(reading, tag)
    else if (last.is_broken)
        .{ .names = .any, .items = true }
    else
        continued(reading);
    if (is_new_line and expected.is_empty()) return line_of(parser);
    expected.scope = scope_of(parser) orelse function_name(reading);
    return expected;
}

/// What may stand at the end of the source in an inline form's code, which starts at byte
/// `start`, after its `{`. `outer` is what `at_end` said of the same text.
pub fn in_head(parser: *Parser, start: u32, outer: *const Expected) ParseError!Expected {
    assert(parser.peek() == .end_of_file and start <= parser.source.len);
    const first = parser.token_count;
    var head: tokenizer.Tokenizer = .init_at(parser.source, start);
    const is_form = head.next().tag == .keyword_if;
    const source_end: u32 = @intCast(parser.source.len);
    if (parser.parse_inline_head(if (is_form) .form else .expression, start, source_end)) |node| {
        assert(node < parser.node_count);
    } else |failure| {
        if (failure != error.SyntaxError) return failure;
    }
    const reading: Reading = .{ .parser = parser, .start = first, .end = parser.token_count - 1 };
    var expected: Expected = if (reading.failure_at_end()) |tag|
        needed(reading, tag)
    else if (parser.operator_token == reading.end)
        .operators
    else
        .{ .names = .any, .items = true };
    if (reading.start == reading.end) {
        expected.words.insert(.keyword_if);
        expected.builtins.setUnion(comptime of_classes(&.{ .text_form, .variation, .marker }));
    }
    expected.scope = outer.scope;
    return expected;
}

/// Whether only spaces stand on the last line of `source`.
fn starts_line(source: []const u8) bool {
    const line_start = if (std.mem.findScalarLast(u8, source, '\n')) |at| at + 1 else 0;
    return std.mem.trim(u8, source[line_start..], " \t\r").len == 0;
}

/// The name of the block around the end that has names of its own (spec §3.2).
fn scope_of(parser: *const Parser) ?TokenIndex {
    for (parser.blocks.items[0..parser.blocks.count]) |block| {
        const has_names = switch (block.kind) {
            .area, .character, .routine, .function_table => true,
            .cue, .option, .ask => false,
        };
        if (has_names) return name_after(parser, block.token);
    }
    return null;
}

/// The name of the function whose value the end stands in, on its one line.
fn function_name(reading: Reading) ?TokenIndex {
    const is_extern = reading.first_tag() == .keyword_extern;
    const keyword = reading.start + @intFromBool(is_extern);
    if (reading.parser.buffers.token_tags[keyword] != .keyword_function) return null;
    return name_after(reading.parser, keyword);
}

fn name_after(parser: *const Parser, keyword: TokenIndex) ?TokenIndex {
    assert(keyword + 1 < parser.token_count);
    return if (parser.buffers.token_tags[keyword + 1] == .identifier) keyword + 1 else null;
}

/// A new line of the innermost block, or of the ones around it that it may end for.
fn line_of(parser: *const Parser) Expected {
    assert(parser.peek() == .end_of_file);
    var starts = continuations(parser);
    var end_word: ?Tag = null;
    var position = parser.blocks.count;
    while (position > 0) {
        position -= 1;
        const block = &parser.blocks.items[position];
        starts.setUnion(lines_left(block));
        // An extern routine without a body has no `end`.
        const is_bodiless = block.kind == .routine and block.phase == .header;
        if (is_bodiless) starts.setUnion(token_sets.declaration_start);
        if (block.kind == .option) continue;
        end_word = end_word_of(block.kind);
        break;
    } else starts.setUnion(token_sets.declaration_start);
    var expected: Expected = .of_set(starts);
    if (expected.words.contains(.keyword_end)) expected.end_word = end_word.?;
    expected.scope = scope_of(parser);
    return expected;
}

/// The lines that may stand in a block after those it has: the rest are reported there.
fn lines_left(block: *const Block) TagSet {
    const lines = token_sets.line_start_of(block.kind);
    const removed: []const Tag = switch (block.kind) {
        .area => switch (block.phase) {
            .rows => &.{.keyword_var},
            else => &.{},
        },
        .character => switch (block.phase) {
            .header => &.{},
            .conditions => &.{.keyword_actor},
            .rows, .options => &.{ .keyword_actor, .keyword_var, .keyword_on },
        },
        .cue => switch (block.phase) {
            .header, .conditions => &.{},
            .rows => &.{.keyword_needs},
            .options => return .initMany(&.{
                .keyword_do, .keyword_say, .keyword_with, .keyword_end,
            }),
        },
        .option => switch (block.phase) {
            .conditions => &.{},
            else => &.{ .keyword_needs, .keyword_wants, .keyword_else },
        },
        .routine => if (block.phase == .header) &.{.keyword_end} else &.{},
        .function_table => switch (block.phase) {
            .header => &.{ .keyword_else, .keyword_end },
            .conditions => &.{ .keyword_if, .keyword_end },
            .rows, .options => &.{ .keyword_if, .keyword_else },
        },
        .ask => &.{},
    };
    return lines.differenceWith(.initMany(removed));
}

/// The `else` and `also` that go on the row before the end.
fn continuations(parser: *const Parser) TagSet {
    if (parser.blocks.count == 0) return .empty;
    const block = &parser.blocks.items[parser.blocks.count - 1];
    if (parser.scratch_count == block.scratch_base) return .empty;
    const tree = parser.tree();
    const row = tree.node(parser.buffers.scratch[parser.scratch_count - 1]);
    switch (row.tag) {
        .refusal => return .initOne(.keyword_also),
        .variation => return token_sets.continuation,
        .if_group => {
            const branches = tree.list(row.data.lhs);
            const branch = tree.node(branches[branches.len - 1]);
            // Nothing but an `also` follows the last branch, the one without a condition.
            const is_last = branch.data.lhs == none;
            return if (is_last) .initOne(.keyword_also) else token_sets.continuation;
        },
        else => return .empty,
    }
}

/// The word that `end` closes a block of this kind with.
fn end_word_of(kind: BlockKind) Tag {
    return switch (kind) {
        .area => .keyword_area,
        .character => .keyword_character,
        .routine => .keyword_routine,
        .function_table => .keyword_function,
        .cue => .keyword_cue,
        .ask => .keyword_ask,
        .option => unreachable,
    };
}

/// What goes on a line that could end where the text does.
fn continued(reading: Reading) Expected {
    const parser = reading.parser;
    if (parser.operator_token == reading.end) return .operators;
    const count = reading.end - reading.start;
    const last = reading.tag_back(1);
    switch (reading.first_tag()) {
        .keyword_cue => {
            const words: []const Tag = switch (last) {
                .identifier => &.{ .keyword_once, .keyword_again, .keyword_side },
                .keyword_side => &.{.keyword_again},
                else => &.{},
            };
            return .{ .words = .initMany(words) };
        },
        .keyword_do, .keyword_say => if (count == 1 or (count == 2 and last == .identifier)) {
            return .{ .words = .initMany(&.{ .keyword_once, .keyword_again }) };
        },
        .keyword_area => switch (last) {
            .identifier => return .{
                .words = .initOne(.keyword_bark),
                .builtins = of_names(&.{ "@shuffle", "@event" }),
            },
            .keyword_bark => return .{ .builtins = of_names(&.{"@shuffle"}) },
            else => {},
        },
        .keyword_extern => if (last == .identifier or last == .paren_right) {
            const next = parser.buffers.token_tags[reading.start + 1];
            if (next == .keyword_routine) return .{ .builtins = of_classes(&.{.header_word}) };
        },
        .keyword_on => return .{ .words = .initOne(.keyword_or) },
        else => {},
    }
    return .{};
}

/// What the parser needed at the end, where it recorded `failure`.
fn needed(reading: Reading, failure: ast.Error.Tag) Expected {
    // A frame of an expression is open: an operator may go on it as well as its `)`.
    if (reading.parser.operator_token == reading.end) return .operators;
    switch (failure) {
        .expected_expression => return needed_operand(reading),
        .expected_name => return needed_name(reading),
        .expected_answer_key => return .{ .names = .actor, .items = true },
        .expected_dot_name => {
            return .{ .items = reading.first_tag() == .keyword_on };
        },
        .expected_parameter_type => return .{ .names = .parameter_type, .items = true },
        .expected_branch_row => return .of_set(token_sets.branch_row_start),
        .expected_if_or_colon, .expected_function_value => {
            return .{ .words = .initOne(.keyword_if) };
        },
        .expected_function_or_routine => {
            return .{ .words = .initMany(&.{ .keyword_function, .keyword_routine }) };
        },
        .unmatched_end => {
            const blocks = &reading.parser.blocks;
            const block = blocks.items[blocks.count - 1];
            return .{ .words = .initOne(end_word_of(block.kind)) };
        },
        else => return .{},
    }
}

fn needed_operand(reading: Reading) Expected {
    const open = reading.open_paren() orelse return .value;
    if (open == reading.start) return .value;
    const tree = reading.parser.tree();
    if (tree.token_tags[open - 1] != .builtin) return .value;
    return switch (unit_references.builtin_argument_form(tree.token_text(open - 1))) {
        .history => .{ .names = .history },
        .folder => .{ .names = .folder },
        .value => .value,
        else => unreachable,
    };
}

/// A name is needed: one that the text declares, which nothing knows, or one it refers to.
fn needed_name(reading: Reading) Expected {
    const open = reading.open_paren();
    switch (reading.tag_back(1)) {
        .keyword_go => return .{ .names = .area },
        .keyword_with => return .{ .names = .side_cue },
        .keyword_on => return .{ .names = .event },
        .keyword_or => return .{ .names = .area },
        .colon => if (reading.first_tag() == .keyword_on) return .{ .names = .area },
        .comma => if (reading.first_tag() == .keyword_with) return .{ .names = .side_cue },
        .paren_left => if (reading.tag_back(2) == .colon) {
            const colon = reading.end - 2;
            const first = reading.path_start(colon) orelse return .{};
            return .{ .names = .tone, .path = .{ .first = first, .last = colon - 1 } };
        },
        else => return .{},
    }
    // Between the `( )` of a `go`, or of what declares its parameters.
    const paren = open orelse return .{};
    const first = reading.path_start(paren) orelse return .{};
    if (first == reading.start) return .{};
    if (reading.parser.buffers.token_tags[first - 1] != .keyword_go) return .{};
    return .{ .names = .setting, .path = .{ .first = first, .last = paren - 1 } };
}
