//! The limits of spec §13.1 one file can exceed (M2.5): each is reported once, at the first
//! item past it. The tokenizer and the parser check those of tokens, inline nesting, `also:`
//! rows and `ask` nesting, and unit_names.zig the items per enum; the rest need the story.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const ast = @import("ast.zig");
const line_text = @import("line_text.zig");
const tokenizer = @import("tokenizer.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_module = @import("unit.zig");
const unit_references = @import("unit_references.zig");

const Node = ast.Node;
const Error = unit_module.Error;
const Context = unit_references.Context;
const none = ast.none;
const add = unit_references.add_diagnostic;
const add_at = unit_references.add_diagnostic_at;

const cues_message = "an area holds at most 256 cues";
const cue_options_message = "a cue holds at most 16 options";
const ask_options_message = "an 'ask' holds at most 16 options";
const areas_message = "an 'on' line names at most 16 areas";
const choices_message = "a variation holds at most 16 choices";
const text_message = "a text holds at most 1024 bytes";
const folders_message = "'@reset' names at most 16 folders";

/// A diagnostic for each list, line or text past its limit. `pieces` is the parse's buffer
/// of line_text pieces, free once the tree is built.
pub fn check(context: *const Context, pieces: []line_text.Piece) Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    assert(pieces.len >= limits.line_token_bytes_max);
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == unit_references.skipped) continue;
        const node = tree.node(index);
        const lhs = node.data.lhs;
        const rhs = node.data.rhs;
        switch (node.tag) {
            .area => {
                const cues_max = limits.cues_per_area_max;
                try check_count(context, tree.list(lhs), .cue, cues_max, cues_message);
            },
            .cue => {
                try check_body(context, tree.list(lhs), cue_options_message);
                try check_joins(context, tree.list(lhs));
            },
            .option => {
                try check_body(context, tree.list(rhs), null);
                const title = tree.option_header(index).title;
                if (title != none) try check_tags(context, tree.list(title));
            },
            .ask => {
                const options_max = limits.options_per_body_max;
                const items = tree.list(lhs);
                try check_count(context, items, .option, options_max, ask_options_message);
            },
            .routine => try check_body(context, tree.list(rhs), null),
            .text_run, .character => try check_tags(context, tree.list(lhs)),
            .prose => try check_inline_choices(context, node.main_token, .prose, pieces),
            // A `do` title scans as a `say` one: only glue tells them apart, and the parser
            // reported that.
            .prompt => try check_inline_choices(context, node.main_token, .say_prompt, pieces),
            .tag => try check_inline_choices(context, node.main_token, .tag, pieces),
            .spoken => try check_tags(context, tree.list(rhs)),
            .answer => {
                const areas_max = limits.areas_per_on_line_max;
                try check_length(context, tree.list(rhs), areas_max, areas_message);
            },
            .variation => {
                // A choice past the first is an `else:` branch: at its `else`.
                const choices = tree.list(lhs);
                if (choices.len > limits.choices_per_site_max) {
                    const colon = tree.node_main_tokens[choices[limits.choices_per_site_max]];
                    assert(tree.token_tags[colon - 1] == .keyword_else);
                    try add(context, colon - 1, .limit, choices_message);
                }
            },
            .builtin_call => if (std.mem.eql(u8, tree.token_text(node.main_token), "@reset")) {
                const folders_max = limits.folders_per_reset_max;
                try check_length(context, tree.list(lhs), folders_max, folders_message);
            },
            .string => {
                const length = text_length(tree.token_text(node.main_token));
                if (length > limits.text_value_bytes_max) {
                    try add(context, node.main_token, .limit, text_message);
                }
            },
            // A prop's handle follows its name; a character's actor's, its keyword.
            .prop => try check_handle(context, node.main_token + 2),
            .actor => try check_handle(context, node.main_token + 1),
            else => {},
        }
    }
}

/// A list longer than `length_max`: at its first item past it.
fn check_length(
    context: *const Context,
    items: []const ast.NodeIndex,
    length_max: u32,
    message: []const u8,
) Error!void {
    assert(length_max > 0);
    if (items.len <= length_max) return;
    try add(context, context.tree.node_main_tokens[items[length_max]], .limit, message);
}

/// The `count_max + 1`th node of `tag` in `items`, if there is one.
fn check_count(
    context: *const Context,
    items: []const ast.NodeIndex,
    tag: Node.Tag,
    count_max: u32,
    message: []const u8,
) Error!void {
    const tree = context.tree;
    assert(count_max > 0);
    var count: u32 = 0;
    for (items) |item| {
        if (tree.node_tags[item] != tag) continue;
        count += 1;
        if (count > count_max) return add(context, tree.node_main_tokens[item], .limit, message);
    }
}

