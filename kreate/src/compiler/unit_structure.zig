//! Fills the structure tables (unit_tables.zig) in one pass over the nodes in index order:
//! children come before their parents, so a record's parts are written before it, and the
//! parts of one owner are contiguous. A node a syntax error broke, or anything under one, has
//! no record.

const std = @import("std");
const assert = std.debug.assert;
const ast = @import("ast.zig");
const tokenizer = @import("tokenizer.zig");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_references = @import("unit_references.zig");
const unit_code = @import("unit_code.zig");
const unit_messages = @import("unit_messages.zig");
const unit_rows = @import("unit_rows.zig");

const Error = unit_module.Error;
const Context = unit_references.Context;
const PositionIndex = unit_module.PositionIndex;
const unit_tables = unit_module.unit_tables;
const Range = unit_tables.Range;
const no_record = unit_tables.no_record;

pub fn build(context: *const Context) Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    assert(context.builder.records_count(.variables) == 0);
    assert(context.node_records.len >= tree.node_tags.len);
    @memset(context.node_records[0..tree.node_tags.len], no_record);
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == unit_references.skipped) continue;
        switch (tree.node_tags[index]) {
            .@"var" => {
                const value = try unit_code.lower_expression(context, tree.node_data[index].lhs);
                context.node_records[index] = try context.builder.add_record(.variables, .{
                    .declaration = context.node_declarations[index],
                    .value = value,
                });
            },
            .ask => try add_ask(context, index),
            .area => try add_area(context, index),
            .character => try add_character(context, index),
            // A character's actor is written with it.
            .prop => context.node_records[index] = try add_actor(context, index, no_record),
            .answer => try add_answer(context, index),
            .prose, .prompt => try unit_messages.add_line(context, index),
            .tag => try add_tag(context, index),
            .@"enum" => try add_enum(context, index),
            .function, .function_table => try add_function(context, index),
            .routine => try add_routine(context, index),
            else => {},
        }
    }
    try add_story_notes(context);
}

/// The notes among the tags at the top of the file: the story's (spec §5.1.4). Whether the
/// file may hold them is unit_placement.zig's to say, and the import's.
fn add_story_notes(context: *const Context) Error!void {
    const tree = context.tree;
    assert(context.builder.records_count(.story_notes) == 0);
    if (tree.node_data[0].lhs == ast.none) return;
    for (tree.list(tree.node_data[0].lhs)) |item| {
        const tag = tree.node_tags[item];
        if (tag != .tag and tag != .note) break;
        if (tag == .tag) continue;
        const token = tree.node_main_tokens[item];
        const text = tree.token_text(token);
        assert(std.mem.startsWith(u8, text, "///"));
        const trimmed = std.mem.trim(u8, text[3..], " ");
        _ = try context.builder.add_record(.story_notes, .{
            .position = try token_position(context, token),
            .text = try context.builder.strings.intern(trimmed),
        });
    }
}

/// A tag that follows no line, whose message is its node's record: a tag of the file's own
/// is a story tag too, and one elsewhere is a row's. A line's tags are written with it.
fn add_tag(context: *const Context, index: ast.NodeIndex) Error!void {
    if (context.node_records[index] != no_record) return;
    const message = try unit_messages.add_message(context, index, .{ .kind = .tag });
    context.node_records[index] = message;
    if (context.node_parents[index] != 0) return;
    const tree = context.tree;
    _ = try context.builder.add_record(.story_tags, .{
        .position = try token_position(context, tree.node_main_tokens[index]),
        .message = message,
    });
}

/// A function's or an arm's value: an expression, or a text line's message.
fn lower_value(context: *const Context, value: ast.NodeIndex) Error!unit_tables.CodeRange {
    if (value == ast.none) return .empty;
    if (context.tree.node_tags[value] != .text_run) {
        return unit_code.lower_expression(context, value);
    }
    const message = unit_messages.text_value(context, value);
    if (message == no_record) return .empty;
    const start = context.builder.records_count(.code_opcodes);
    _ = try unit_code.emit(context, .message, message);
    return unit_code.range_since(context, start);
}

/// Whether the declaration at `index` is written `extern`.
fn is_extern(tree: *const ast.Ast, index: ast.NodeIndex) bool {
    const keyword = tree.node_main_tokens[index];
    assert(keyword > 0 or tree.token_tags[keyword] != .keyword_extern);
    return keyword > 0 and tree.token_tags[keyword - 1] == .keyword_extern;
}

