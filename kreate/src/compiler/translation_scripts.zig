//! The translation units of a story's scripts (translation_units.zig): each script is parsed
//! again, and each line of the linked story found in its tree, where it stands. From there a
//! walk up the tree finds the line's owner, its cue, the notes on its header, and the
//! conditions it shows under, as written.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const ast = @import("ast.zig");
const parser_module = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");
const memory_carver = @import("memory_carver.zig");
const unit_messages = @import("unit_messages.zig");
const unit_tables = @import("unit_tables.zig");
const story_files = @import("story_files.zig");
const story_linked = @import("story_linked.zig");
const story_state_keys = @import("story_state_keys.zig");
const story_tags = @import("story_tags.zig");
const translation_units = @import("translation_units.zig");
const notes_of_field = @import("translation_data.zig").notes_of;

const Ast = ast.Ast;
const NodeIndex = ast.NodeIndex;
const TokenIndex = ast.TokenIndex;
const Carver = memory_carver.Carver;
const File = story_files.File;
const Linked = story_linked.Linked;
const DeclarationIndex = @import("unit.zig").DeclarationIndex;
const Message = unit_tables.Message;
const Condition = translation_units.Condition;
const Unit = translation_units.Unit;
const LineStarts = core.source_place.LineStarts;
const none = translation_units.none;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// The key of the tag that limits a line's length (spec §10.1.8).
const length_key = "length_max";

/// Adds each unit of the scripts of `linked` to `list`, script by script. The manifest limits
/// every option title to `option_length_max`, or 0 for no limit.
pub fn collect(
    arena: Allocator,
    files: []const File,
    linked: *const Linked,
    option_length_max: u32,
    list: *std.ArrayList(Unit),
) Allocator.Error!void {
    var source_bytes: u32 = 0;
    for (linked.units) |unit| {
        source_bytes = @max(source_bytes, @as(u32, @intCast(files[unit.file].bytes.len)));
    }
    const buffers: Buffers = try .init(arena, source_bytes);
    const cue_records = try arena.alloc(u32, linked.tree.declarations.len);
    @memset(cue_records, none);
    for (linked.tables.cues, 0..) |cue, record| {
        cue_records[cue.declaration.to_int()] = @intCast(record);
    }
    // A unit's messages and declarations follow the ones of the unit before.
    var message: u32 = 0;
    var declaration: u32 = 0;
    for (linked.units, 0..) |unit, unit_index| {
        const declarations = linked.tree.declarations;
        const first = declaration;
        while (declaration < declarations.len and declarations[declaration].unit == unit_index) {
            declaration += 1;
        }
        const script: Script = try .init(arena, linked, files[unit.file], buffers, .{
            .file = unit.file,
            .declarations_start = first,
            .declarations_end = declaration,
            .cue_records = cue_records,
            .option_length_max = option_length_max,
        });
        const messages = linked.tables.messages;
        const positions_end = unit.positions.start + unit.positions.count;
        while (message < messages.len) : (message += 1) {
            if (messages[message].position.to_int() >= positions_end) break;
            if (try script.unit_of(message)) |found| try list.append(arena, found);
        }
    }
    assert(message == linked.tables.messages.len);
}

/// What reading one script fills, long enough for the longest.
const Buffers = struct {
    parse: parser_module.Buffers,
    line_starts: []u32,
    /// Each node's parent, and its first and last token.
    parents: []NodeIndex,
    first_tokens: []TokenIndex,
    last_tokens: []TokenIndex,
    /// Each token's line node, or `none`.
    line_nodes: []NodeIndex,

    fn init(arena: Allocator, source_bytes: u32) Allocator.Error!Buffers {
        const lengths: parser_module.BufferLengths = .of(source_bytes);
        var carver: Carver = .counting_only;
        _ = parser_module.Buffers.carve(&carver, lengths);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(carver.used));
        carver = .init(memory);
        return .{
            .parse = .carve(&carver, lengths),
            .line_starts = try arena.alloc(u32, source_bytes + 1),
            .parents = try arena.alloc(NodeIndex, lengths.nodes),
            .first_tokens = try arena.alloc(TokenIndex, lengths.nodes),
            .last_tokens = try arena.alloc(TokenIndex, lengths.nodes),
            .line_nodes = try arena.alloc(NodeIndex, lengths.tokens),
        };
    }
};