/// A cue's, option's or routine's rows, `needs` and `wants` lines and, for a cue, options.
fn check_body(
    context: *const Context,
    items: []const ast.NodeIndex,
    options_message: ?[]const u8,
) Error!void {
    const tree = context.tree;
    assert(limits.rows_per_body_max > 0);
    if (options_message) |message| {
        try check_count(context, items, .option, limits.options_per_body_max, message);
    }
    var conditions: u32 = 0;
    var rows: u32 = 0;
    for (items) |item| {
        const token = tree.node_main_tokens[item];
        switch (tree.node_tags[item]) {
            .needs, .wants => {
                conditions += 1;
                if (conditions == limits.conditions_per_body_max + 1) {
                    const message = "a cue or an option holds at most 16 'needs' and " ++
                        "'wants' lines";
                    try add(context, token, .limit, message);
                }
            },
            // A line a syntax error broke is that error's, not a row.
            .option, .join, .refusal, .note, .broken => {},
            else => {
                rows += 1;
                if (rows == limits.rows_per_body_max + 1) {
                    const message = "a cue, an option or a routine holds at most 256 rows";
                    try add(context, token, .limit, message);
                }
            },
        }
    }
}

/// The side cues a cue's `with` lines join, together.
fn check_joins(context: *const Context, items: []const ast.NodeIndex) Error!void {
    const tree = context.tree;
    assert(limits.side_cues_per_cue_max > 0);
    var joined: u32 = 0;
    for (items) |item| {
        if (tree.node_tags[item] != .join) continue;
        for (tree.list(tree.node_data[item].lhs)) |path| {
            joined += 1;
            if (joined == limits.side_cues_per_cue_max + 1) {
                const message = "a cue joins at most 16 side cues";
                return add(context, tree.node_main_tokens[path], .limit, message);
            }
        }
    }
}

/// The choices of each inline variation in a line token, `{@shuffle: a / b}`: the
/// variation rows' choices are `branch` nodes, these only line_text pieces.
fn check_inline_choices(
    context: *const Context,
    token: ast.TokenIndex,
    kind: line_text.Kind,
    pieces: []line_text.Piece,
) Error!void {
    const tree = context.tree;
    const start = tree.token_starts[token];
    const end = tokenizer.token_end(tree.source, start, tree.token_tags[token]);
    const result = line_text.scan(tree.source, start, end, kind, pieces);
    // A token with an error in its text is the parser's.
    if (result.@"error" != null) return;
    // Each open form's choices so far, or 0 for one that isn't a variation.
    var choices: [line_text.inline_depth_max]u32 = undefined;
    var depth: u32 = 0;
    for (result.pieces) |piece| {
        switch (piece.tag) {
            .expression_head, .form_head => {
                assert(depth < choices.len);
                const head = std.mem.trim(u8, tree.source[piece.start..piece.end], " ");
                const class = unit_builtins.classes.get(head);
                const variation = piece.tag == .form_head and class == .variation;
                choices[depth] = @intFromBool(variation);
                depth += 1;
            },
            .close => {
                assert(depth > 0);
                depth -= 1;
            },
            .choice_separator => {
                assert(depth > 0);
                if (choices[depth - 1] == 0) continue;
                choices[depth - 1] += 1;
                if (choices[depth - 1] == limits.choices_per_site_max + 1) {
                    try add_at(context, piece.start, .limit, choices_message);
                }
            },
            .text, .glue => {},
        }
    }
    assert(depth == 0);
}

/// The tags after each line in `items`: a PROSE's or PROMPT's, up to the next line.
fn check_tags(context: *const Context, items: []const ast.NodeIndex) Error!void {
    const tree = context.tree;
    assert(limits.tags_per_line_max > 0);
    var tags: u32 = 0;
    for (items) |item| {
        switch (tree.node_tags[item]) {
            .prose, .prompt => tags = 0,
            .tag => {
                tags += 1;
                if (tags == limits.tags_per_line_max + 1) {
                    const message = "a line holds at most 8 tags";
                    try add(context, tree.node_main_tokens[item], .limit, message);
                }
            },
            .note => {},
            // A character's list goes on with its actor, variables and answers.
            else => tags = 0,
        }
    }
}

/// A handle: 1 to `limits.handle_bytes_max` bytes of `[A-Za-z0-9_]`, the linker's to make
/// unique (spec §4.10.3).
fn check_handle(context: *const Context, token: ast.TokenIndex) Error!void {
    assert(token < context.tree.token_tags.len);
    if (context.tree.token_tags[token] != .string) return;
    const text = context.tree.token_text(token);
    assert(text.len >= 2);
    const bytes = text[1 .. text.len - 1];
    var valid = bytes.len >= 1 and bytes.len <= limits.handle_bytes_max;
    for (bytes) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') valid = false;
    }
    if (!valid) try add(context, token, .limit, "a handle is 1 to 64 bytes of [A-Za-z0-9_]");
}

/// The bytes of a STRING between its quotes, an escape counted as the byte it stands for.
fn text_length(text: []const u8) u32 {
    assert(text.len >= 2 and text[0] == '"' and text[text.len - 1] == '"');
    var length: u32 = 0;
    var escaped = false;
    for (text[1 .. text.len - 1]) |byte| {
        if (!escaped and byte == '\\') {
            escaped = true;
            continue;
        }
        escaped = false;
        length += 1;
    }
    assert(!escaped);
    return length;
}