/// How many of `parameters`' declarations follow the declaration of the function or routine
/// at `index`: none when it has none itself.
fn parameters_count(
    context: *const Context,
    index: ast.NodeIndex,
    parameters: []const ast.NodeIndex,
) u32 {
    if (context.node_declarations[index].is_none()) return 0;
    var count: u32 = 0;
    for (parameters) |parameter| {
        assert(context.tree.node_tags[parameter] == .parameter);
        if (!context.node_declarations[parameter].is_none()) count += 1;
    }
    assert(count <= parameters.len);
    return count;
}

/// A function, and its table's arms, which follow the arms of the function before.
fn add_function(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    const builder = context.builder;
    const table = node.tag == .function_table;
    const parameters = if (node.data.lhs == ast.none) &.{} else tree.list(node.data.lhs);
    const start = builder.records_count(.arms);
    if (table) {
        for (tree.list(node.data.rhs)) |arm| {
            if (context.node_blocks[arm] == unit_references.skipped) continue;
            if (tree.node_tags[arm] != .table_arm) continue;
            const position = try line_position(context, tree.node_main_tokens[arm]);
            const condition = try unit_code.lower_expression(context, tree.node_data[arm].lhs);
            const value = try lower_value(context, tree.node_data[arm].rhs);
            _ = try builder.add_record(.arms, .{
                .position = position,
                .condition = condition,
                .value = value,
            });
        }
    }
    const value: unit_tables.CodeRange =
        if (table) .empty else try lower_value(context, node.data.rhs);
    _ = try builder.add_record(.functions, .{
        .declaration = context.node_declarations[index],
        .flags = .{
            .@"extern" = is_extern(tree, index),
            .table = table,
            .inputs = node.data.lhs != ast.none,
        },
        .parameters_count = parameters_count(context, index, parameters),
        .value = value,
        .arms = .{ .start = start, .count = builder.records_count(.arms) - start },
    });
}

fn add_routine(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const header = tree.routine_header(index);
    const parameters = if (header.parameters == ast.none) &.{} else tree.list(header.parameters);
    const external = is_extern(tree, index);
    var body = false;
    for (tree.list(tree.node_data[index].rhs)) |row| {
        if (tree.node_tags[row] != .note) body = true;
    }
    // A word on a routine that isn't extern is a syntax error, and only `@wait` is a word.
    const wait = external and header.word != ast.none and
        std.mem.eql(u8, tree.token_text(header.word), "@wait");
    const code = try unit_rows.lower_body(context, tree.list(tree.node_data[index].rhs));
    _ = try context.builder.add_record(.routines, .{
        .declaration = context.node_declarations[index],
        .flags = .{ .@"extern" = external, .wait = wait, .body = body },
        .parameters_count = parameters_count(context, index, parameters),
        .body = code,
    });
}

/// The records of the `tag` nodes among `items`, which must be contiguous.
fn records_of(context: *const Context, items: []const ast.NodeIndex, tag: ast.Node.Tag) Range {
    var range: Range = .empty;
    for (items) |item| {
        if (context.tree.node_tags[item] != tag) continue;
        const record = context.node_records[item];
        if (record == no_record) continue;
        if (range.count == 0) range.start = record;
        assert(record == range.start + range.count);
        range.count += 1;
    }
    if (range.count == 0) range.start = 0;
    return range;
}

/// The cues among `items`, of an area or a character: each cue's record is written here.
fn add_cues(context: *const Context, items: []const ast.NodeIndex) Error!Range {
    const builder = context.builder;
    const start = builder.records_count(.cues);
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        if (context.tree.node_tags[item] == .cue) try add_cue(context, item);
    }
    const count = builder.records_count(.cues) - start;
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

fn add_area(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .area);
    const items = tree.list(node.data.lhs);
    const named = tree.token_tags[node.main_token + 1] == .identifier;
    const bark = named and tree.token_tags[node.main_token + 2] == .keyword_bark;
    const word = if (node.data.rhs == ast.none) "" else tree.token_text(node.data.rhs);
    const cues = try add_cues(context, items);
    context.node_records[index] = try context.builder.add_record(.areas, .{
        .declaration = context.node_declarations[index],
        .flags = .{
            .bark = bark,
            .shuffle = std.mem.eql(u8, word, "@shuffle"),
            // `@event` with `bark` is an error (unit_builtins.zig).
            .event = !bark and std.mem.eql(u8, word, "@event"),
        },
        .variables = records_of(context, items, .@"var"),
        .cues = cues,
    });
}