/// Where a script's parts stand in the linked story.
const Parts = struct {
    file: u32,
    declarations_start: u32,
    declarations_end: u32,
    /// Each declaration's cue, or `none`.
    cue_records: []const u32,
    option_length_max: u32,
};

/// One script, parsed.
const Script = struct {
    arena: Allocator,
    linked: *const Linked,
    parts: Parts,
    tree: Ast,
    line_starts: LineStarts,
    /// How many tokens the file has: those of the inline heads follow them.
    tokens_count: u32,
    parents: []const NodeIndex,
    first_tokens: []const TokenIndex,
    last_tokens: []const TokenIndex,
    line_nodes: []const NodeIndex,

    fn init(
        arena: Allocator,
        linked: *const Linked,
        file: File,
        buffers: Buffers,
        parts: Parts,
    ) Allocator.Error!Script {
        assert(file.kind == .script);
        // The story linked, so each script parses, in buffers of its length.
        var parser = parser_module.Parser.init(file.bytes, buffers.parse) catch unreachable;
        _ = parser.parse_file() catch unreachable;
        const tree = parser.tree();
        assert(tree.errors.len == 0);
        const tokens = std.mem.indexOfScalar(
            tokenizer.Tag,
            tree.token_tags,
            .end_of_file,
        ).?;
        place_nodes(&tree, buffers);
        return .{
            .arena = arena,
            .linked = linked,
            .parts = parts,
            .tree = tree,
            .line_starts = .init(file.bytes, buffers.line_starts),
            .tokens_count = @intCast(tokens),
            .parents = buffers.parents[0..tree.node_tags.len],
            .first_tokens = buffers.first_tokens[0..tree.node_tags.len],
            .last_tokens = buffers.last_tokens[0..tree.node_tags.len],
            .line_nodes = buffers.line_nodes[0..tokens],
        };
    }

    /// The unit of message `record`, or null for an empty one, or a tag that isn't translated.
    fn unit_of(script: *const Script, record: u32) Allocator.Error!?Unit {
        const linked = script.linked;
        const message = linked.tables.messages[record];
        const position = linked.position(message.position);
        const node = script.line_at(position.offset);
        const written = script.line_text_of(node);
        var source = written;
        var notes = try script.notes_of(message);
        var limit: Limit = .{};
        const parent = script.parents[node];
        const kind: translation_units.Kind = switch (message.kind_of()) {
            .text => if (script.tree.node_tags[parent] == .character) .name else .text,
            .title => .title,
            .tag => kind: {
                const schema = if (linked.documents.tag_schema) |*found| found else return null;
                const field = story_tags.translated_field(schema, written) orelse return null;
                limit.length_max = schema.members[field].marker.limit;
                notes = try notes_of_field(script.arena, schema, schema.members[field].doc);
                source = story_tags.value_of(written);
                break :kind .tag;
            },
        };
        if (source.len == 0) return null;
        if (kind != .tag) limit = script.limit_of(parent, node);
        const surroundings = try script.surroundings_of(node);
        assert(message.owner.is_none() == (surroundings.owner == ast.none));
        const forms = try script.arena.alloc([]const u8, 1);
        forms[0] = try script.arena.dupe(u8, source);
        return .{
            .owner = try script.owner_path(message.owner),
            .kind = kind,
            .forms = forms,
            .fingerprint = translation_units.fingerprint_of(forms),
            .at = .{
                .file = script.parts.file,
                .line = position.line,
                .column = position.column,
            },
            .message = record,
            .speaker = script.speaker_of(message),
            .tone = linked.tree.strings.get(message.tone),
            .notes = notes,
            .header_notes = surroundings.header_notes,
            .conditions = surroundings.conditions,
            .length_max = limit.length_max,
            .has_wrong_limit = limit.is_wrong,
            .cue = if (surroundings.cue == ast.none)
                none
            else
                script.parts.cue_records[script.declaration_of(surroundings.cue)],
        };
    }

    fn speaker_of(script: *const Script, message: Message) u32 {
        if (message.speaker.is_none()) return none;
        const target = script.linked.targets[message.speaker.to_int()];
        assert(target.kind == .character);
        return target.index;
    }

    fn notes_of(script: *const Script, message: Message) Allocator.Error![]const []const u8 {
        const linked = script.linked;
        const ids = linked.tables.notes[message.notes.start..][0..message.notes.count];
        const notes = try script.arena.alloc([]const u8, ids.len);
        for (notes, ids) |*note, id| note.* = linked.tree.strings.get(id);
        return notes;
    }

    /// The line node whose token starts at `offset`.
    fn line_at(script: *const Script, offset: u32) NodeIndex {
        const starts = script.tree.token_starts[0..script.tokens_count];
        const token = std.sort.binarySearch(u32, starts, offset, order_offsets).?;
        const node = script.line_nodes[token];
        assert(node != ast.none);
        return node;
    }

    /// A line token's text as written, without its sigil and the spaces around it.
    fn line_text_of(script: *const Script, node: NodeIndex) []const u8 {
        const token = script.tree.node_main_tokens[node];
        assert(script.tree.token_tags[token].is_line_token());
        return std.mem.trim(u8, script.tree.token_text(token)[1..], " ");
    }

    const Limit = struct { length_max: u32 = 0, is_wrong: bool = false };

    /// The least of the limits the tags of the line at `node` set, and the manifest's for a
    /// title, or 0; and whether one of them is no whole number.
    fn limit_of(script: *const Script, parent: NodeIndex, node: NodeIndex) Limit {
        const is_title = script.tree.node_tags[node] == .prompt;
        var limit: Limit = .{ .length_max = if (is_title) script.parts.option_length_max else 0 };
        const after = unit_messages.following(&script.tree, parent, node)[1..];
        for (after) |item| {
            switch (script.tree.node_tags[item]) {
                .note => continue,
                .tag => {},
                else => break,
            }
            const text = script.line_text_of(item);
            const colon = std.mem.indexOfScalar(u8, text, ':') orelse continue;
            if (!std.mem.eql(u8, std.mem.trim(u8, text[0..colon], " "), length_key)) continue;
            const length_max = std.fmt.parseInt(u32, story_tags.value_of(text), 10) catch {
                limit.is_wrong = true;
                continue;
            };
            const least = if (limit.length_max == 0) length_max else limit.length_max;
            limit.length_max = @min(least, length_max);
        }
        return limit;
    }

    const Surroundings = struct {
        /// The declaration node that owns the line, or `ast.none` for the story.
        owner: NodeIndex = ast.none,
        cue: NodeIndex = ast.none,
        header_notes: []const []const u8 = &.{},
        conditions: []const Condition = &.{},
    };

    /// What stands around the line at `line`: its parents, up to the file.
    fn surroundings_of(script: *const Script, line: NodeIndex) Allocator.Error!Surroundings {
        const tree = &script.tree;
        var found: Surroundings = .{};
        var conditions: std.ArrayList(Condition) = .empty;
        // The lines of an unnamed option belong to its cue, though a named option holds the
        // `ask` it stands in (spec §10.2.4).
        var cue_owns = false;
        var child = line;
        while (child != 0) : (child = script.parents[child]) {
            const node = script.parents[child];
            assert(node != ast.none);
            switch (tree.node_tags[node]) {
                .option => {
                    try script.add_option(node, child, &conditions);
                    if (found.owner != ast.none) continue;
                    if (tree.option_header(node).name == ast.none) cue_owns = true;
                    if (!cue_owns) found.owner = node;
                },
                .cue => {
                    try script.add_list(tree.node_data[node].lhs, true, &conditions);
                    found.cue = node;
                    found.header_notes = try script.header_notes(tree.node_data[node].lhs);
                    if (found.owner == ast.none) found.owner = node;
                },
                .routine => {
                    found.owner = node;
                    found.header_notes = try script.header_notes(tree.node_data[node].rhs);
                },
                .character, .function, .function_table => {
                    if (found.owner == ast.none) found.owner = node;
                },
                .root => found.header_notes = if (found.owner == ast.none)
                    try script.header_notes(tree.node_data[node].lhs)
                else
                    found.header_notes,
                .branch, .table_arm => try script.add_branch(node, &conditions),
                else => {},
            }
        }
        // They were found from the innermost out.
        std.mem.reverse(Condition, conditions.items);
        found.conditions = conditions.items;
        return found;
    }

    /// The conditions of the option at `option` for its part at `child`, the last first. Its
    /// title shows greyed where `wants` doesn't hold.
    fn add_option(
        script: *const Script,
        option: NodeIndex,
        child: NodeIndex,
        conditions: *std.ArrayList(Condition),
    ) Allocator.Error!void {
        const tree = &script.tree;
        const title = tree.option_header(option).title;
        const in_title = title != ast.none and
            std.mem.indexOfScalar(u32, tree.list(title), child) != null;
        if (tree.node_tags[child] == .refusal) {
            try conditions.append(script.arena, .{ .kind = .refused, .text = "" });
        }
        try script.add_list(tree.node_data[option].rhs, !in_title, conditions);
    }

    /// The `needs` lines of `list`, and its `wants` lines if `wants`, the last first.
    fn add_list(
        script: *const Script,
        list: ast.ExtraIndex,
        wants: bool,
        conditions: *std.ArrayList(Condition),
    ) Allocator.Error!void {
        const tree = &script.tree;
        const items = tree.list(list);
        for (0..items.len) |back| {
            const item = items[items.len - 1 - back];
            const kind: Condition.Kind = switch (tree.node_tags[item]) {
                .needs => .needs,
                .wants => if (wants) .wants else continue,
                else => continue,
            };
            try conditions.append(script.arena, .{
                .kind = kind,
                .text = try script.code_text(tree.node_data[item].lhs),
            });
        }
    }

    /// What the branch or arm at `branch` shows under, its own condition first, then those of
    /// the ones before it, the last first.
    fn add_branch(
        script: *const Script,
        branch: NodeIndex,
        conditions: *std.ArrayList(Condition),
    ) Allocator.Error!void {
        const tree = &script.tree;
        const group = script.parents[branch];
        const data = tree.node_data[group];
        const list = switch (tree.node_tags[group]) {
            .variation => return conditions.append(script.arena, .{
                .kind = .one_of,
                .text = tree.token_text(tree.node_main_tokens[group]),
            }),
            .if_group => data.lhs,
            .function_table => data.rhs,
            else => unreachable,
        };
        const branches = tree.list(list);
        const own = std.mem.indexOfScalar(u32, branches, branch).?;
        for (0..own + 1) |back| {
            const condition = tree.node_data[branches[own - back]].lhs;
            // Only the last, `else:`, has none.
            if (condition == ast.none) {
                assert(back == 0);
                continue;
            }
            try conditions.append(script.arena, .{
                .kind = if (back == 0) .@"if" else .unless,
                .text = try script.code_text(condition),
            });
        }
    }

    /// The notes at the start of a header's list.
    fn header_notes(
        script: *const Script,
        list: ast.ExtraIndex,
    ) Allocator.Error![]const []const u8 {
        const tree = &script.tree;
        var notes: std.ArrayList([]const u8) = .empty;
        for (tree.list(list)) |item| {
            switch (tree.node_tags[item]) {
                .note => {
                    const text = tree.token_text(tree.node_main_tokens[item]);
                    const trimmed = std.mem.trim(u8, text["///".len..], " ");
                    try notes.append(script.arena, try script.arena.dupe(u8, trimmed));
                },
                // The story's tags stand among its notes.
                .tag => continue,
                else => break,
            }
        }
        return notes.items;
    }

    /// The code of the expression at `node` as written, one space where any stands.
    fn code_text(script: *const Script, node: NodeIndex) Allocator.Error![]const u8 {
        const tree = &script.tree;
        const first = script.first_tokens[node];
        var last = script.last_tokens[node];
        assert(first <= last and last < script.tokens_count);
        // No node names the token that closes a call or a set.
        var open: u32 = 0;
        var text: std.ArrayList(u8) = .empty;
        var token = first;
        while (token <= last) : (token += 1) {
            const written = tree.token_text(token);
            const start = tree.token_starts[token];
            if (token > first) {
                const before = tree.source[start - 1];
                if (before == ' ' or before == '\n') try text.append(script.arena, ' ');
            }
            try text.appendSlice(script.arena, written);
            switch (tree.token_tags[token]) {
                .paren_left, .bracket_left => open += 1,
                .paren_right, .bracket_right => open -= 1,
                else => {},
            }
            if (token == last and open > 0) last += 1;
        }
        return text.items;
    }

    fn owner_path(script: *const Script, owner: DeclarationIndex) Allocator.Error![]const u8 {
        if (owner.is_none()) return "";
        const linked = script.linked;
        const path: story_state_keys.Path = .of(&linked.tree, owner.to_int());
        var buffer: [story_state_keys.Path.bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        path.write(&linked.tree, &writer) catch unreachable;
        return script.arena.dupe(u8, writer.buffered());
    }

    /// The story's declaration that the node at `node` declares: the one of its name's place.
    fn declaration_of(script: *const Script, node: NodeIndex) u32 {
        const tree = &script.tree;
        const name = if (tree.node_tags[node] == .option)
            tree.option_header(node).name
        else
            tree.node_main_tokens[node] + 1;
        const place = script.line_starts.place(tree.token_starts[name]);
        var low = script.parts.declarations_start;
        var high = script.parts.declarations_end;
        // They stand in source order.
        while (low < high) {
            const middle = low + (high - low) / 2;
            const found = script.linked.tree.declarations[middle].place;
            const before = found.line < place.line or
                (found.line == place.line and found.column < place.column);
            if (before) low = middle + 1 else high = middle;
        }
        assert(low < script.parts.declarations_end);
        const found = script.linked.tree.declarations[low].place;
        assert(found.line == place.line and found.column == place.column);
        return low;
    }
};

fn order_offsets(offset: u32, start: u32) std.math.Order {
    return std.math.order(offset, start);
}

/// Fills each node's parent, its first and last token, and each line token's node. A node's
/// children come before it, but the root's, which is first.
fn place_nodes(tree: *const Ast, buffers: Buffers) void {
    const count: u32 = @intCast(tree.node_tags.len);
    assert(buffers.parents.len >= count);
    @memset(buffers.parents[0..count], ast.none);
    @memset(buffers.line_nodes[0..tree.token_tags.len], ast.none);
    for (0..count) |index| {
        const node: NodeIndex = @intCast(index);
        const main_token = tree.node_main_tokens[node];
        var first = main_token;
        var last = main_token;
        const tag = tree.node_tags[node];
        const is_line = tag == .prose or tag == .prompt or tag == .tag;
        if (is_line) buffers.line_nodes[main_token] = node;
        const shape = tag.shape();
        const data = tree.node_data[node];
        for ([_]ast.Word{ shape.lhs, shape.rhs }, [_]u32{ data.lhs, data.rhs }) |word, value| {
            if (value == ast.none) continue;
            if (word == .token or word == .token_or_none) last = @max(last, value);
        }
        var children = tree.children(node);
        while (children.next()) |child| {
            buffers.parents[child] = node;
            // The tokens of a line's inline heads follow the file's.
            if (is_line or node == 0) continue;
            assert(child < node);
            first = @min(first, buffers.first_tokens[child]);
            last = @max(last, buffers.last_tokens[child]);
        }
        buffers.first_tokens[node] = first;
        buffers.last_tokens[node] = last;
    }
}
