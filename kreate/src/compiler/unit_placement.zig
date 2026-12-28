//! The placement rules one file decides (M2.5, spec §13.2.4). Those that need a declaration
//! in another file (a function used as a row, a routine cycle, `go` settings, `with` naming
//! a side cue, an effect on a function or a history) are the linker's.

const std = @import("std");
const assert = std.debug.assert;
const ast = @import("ast.zig");
const parser = @import("parser.zig");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_references = @import("unit_references.zig");
const unit_declare = @import("unit_declare.zig");

const Node = ast.Node;
const Error = unit_module.Error;
const Context = unit_references.Context;
const none = ast.none;
const add = unit_references.add_diagnostic;

/// A diagnostic for each placement rule a node breaks. `slots` is the duplicate table
/// (unit_names.zig), which finds the folder's routines by name.
pub fn check(context: *const Context, slots: []const u32) Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    try check_story_tags(context);
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == unit_references.skipped) continue;
        const node = tree.node(index);
        try check_bark_row(context, index);
        switch (node.tag) {
            .option => {
                try check_option(context, index);
                try check_after_move(context, tree.list(node.data.rhs));
            },
            .cue => {
                try check_cue(context, index);
                try check_after_move(context, tree.list(node.data.lhs));
            },
            .routine => {
                try check_header_word(context, index);
                try check_after_move(context, tree.list(node.data.rhs));
            },
            .branch => try check_after_move(context, tree.list(node.data.rhs)),
            .refusal => try check_after_move(context, tree.list(node.data.lhs)),
            .effect_set, .effect_add, .effect_subtract => try check_effect(context, index),
            .call => try check_waiting_use(context, index, slots),
            .builtin_call => try check_reset(context, index),
            else => {},
        }
    }
}

/// Story tags and notes stand at the top of `story.krt` or a single-file story only. A file
/// in a subfolder is neither; whether a file at the root is a single-file story is the
/// linker's to say (spec §13.2.4.1).
fn check_story_tags(context: *const Context) Error!void {
    const tree = context.tree;
    const path = context.builder.strings.strings().get(context.builder.path);
    assert(path.len > 0);
    if (std.mem.indexOfScalar(u8, path, '/') == null) return;
    if (tree.node_data[0].lhs == none) return;
    for (tree.list(tree.node_data[0].lhs)) |item| {
        const tag = tree.node_tags[item];
        if (tag != .tag and tag != .note) break;
        const message = "story tags and notes stand at the top of 'story.krt' only";
        return add(context, tree.node_main_tokens[item], .placement, message);
    }
}

/// A `say` option without a title, a fallback with `wants`, and an `else:` refusal without
/// `wants` (spec §4.8.2, §4.8.6, §4.8.7).
fn check_option(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .option);
    const titled = tree.option_header(index).title != none;
    const say = tree.token_tags[node.main_token] == .keyword_say;
    if (say and !titled) {
        const message = "a 'say' option takes a title, '? …': the player's line";
        try add(context, node.main_token, .placement, message);
    }
    var wants: ?ast.NodeIndex = null;
    for (tree.list(node.data.rhs)) |item| {
        switch (tree.node_tags[item]) {
            .wants => if (wants == null) {
                wants = item;
                if (!say and !titled) {
                    const message = "a fallback has no 'wants': it is never offered";
                    try add(context, tree.node_main_tokens[item], .placement, message);
                }
            },
            .refusal => if (wants == null) {
                const message = "an 'else:' refusal follows a 'wants' line";
                try add(context, tree.node_main_tokens[item], .placement, message);
            },
            else => {},
        }
    }
}