fn add_character(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const builder = context.builder;
    const items = tree.list(tree.node_data[index].lhs);
    const character = builder.records_count(.characters);
    var actor = no_record;
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        // A second `actor` line is a syntax error.
        if (tree.node_tags[item] == .actor and actor == no_record) {
            actor = try add_actor(context, item, character);
            context.node_records[item] = actor;
        }
    }
    const cues = try add_cues(context, items);
    const added = try builder.add_record(.characters, .{
        .declaration = context.node_declarations[index],
        .name = name: {
            for (items) |item| {
                if (tree.node_tags[item] == .prose) break :name context.node_records[item];
            }
            break :name no_record;
        },
        .actor = actor,
        .variables = records_of(context, items, .@"var"),
        .answers = records_of(context, items, .answer),
        .cues = cues,
    });
    assert(added == character);
    context.node_records[index] = character;
}

/// A prop, whose handle follows its name, or the actor of the character that gets record
/// `character`, whose handle follows its keyword.
fn add_actor(context: *const Context, index: ast.NodeIndex, character: u32) Error!u32 {
    const tree = context.tree;
    const node = tree.node(index);
    const token = node.main_token + @as(u32, if (node.tag == .prop) 2 else 1);
    var handle = unit_module.empty_string;
    if (token < tree.token_tags.len and tree.token_tags[token] == .string) {
        const text = tree.token_text(token);
        assert(text.len >= 2);
        handle = try context.builder.strings.intern(text[1 .. text.len - 1]);
    }
    assert((node.tag == .prop) == (character == no_record));
    return context.builder.add_record(.actors, .{
        .declaration = context.node_declarations[index],
        .handle = handle,
        .character = character,
    });
}

fn add_answer(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const builder = context.builder;
    const node = tree.node(index);
    assert(node.tag == .answer);
    var key: unit_module.ReferenceIndex = .none;
    var key_item: unit_module.ReferenceIndex = .none;
    if (node.data.lhs != ast.none and tree.node_tags[node.data.lhs] == .answer_key) {
        const answer_key = tree.node(node.data.lhs);
        key = context.node_references[answer_key.data.lhs];
        if (answer_key.data.rhs != ast.none) {
            key_item = context.node_references[answer_key.data.rhs];
        }
    }
    const start = builder.records_count(.answer_areas);
    for (tree.list(node.data.rhs)) |path| {
        const reference = context.node_references[path];
        if (!reference.is_none()) _ = try builder.add_record(.answer_areas, reference);
    }
    context.node_records[index] = try builder.add_record(.answers, .{
        .declaration = context.node_declarations[index],
        .event = context.node_references[index],
        .key = key,
        .key_item = key_item,
        .areas = .{ .start = start, .count = builder.records_count(.answer_areas) - start },
    });
}

fn add_cue(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    const node = tree.node(index);
    assert(node.tag == .cue);
    const word = node.data.rhs;
    const side = word != ast.none and tree.token_tags[word] == .keyword_side;
    const again = word != ast.none and (tree.token_tags[word] == .keyword_again or
        (side and tree.token_tags[word + 1] == .keyword_again));
    const items = tree.list(node.data.lhs);
    const conditions = try add_conditions(context, items);
    const rows = try unit_rows.lower_body(context, items);
    const offers = try add_menu(context, items);
    context.node_records[index] = try context.builder.add_record(.cues, .{
        .declaration = context.node_declarations[index],
        .flags = .{
            .once = word != ast.none and tree.token_tags[word] == .keyword_once,
            .again = again,
            .side = side,
        },
        .conditions = conditions,
        .rows = rows,
        .offers = offers,
    });
}

fn add_ask(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    assert(tree.node_tags[index] == .ask);
    const position = try token_position(context, tree.node_main_tokens[index]);
    const offers = try add_menu(context, tree.list(tree.node_data[index].lhs));
    context.node_records[index] = try context.builder.add_record(.asks, .{
        .position = position,
        .offers = offers,
    });
    assert(context.node_records[index] < context.builder.records_count(.asks));
}

/// The `needs` and `wants` lines among `items`, as conditions.
fn add_conditions(context: *const Context, items: []const ast.NodeIndex) Error!Range {
    const tree = context.tree;
    const builder = context.builder;
    const start = builder.records_count(.conditions);
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        const kind: unit_module.unit_tables.ConditionKind = switch (tree.node_tags[item]) {
            .needs => .needs,
            .wants => .wants,
            else => continue,
        };
        const position = try token_position(context, tree.node_main_tokens[item]);
        const code = try unit_code.lower_expression(context, tree.node_data[item].lhs);
        context.node_records[item] = try builder.add_record(.conditions, .{
            .position = position,
            .kind = @backingInt(kind),
            .code = code,
        });
    }
    const count = builder.records_count(.conditions) - start;
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

