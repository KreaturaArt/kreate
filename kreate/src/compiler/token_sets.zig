//! The tokens that may start each part of a file (spec §14, §15): the sets by which the
//! parser decides on one token, recovers after a syntax error, and ends a block that lacks its
//! `end`. `kreate lsp` completes keywords from the same sets, so it offers what parses.
//!
//! What must hold between them is checked when they are compiled, after zirp's `TagSet`:
//! a line never starts with what closes its block unended, and recovery stops at every line a
//! block may hold.

const std = @import("std");
const assert = std.debug.assert;
const tokenizer = @import("tokenizer.zig");
const parser_module = @import("parser.zig");
const parser_expressions = @import("parser_expressions.zig");
const Tag = tokenizer.Tag;
const TagSet = tokenizer.TagSet;
const BlockKind = parser_module.BlockKind;
const binary_tokens = parser_expressions.binary_tokens;

const kind_count = @typeInfo(BlockKind).@"enum".field_names.len;

/// A row of a body (§5.9); `ask` opens a block instead.
pub const row_start: TagSet = .initMany(&.{
    .prose,      .tag,            .note,       .identifier, .builtin,
    .keyword_go, .keyword_finish, .keyword_if,
});

/// A branch's one-line row (§5.8): no group in a group, and a note belongs to a text line.
pub const branch_row_start: TagSet = row_start.differenceWith(.initMany(&.{ .note, .keyword_if }));

/// What continues a branch or a group, never a line of its own among rows (§5.8).
pub const continuation: TagSet = .initMany(&.{ .keyword_else, .keyword_also });

/// After an IDENT, what continues a path row, so the IDENT isn't an option's name (§15).
pub const path_row_continues: TagSet = .initMany(&.{
    .equal, .plus, .minus, .paren_left, .colon, .dot_name,
});

/// After an option's IDENT, or without one: its word and its title.
const option_header_continues: TagSet = .initMany(&.{
    .keyword_once, .keyword_again, .prompt,
});

/// The operands of an expression and its prefix operators (§6.1).
pub const operand_start: TagSet = .initMany(&.{
    .keyword_not, .minus,      .integer, .float,      .string,
    .dot_name,    .identifier, .builtin, .paren_left, .bracket_left,
});

/// A declaration at the file's level (§15).
pub const declaration_start: TagSet = .initMany(&.{
    .keyword_var,     .keyword_enum, .keyword_function,  .keyword_extern,
    .keyword_routine, .keyword_area, .keyword_character, .keyword_actor,
    .keyword_on,
});

/// The lines of a block of this kind, `end` among them, but for an option, which has none.
pub fn line_start_of(kind: BlockKind) TagSet {
    const starts = line_starts[@backingInt(kind)];
    assert(!starts.contains(.end_of_file) and !starts.contains(.invalid));
    return starts;
}

const line_starts: [kind_count]TagSet = by_kind(line_start);

fn line_start(kind: BlockKind) TagSet {
    return switch (kind) {
        .area => .initMany(&.{ .keyword_var, .keyword_cue, .keyword_end }),
        .character => .initMany(&.{
            .keyword_actor, .keyword_var, .keyword_on, .keyword_cue, .keyword_end,
        }),
        .routine => row_start.unionWith(.initOne(.keyword_end)),
        .function_table => .initMany(&.{ .keyword_if, .keyword_else, .keyword_end }),
        .cue => row_start.unionWith(.initMany(&.{
            .keyword_ask, .keyword_needs, .keyword_do, .keyword_say, .keyword_with, .keyword_end,
        })),
        .option => row_start.unionWith(.initMany(&.{
            .keyword_ask, .keyword_needs, .keyword_wants, .keyword_else,
        })),
        .ask => .initMany(&.{ .keyword_do, .keyword_say, .keyword_end }),
    };
}

/// What can't stand in a block of this kind but opens what follows it, so the block lacks its
/// `end` (or, for a routine still in its header, has no body). An option ends at anything.
pub fn unended_closers_of(kind: BlockKind) TagSet {
    assert(kind != .option);
    return unended_closers[@backingInt(kind)];
}

const unended_closers: [kind_count]TagSet = by_kind(unended_closer);