/// A bark cue holds only text, spoken lines, tags, notes, `if` and `also` rows and
/// variation rows: no effect, use, move, option, `with`, `ask` or built-in row (spec
/// §8.8.2), in its own rows or in its branches'.
fn check_bark_row(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const what: []const u8 = switch (tree.node_tags[index]) {
        .effect_set, .effect_add, .effect_subtract => "an effect",
        .call => "a use",
        .go => "a 'go'",
        .finish => "a 'finish'",
        .option => "an option",
        .join => "a 'with'",
        .ask => "an 'ask'",
        .builtin_call => "a built-in row",
        else => return,
    };
    const parent = context.node_parents[index];
    if (parent == none) return;
    const parent_tag = tree.node_tags[parent];
    if (parent_tag != .cue and parent_tag != .branch) return;
    if (parent_tag == .branch and tree.node_data[parent].lhs == index) return;
    const cue = context.node_blocks[index];
    if (cue == none or tree.node_tags[cue] != .cue) return;
    const area = context.node_blocks[cue];
    if (area == none or tree.node_tags[area] != .area) return;
    if (tree.token_tags[tree.node_main_tokens[area] + 2] != .keyword_bark) return;
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A few words fit.
    writer.print("a bark cue only speaks: {s} doesn't stand in it", .{what}) catch unreachable;
    // An effect or a use at its path, where its row starts.
    const start = switch (tree.node_tags[index]) {
        .effect_set, .effect_add, .effect_subtract, .call => tree.node_data[index].lhs,
        else => index,
    };
    try add(context, tree.node_main_tokens[start], .placement, writer.buffered());
}

/// A character's cues are side cues (spec §4.7.4).
fn check_cue(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .cue);
    const block = context.node_blocks[index];
    if (block == none or tree.node_tags[block] != .character) return;
    if (node.data.rhs != none and tree.token_tags[node.data.rhs] == .keyword_side) return;
    const message = "a character's cues are side cues: write 'cue NAME side'";
    try add(context, node.main_token, .placement, message);
}

/// The one header word is `@wait` (spec §4.5.7). Only an extern routine has one, which the
/// parser checks (`header_word_not_extern`).
fn check_header_word(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .routine);
    const word = tree.routine_header(index).word;
    if (word == none) return;
    assert(node.main_token > 0 and tree.token_tags[node.main_token - 1] == .keyword_extern);
    if (!std.mem.eql(u8, tree.token_text(word), "@wait")) {
        const message = "a routine's one header word is '@wait'";
        try add(context, word, .placement, message);
    }
}

/// The first row after a move in one body: it never runs (spec §5.5.3). Options, joins,
/// `needs`, `wants`, a refusal and notes are no rows.
fn check_after_move(context: *const Context, items: []const ast.NodeIndex) Error!void {
    const tree = context.tree;
    var moved = false;
    for (items) |item| {
        const tag = tree.node_tags[item];
        switch (tag) {
            .option, .join, .needs, .wants, .refusal, .note => continue,
            else => {},
        }
        if (moved) {
            const message = "this row comes after a move, so it never runs";
            return add(context, first_token(tree, item), .placement, message);
        }
        moved = tag == .go or tag == .finish;
    }
}

/// A row's first token: a row that starts with a path has its operator or `(` as its main
/// token.
fn first_token(tree: *const ast.Ast, start: ast.NodeIndex) ast.TokenIndex {
    var index = start;
    // A path row is at most one step from its path.
    for (0..2) |_| {
        switch (tree.node_tags[index]) {
            .effect_set, .effect_add, .effect_subtract, .call, .spoken => {
                index = tree.node_data[index].lhs;
            },
            else => break,
        }
    }
    return tree.node_main_tokens[index];
}

