//! Writes the messages (M2.8, spec §9.1): each PROSE, PROMPT and TAG token's text, as the
//! pieces line_text.scan finds in it, and its slots' code. A line is written at its own node
//! with the tags and notes after it, so its tags' messages follow its own; a TAG that follows
//! no line is written at its node. The pass runs in node order, children first, so every
//! message, and its code, is written before the rows that print it.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const ast = @import("ast.zig");
const line_text = @import("line_text.zig");
const tokenizer = @import("tokenizer.zig");
const unit_module = @import("unit.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_declare = @import("unit_declare.zig");
const unit_references = @import("unit_references.zig");
const unit_code = @import("unit_code.zig");
const unit_instructions = @import("unit_instructions.zig");

const Error = unit_module.Error;
const Context = unit_references.Context;
const unit_tables = unit_module.unit_tables;
const Range = unit_tables.Range;
const MessageKind = unit_tables.MessageKind;
const PieceKind = unit_tables.PieceKind;
const no_record = unit_tables.no_record;

/// The message of the line at `index`, a `prose` or a `prompt`, with its tags' messages after
/// it: each one's record is its node's.
pub fn add_line(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const tag = tree.node_tags[index];
    assert(tag == .prose or tag == .prompt);
    const parent = context.node_parents[index];
    assert(parent != ast.none);
    const items = following(tree, parent, index);
    assert(items.len > 0 and items[0] == index);
    // A line's tags and notes are the `tag` and `note` nodes right after it.
    var count: u32 = 1;
    while (count < items.len) : (count += 1) {
        const item_tag = tree.node_tags[items[count]];
        if (item_tag != .tag and item_tag != .note) break;
    }
    const after = items[1..count];
    var tags: u32 = 0;
    for (after) |item| tags += @intFromBool(tree.node_tags[item] == .tag);
    const notes = try add_notes(context, after);
    var speaker: unit_module.ReferenceIndex = .none;
    var tone = unit_module.empty_string;
    if (tree.node_tags[parent] == .spoken) {
        speaker = context.node_references[tree.node_data[parent].lhs];
        tone = try tone_of(context, parent);
    }
    const message = context.builder.records_count(.messages);
    const added = try add_message(context, index, .{
        .kind = if (tag == .prose) .text else .title,
        .speaker = speaker,
        .tone = tone,
        .tags = if (tags == 0) .empty else .{ .start = message + 1, .count = tags },
        .notes = notes,
    });
    assert(added == message);
    context.node_records[index] = message;
    for (after) |item| {
        if (tree.node_tags[item] != .tag) continue;
        context.node_records[item] = try add_message(context, item, .{ .kind = .tag });
    }
    assert(context.builder.records_count(.messages) == message + 1 + tags);
}

/// The list that holds the line at `index`, from the line on: a text run's, a spoken line's,
/// a character's or an option's title.
pub fn following(
    tree: *const ast.Ast,
    parent: ast.NodeIndex,
    index: ast.NodeIndex,
) []const ast.NodeIndex {
    const node = tree.node(parent);
    const list = switch (node.tag) {
        .text_run, .character => node.data.lhs,
        .spoken => node.data.rhs,
        .option => tree.option_header(parent).title,
        else => unreachable,
    };
    const items = tree.list(list);
    for (items, 0..) |item, position| {
        if (item == index) return items[position..];
    }
    unreachable;
}

/// A spoken line's tone: the name in parentheses after its `:`, or the empty string.
fn tone_of(context: *const Context, spoken: ast.NodeIndex) Error!unit_module.StringId {
    const tree = context.tree;
    const colon = tree.node_main_tokens[spoken];
    assert(tree.token_tags[colon] == .colon);
    if (tree.token_tags[colon + 1] != .paren_left) return unit_module.empty_string;
    const name = unit_declare.name_of(tree.token_text(colon + 2), context.name_buffer);
    return context.builder.strings.intern(name);
}

/// The text of each `note` among `items`, after its `///`.
fn add_notes(context: *const Context, items: []const ast.NodeIndex) Error!Range {
    const tree = context.tree;
    const start = context.builder.records_count(.notes);
    for (items) |item| {
        if (tree.node_tags[item] != .note) continue;
        const text = tree.token_text(tree.node_main_tokens[item]);
        assert(std.mem.startsWith(u8, text, "///"));
        const trimmed = std.mem.trim(u8, text[3..], " ");
        _ = try context.builder.add_record(.notes, try context.builder.strings.intern(trimmed));
    }
    const count = context.builder.records_count(.notes) - start;
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

pub const Line = struct {
    kind: MessageKind,
    speaker: unit_module.ReferenceIndex = .none,
    tone: unit_module.StringId = unit_module.empty_string,
    tags: Range = .empty,
    notes: Range = .empty,
};

/// The message of the line token of the `prose`, `prompt` or `tag` node at `index`. A token
/// with an error in its text has no pieces: the parser reported it.
pub fn add_message(context: *const Context, index: ast.NodeIndex, line: Line) Error!u32 {
    const tree = context.tree;
    const token = tree.node_main_tokens[index];
    const start = tree.token_starts[token];
    const end = tokenizer.token_end(tree.source, start, tree.token_tags[token]);
    const kind: line_text.Kind = switch (line.kind) {
        .text => .prose,
        .title => tree.title_kind(token),
        .tag => .tag,
    };
    const result = line_text.scan(tree.source, start, end, kind, context.line_pieces);
    const pieces_start = context.builder.records_count(.message_pieces);
    if (result.@"error" == null) try add_pieces(context, index, result.pieces);
    const pieces_count = context.builder.records_count(.message_pieces) - pieces_start;
    return context.builder.add_record(.messages, .{
        .kind = @backingInt(line.kind),
        .position = try unit_references.add_position(context, start),
        .speaker = line.speaker,
        .tone = line.tone,
        .pieces = if (pieces_count == 0) .empty else .{
            .start = pieces_start,
            .count = pieces_count,
        },
        .tags = line.tags,
        .notes = line.notes,
        .owner = owner_of(context, index),
    });
}

/// Each piece, with the code of each inline head: the line node's heads, in the order of
/// their pieces. The parser reads heads up to the first with a syntax error, a `broken` node
/// (`push_heads`), so the pieces of those after it are broken too.
fn add_pieces(
    context: *const Context,
    index: ast.NodeIndex,
    pieces: []const line_text.Piece,
) Error!void {
    const tree = context.tree;
    const heads = tree.list(tree.node_data[index].lhs);
    const stopped = heads.len > 0 and tree.node_tags[heads[heads.len - 1]] == .broken;
    var head: u32 = 0;
    // Whether each open piece is a form, whose text choices are trimmed (spec §6.2.2).
    var forms: [line_text.inline_depth_max]bool = undefined;
    var depth: u32 = 0;
    for (pieces, 0..) |piece, position| {
        var record: unit_tables.MessagePiece = .{
            .kind = undefined,
            .text = unit_module.empty_string,
            .code = .empty,
            .builtin = 0,
        };
        const kind: PieceKind = switch (piece.tag) {
            .text => kind: {
                const choice = depth > 0 and forms[depth - 1];
                const decoded = line_text.decode_text(tree.source, piece, context.name_buffer);
                const text = if (choice) trim_choice(pieces, position, decoded) else decoded;
                if (text.len == 0) continue;
                record.text = try context.builder.strings.intern(text);
                break :kind .text;
            },
            .expression_head, .form_head => kind: {
                assert(depth < forms.len);
                forms[depth] = piece.tag == .form_head;
                depth += 1;
                if (head == heads.len) {
                    assert(stopped);
                    break :kind .broken;
                }
                head += 1;
                const kind = try lower_head(context, heads[head - 1], &record);
                if (kind == .form_builtin) {
                    try add_site(context, index, pieces, position, &record);
                }
                break :kind kind;
            },
            .choice_separator => .separator,
            .close => close: {
                assert(depth > 0);
                depth -= 1;
                break :close .close;
            },
            .glue => .glue,
        };
        record.kind = @backingInt(kind);
        _ = try context.builder.add_record(.message_pieces, record);
    }
    assert(head == heads.len and depth == 0);
}

/// An inline variation's site (spec §6.2) in line `line`, with as many choices as its form
/// has.
fn add_site(
    context: *const Context,
    line: ast.NodeIndex,
    pieces: []const line_text.Piece,
    position: usize,
    record: *unit_tables.MessagePiece,
) Error!void {
    const call: unit_instructions.BuiltinCall = @bitCast(record.builtin);
    if (unit_builtins.builtins[call.builtin].class != .variation) return;
    assert(pieces[position].tag == .form_head);
    var choices: u32 = 1;
    var depth: u32 = 0;
    for (pieces[position + 1 ..]) |piece| {
        switch (piece.tag) {
            .expression_head, .form_head => depth += 1,
            .choice_separator => choices += @intFromBool(depth == 0),
            .close => if (depth == 0) break else {
                depth -= 1;
            },
            .text, .glue => {},
        }
    }
    // More is a diagnostic already (unit_limits.zig).
    const site: unit_tables.VariationSite = .{
        .builtin = call.builtin,
        .choices = @min(choices, limits.choices_per_site_max),
        .holder = holder_of(context, line),
    };
    record.site = try context.builder.add_record(.variation_sites, site);
}

/// The declaration that holds a variation site at `node` (spec §8.11): the innermost
/// variable, function, routine, character, cue or named option around it, or `none`.
pub fn holder_of(context: *const Context, node: ast.NodeIndex) unit_module.DeclarationIndex {
    const tree = context.tree;
    var current = node;
    for (0..tree.node_tags.len + 1) |_| {
        if (current == ast.none or current == 0) return .none;
        switch (tree.node_tags[current]) {
            .@"var", .function, .function_table, .routine, .character, .cue, .option => {
                const declaration = context.node_declarations[current];
                if (!declaration.is_none()) return declaration;
            },
            else => {},
        }
        current = context.node_parents[current];
    }
    unreachable;
}

/// The declaration whose line `node` is (spec §10.2.2, §10.2.4): the innermost cue, named
/// option, character, function or routine around it, or `none` for a tag of the story. An
/// unnamed option's lines are its cue's, also when a named option holds its `ask`.
fn owner_of(context: *const Context, node: ast.NodeIndex) unit_module.DeclarationIndex {
    const tree = context.tree;
    var in_unnamed_option = false;
    var current = node;
    for (0..tree.node_tags.len + 1) |_| {
        if (current == ast.none or current == 0) return .none;
        const declaration = context.node_declarations[current];
        switch (tree.node_tags[current]) {
            .option => {
                if (declaration.is_none()) in_unnamed_option = true;
                if (!in_unnamed_option) return declaration;
            },
            .function, .function_table, .routine, .character, .cue => return declaration,
            else => {},
        }
        current = context.node_parents[current];
    }
    unreachable;
}

/// A text piece of a choice, trimmed where the choice starts or ends: after its form's head
/// or a `/`, before a `/` or the form's `}`.
fn trim_choice(pieces: []const line_text.Piece, position: usize, text: []const u8) []const u8 {
    assert(position < pieces.len and pieces[position].tag == .text);
    var trimmed = text;
    const before = if (position == 0) null else pieces[position - 1].tag;
    if (before == .form_head or before == .choice_separator) {
        trimmed = std.mem.trimStart(u8, trimmed, " ");
    }
    const after = if (position + 1 == pieces.len) null else pieces[position + 1].tag;
    if (after == .choice_separator or after == .close) {
        trimmed = std.mem.trimEnd(u8, trimmed, " ");
    }
    return trimmed;
}

/// An inline head's code into `record`, and what kind of piece it makes.
fn lower_head(
    context: *const Context,
    head: ast.NodeIndex,
    record: *unit_tables.MessagePiece,
) Error!PieceKind {
    const tree = context.tree;
    if (context.node_blocks[head] == unit_references.skipped) return .broken;
    const node = tree.node(head);
    switch (node.tag) {
        .broken => return .broken,
        .form_if => {
            record.code = try unit_code.lower_expression(context, node.data.lhs);
            return .form_if;
        },
        .form_builtin => {
            // An unknown built-in is a diagnostic already (unit_builtins.zig).
            const id = unit_builtins.ids.get(tree.token_text(node.main_token)) orelse {
                return .broken;
            };
            const arguments = if (node.data.lhs == ast.none) &.{} else tree.list(node.data.lhs);
            const start = context.builder.records_count(.code_opcodes);
            for (arguments) |argument| _ = try unit_code.lower_expression(context, argument);
            record.code = unit_code.range_since(context, start);
            const call: unit_instructions.BuiltinCall = .{
                .builtin = id,
                .arguments = @intCast(arguments.len),
            };
            record.builtin = @bitCast(call);
            return .form_builtin;
        },
        else => {
            record.code = try unit_code.lower_expression(context, head);
            return .value;
        },
    }
}

/// The message of the text line of a function's value or an arm's: its record.
pub fn text_value(context: *const Context, text_run: ast.NodeIndex) u32 {
    const tree = context.tree;
    assert(tree.node_tags[text_run] == .text_run);
    const items = tree.list(tree.node_data[text_run].lhs);
    for (items) |item| {
        if (tree.node_tags[item] == .prose) return context.node_records[item];
    }
    return no_record;
}