/// A cue's or an ask's options and joins among `items`, as offers: each option's record is
/// written here, so a menu's options are contiguous and in order.
fn add_menu(context: *const Context, items: []const ast.NodeIndex) Error!Range {
    const tree = context.tree;
    const builder = context.builder;
    const start = builder.records_count(.offers);
    for (items) |item| {
        if (context.node_blocks[item] == unit_references.skipped) continue;
        switch (tree.node_tags[item]) {
            .option => {
                const option = try add_option(context, item);
                _ = try builder.add_record(.offers, .{
                    .kind = @backingInt(unit_module.unit_tables.OfferKind.option),
                    .index = option,
                });
            },
            .join => for (tree.list(tree.node_data[item].lhs)) |path| {
                const reference = context.node_references[path];
                if (reference.is_none()) continue;
                _ = try builder.add_record(.offers, .{
                    .kind = @backingInt(unit_module.unit_tables.OfferKind.join),
                    .index = reference.to_int(),
                });
            },
            else => {},
        }
    }
    const count = builder.records_count(.offers) - start;
    return if (count == 0) .empty else .{ .start = start, .count = count };
}

fn add_option(context: *const Context, index: ast.NodeIndex) Error!u32 {
    const tree = context.tree;
    const header = tree.option_header(index);
    const items = tree.list(tree.node_data[index].rhs);
    var refusal: ?ast.NodeIndex = null;
    for (items) |item| {
        if (tree.node_tags[item] == .refusal) refusal = item;
    }
    const word = if (header.word == ast.none) null else tree.token_tags[header.word];
    const position = try token_position(context, tree.node_main_tokens[index]);
    const conditions = try add_conditions(context, items);
    const refusal_code: unit_tables.CodeRange = if (refusal) |node| refusal: {
        if (context.node_blocks[node] == unit_references.skipped) break :refusal .empty;
        break :refusal try unit_rows.lower_branch(context, tree.list(tree.node_data[node].lhs));
    } else .empty;
    const rows = try unit_rows.lower_body(context, items);
    const option = try context.builder.add_record(.options, .{
        .declaration = context.node_declarations[index],
        .position = position,
        .flags = .{
            .say = tree.token_tags[tree.node_main_tokens[index]] == .keyword_say,
            .once = word == .keyword_once,
            .again = word == .keyword_again,
            .title = header.title != ast.none,
            .refusal = refusal != null,
        },
        .title = if (header.title == ast.none) no_record else title: {
            const prompt = tree.list(header.title)[0];
            break :title context.node_records[prompt];
        },
        .title_source = try title_source(context, index, header.title),
        .conditions = conditions,
        .refusal = refusal_code,
        .rows = rows,
    });
    context.node_records[index] = option;
    return option;
}

/// An unnamed option's title as written, trimmed, interned; the empty string for a named
/// option or a fallback.
fn title_source(
    context: *const Context,
    index: ast.NodeIndex,
    title: ast.NodeIndex,
) Error!unit_module.StringId {
    const tree = context.tree;
    const strings = &context.builder.strings;
    if (title == ast.none or !context.node_declarations[index].is_none()) {
        return unit_module.empty_string;
    }
    const prompt = tree.list(title)[0];
    const token = tree.node_main_tokens[prompt];
    const start = tree.token_starts[token];
    const end = tokenizer.token_end(tree.source, start, tree.token_tags[token]);
    assert(start <= end);
    return strings.intern(std.mem.trim(u8, tree.source[start..end], " "));
}

fn token_position(context: *const Context, token: ast.TokenIndex) Error!PositionIndex {
    assert(token < context.tree.token_starts.len);
    return unit_references.add_position(context, context.tree.token_starts[token]);
}

/// A position at the first token of `token`'s line.
fn line_position(context: *const Context, token: ast.TokenIndex) Error!PositionIndex {
    const source = context.tree.source;
    const offset = context.tree.token_starts[token];
    const line = context.line_starts.place(offset).line;
    var first = context.line_starts.starts[line - 1];
    while (first < offset and source[first] == ' ') first += 1;
    assert(first <= offset);
    return unit_references.add_position(context, first);
}

/// An enum and its items, which follow the items of the enum before it.
fn add_enum(context: *const Context, index: ast.NodeIndex) Error!void {
    const tree = context.tree;
    assert(tree.node_tags[index] == .@"enum");
    const builder = context.builder;
    const start = builder.records_count(.items);
    var value: ?i32 = 0;
    for (tree.list(tree.node_data[index].lhs)) |item| {
        value = unit_names.item_value(tree, item, value);
        _ = try builder.add_record(.items, .{
            .declaration = context.node_declarations[item],
            // Out of range is a diagnostic already (unit_names.check_enums).
            .value = value orelse 0,
        });
    }
    const count = builder.records_count(.items) - start;
    _ = try builder.add_record(.enums, .{
        .declaration = context.node_declarations[index],
        .items = .{ .start = start, .count = count },
    });
}