/// An effect on a parameter of its routine (spec §4.5.4, §5.3.3). One on a function or a
/// history needs its declaration and is the linker's.
fn check_effect(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const target = tree.node(tree.node_data[index].lhs);
    assert(target.tag == .path);
    if (target.data.lhs != target.main_token) return;
    const scope = unit_references.lookup_scope(context, context.node_blocks[index]);
    if (scope.is_none()) return;
    const builder = context.builder;
    const declarations = builder.buffers.declarations[0..builder.declarations_count];
    if (declarations[scope.to_int()].kind_of() != .routine) return;
    const text = unit_declare.name_of(tree.token_text(target.main_token), context.name_buffer);
    const name = builder.strings.find(text) orelse return;
    // A routine's parameters follow it.
    for (declarations[scope.to_int() + 1 ..]) |declaration| {
        if (declaration.kind_of() != .parameter or declaration.scope != scope) break;
        if (declaration.name != name) continue;
        var buffer: [unit_module.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        unit_names.write_quoted(&writer, "", text) catch unreachable;
        writer.writeAll(" is a parameter: an effect sets a variable") catch unreachable;
        return add(context, target.main_token, .placement, writer.buffered());
    }
}

/// A use of a waiting extern routine of this file's folder, in a routine or in a branch of
/// a row group (spec §4.5.7.2). A routine declared in another file is the linker's.
fn check_waiting_use(context: *const Context, index: ast.NodeIndex, slots: []const u32) Error!void {
    const tree = context.tree;
    const parent = context.node_parents[index];
    const parent_tag = tree.node_tags[parent];
    if (!unit_references.is_row(context, index)) return;
    const in_routine = unit_references.in_block(context, index, .routine);
    if (parent_tag != .branch and !in_routine) return;
    const callee = tree.node(tree.node_data[index].lhs);
    if (callee.data.lhs != callee.main_token) return;
    const text = unit_declare.name_of(tree.token_text(callee.main_token), context.name_buffer);
    const builder = context.builder;
    const name = builder.strings.find(text) orelse return;
    const found = unit_names.find_in_folder(builder, slots, name) orelse return;
    const routine = context.declaration_nodes[found.to_int()];
    if (tree.node_tags[routine] != .routine) return;
    const word = tree.routine_header(routine).word;
    if (word == none or !std.mem.eql(u8, tree.token_text(word), "@wait")) return;
    const message = "a waiting use stands in a cue or an option, not in a routine or a branch";
    try add(context, callee.main_token, .placement, message);
}

/// A `@reset` in a routine, or of a folder it is written in (spec §8.12, §13.2.4.12): a
/// path that is the start of the unit's folders, or one name of them. Naming the root, or
/// something other than a folder, is the linker's.
fn check_reset(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    if (!std.mem.eql(u8, tree.token_text(node.main_token), "@reset")) return;
    if (unit_references.in_block(context, index, .routine)) {
        const message = "'@reset' stands in a cue or an option, not in a routine";
        try add(context, node.main_token, .placement, message);
    }
    const path = context.builder.strings.strings().get(context.builder.path);
    const folders = std.fs.path.dirnamePosix(path) orelse return;
    for (tree.list(node.data.lhs)) |argument| {
        const argument_node = tree.node(argument);
        if (argument_node.tag != .path) continue;
        if (!names_own_folder(context, argument_node, folders)) continue;
        const message = "'@reset' can't name a folder it is written in";
        try add(context, argument_node.main_token, .placement, message);
    }
}

fn names_own_folder(context: *const Context, path: Node, folders: []const u8) bool {
    const tree = context.tree;
    assert(path.tag == .path and folders.len > 0);
    var parts = std.mem.splitScalar(u8, folders, '/');
    var token = path.main_token;
    const single = path.data.lhs == path.main_token;
    // Folders nest at most `limits.folder_depth_max` deep, and paths are as long.
    while (parts.next()) |folder| {
        const text = unit_declare.name_of(tree.token_text(token), context.name_buffer);
        if (single and std.mem.eql(u8, text, folder)) return true;
        if (!single and !std.mem.eql(u8, text, folder)) return false;
        if (!single and token == path.data.lhs) return true;
        if (!single) token += 1;
    }
    return false;
}

comptime {
    assert(parser.nesting_max > 0);
}