fn unended_closer(kind: BlockKind) TagSet {
    const declaration: TagSet = .initMany(&.{
        .keyword_area,   .keyword_character, .keyword_routine, .keyword_function,
        .keyword_extern, .keyword_enum,      .end_of_file,
    });
    const actor_or_answer: TagSet = .initMany(&.{ .keyword_actor, .keyword_on });
    return switch (kind) {
        .character => declaration,
        .area => declaration.unionWith(actor_or_answer),
        .cue, .ask => declaration.unionWith(actor_or_answer).unionWith(.initOne(.keyword_cue)),
        .routine, .function_table => declaration.unionWith(actor_or_answer)
            .unionWith(.initOne(.keyword_var)),
        .option => .empty,
    };
}

/// Where recovery goes on in a block of this kind, or outside every block: at the first token
/// of a line that may stand there. A declaration always starts one, since it ends an unclosed
/// block (§15).
pub fn resume_of(kind: ?BlockKind) TagSet {
    const block = kind orelse return declaration_start;
    const resumed = resumes[@backingInt(block)];
    assert(resumed.contains(.keyword_end));
    return resumed;
}

const resumes: [kind_count]TagSet = by_kind(resume_at);

fn resume_at(kind: BlockKind) TagSet {
    const always = declaration_start.unionWith(.initOne(.keyword_end));
    return always.unionWith(switch (kind) {
        .area, .character => .initOne(.keyword_cue),
        .function_table => .initMany(&.{ .keyword_if, .keyword_else }),
        .cue, .option, .ask, .routine => row_start.unionWith(.initMany(&.{
            .keyword_ask, .keyword_needs, .keyword_wants, .keyword_do,
            .keyword_say, .keyword_with,  .keyword_cue,
        })),
    });
}

fn by_kind(comptime set_of: fn (BlockKind) TagSet) [kind_count]TagSet {
    var sets: [kind_count]TagSet = undefined;
    for (@typeInfo(BlockKind).@"enum".field_names) |name| {
        const kind = @field(BlockKind, name);
        sets[@backingInt(kind)] = set_of(kind);
    }
    return sets;
}

/// Whether no token is in both.
fn disjoint(first: TagSet, second: TagSet) bool {
    return first.intersectWith(second).eql(.empty);
}

comptime {
    @setEvalBranchQuota(20_000);
    for (@typeInfo(BlockKind).@"enum".field_names) |name| {
        const kind = @field(BlockKind, name);
        const lines = line_starts[@backingInt(kind)];
        const closers = unended_closers[@backingInt(kind)];
        const resumed = resumes[@backingInt(kind)];
        // Newlines are no tokens, so a line must not go on the expression before it.
        const starts = lines.unionWith(closers);
        if (!disjoint(starts, binary_tokens)) @compileError("a line like an operator: " ++ name);
        if (!disjoint(lines, closers)) @compileError("a line that closes its block: " ++ name);
        // Every block but an option has an `end`, which recovery always stops at.
        if (lines.contains(.keyword_end) != (kind != .option)) @compileError("end: " ++ name);
        if (!resumed.contains(.keyword_end)) @compileError("recovery passes an end: " ++ name);
        // An `else` after a broken row may go on what broke, so recovery passes it, and one bad
        // line stays one error. In a table every `else` is an arm.
        const passed: TagSet = if (kind == .function_table) .empty else continuation;
        if (!lines.differenceWith(passed).subsetOf(resumed)) {
            @compileError("recovery passes a line of its block: " ++ name);
        }
        // What closes the block starts a line of what follows it, or is the file's end.
        const outer = declaration_start.unionWith(.initMany(&.{ .keyword_cue, .end_of_file }));
        if (!closers.subsetOf(outer)) @compileError("closes at no declaration: " ++ name);
        if (!closers.differenceWith(.initOne(.end_of_file)).subsetOf(resumed)) {
            @compileError("recovery passes what closes its block: " ++ name);
        }
    }
    // Two tokens tell an option's name from the path of its first row (§15).
    const after_name = line_starts[@backingInt(BlockKind.option)]
        .unionWith(line_starts[@backingInt(BlockKind.cue)])
        .unionWith(option_header_continues);
    if (!disjoint(path_row_continues, after_name)) @compileError("an option's name is unclear");
    // A `-` is the one token that is both an operator and the start of an operand.
    const both = operand_start.intersectWith(binary_tokens);
    if (!both.eql(.initOne(.minus))) @compileError("an operand like an operator");
    if (!disjoint(continuation, row_start)) @compileError("a row that continues a branch");
    if (!disjoint(declaration_start, row_start)) @compileError("a row that is a declaration");
}
