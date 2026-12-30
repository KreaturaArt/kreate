//! What a hover says of what a script declares (hovers.zig, spec §11.5.7): its declaration as
//! it is written, by its full path, and then what only the link knows of it.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const hover_in_data = @import("hover_in_data.zig");
const hovers = @import("hovers.zig");
const limits = @import("limits.zig");
const names = @import("names.zig");
const names_in_data = @import("names_in_data.zig");
const Block = @import("budget.zig").Block;
const Page = @import("page.zig").Page;

const Ast = compiler.ast.Ast;
const Hovering = hovers.Hovering;
const NodeIndex = compiler.ast.NodeIndex;
const TokenIndex = compiler.ast.TokenIndex;
const Tree = compiler.story_tree.Tree;
const Type = compiler.story_types.Type;
const Writer = std.Io.Writer;

const no_node = kreate_data.document.none;
const none = compiler.story_tree.none;
const node_tokens = compiler.node_tokens;
const parser_module = compiler.parser;

pub fn write_declaration(hovering: *const Hovering, index: u32) Writer.Error!void {
    const story = hovering.story;
    const page = hovering.page;
    const tree = &story.linking.tree;
    const declaration = tree.declarations[index];
    assert(declaration.origin == .script);
    const source = story.files()[declaration.file].bytes;
    const script = parse(source, hovering.parse_memory);
    const unit = story.imported.unit(declaration.unit);
    const local = index - tree.unit_declaration_starts[declaration.unit];
    const start = unit.position(unit.declarations[local].position).offset;
    const node = declared_at(&script, start);
    try page.start_code(.kreate);
    switch (declaration.kind) {
        .item => {
            const enum_name = tree.strings.get(tree.declarations[declaration.scope].name);
            const name = tree.strings.get(declaration.name);
            try page.writer().print("item .{s}.{s}", .{ enum_name, name });
        },
        .parameter, .actor => {
            const span = node_tokens.span_of(&script, node);
            try page.writer().writeAll(source[span.start..span.end]);
        },
        else => try write_head(page, tree, index, &script, node),
    }
    try page.end_code();
    try write_knowledge(hovering, index);
    if (declaration.kind == .routine) try write_notes(page, &script, node);
}

/// The syntax tree of a script that linked, in `memory`, which holds one of any script's.
fn parse(source: []const u8, memory: Block) Ast {
    var carver: compiler.memory_carver.Carver = .init(memory);
    const lengths: parser_module.BufferLengths = .of(@intCast(source.len));
    const buffers: parser_module.Buffers = .carve(&carver, lengths);
    // It parsed in buffers of the same lengths before.
    var parser: parser_module.Parser = parser_module.Parser.init(source, buffers) catch
        unreachable;
    _ = parser.parse_file() catch unreachable;
    const script = parser.tree();
    assert(script.errors.len == 0);
    return script;
}

/// The declaration whose name stands at byte `start`.
fn declared_at(script: *const Ast, start: u32) NodeIndex {
    for (0..script.node_tags.len) |position| {
        const node: NodeIndex = @intCast(position);
        const token = name_token(script, node) orelse continue;
        if (script.token_starts[token] == start) return node;
    }
    unreachable;
}

/// The token of the name that a node declares.
fn name_token(script: *const Ast, index: NodeIndex) ?TokenIndex {
    const node = script.node(index);
    return switch (node.tag) {
        .@"var", .@"enum", .function, .function_table, .routine => node.main_token + 1,
        .area, .character, .prop, .cue, .actor => node.main_token + 1,
        .enum_item, .parameter => node.main_token,
        .option => {
            const name = script.option_header(index).name;
            return if (name == compiler.ast.none) null else name;
        },
        else => null,
    };
}

/// The declaration without what a block holds, its name written as its full path.
fn write_head(
    page: *Page,
    tree: *const Tree,
    index: u32,
    script: *const Ast,
    node: NodeIndex,
) Writer.Error!void {
    const name = name_token(script, node).?;
    const first = node_tokens.first_token(script, node);
    // A line's text that belongs to the head, wherever the line stands.
    var line: ?TokenIndex = null;
    const last = switch (script.node(node).tag) {
        .@"var", .@"enum", .function, .function_table => node_tokens.last_token(script, node),
        .prop => node_tokens.last_token(script, node),
        .area, .cue, .routine => node_tokens.header_end(script, node),
        .character => last: {
            var children = script.children(node);
            line = script.node(children.next().?).main_token;
            break :last name;
        },
        .option => last: {
            const header = script.option_header(node);
            if (header.title != compiler.ast.none) {
                line = script.node(script.list(header.title)[0]).main_token;
            }
            break :last if (header.word == compiler.ast.none) name else header.word;
        },
        else => unreachable,
    };
    assert(first <= name and name <= last);
    const writer = page.writer();
    try writer.writeAll(script.source[script.token_starts[first]..script.token_starts[name]]);
    if (tree.declarations[index].kind == .@"enum") {
        // The story's enums stand together, whatever folder one is in (§3.5).
        try writer.writeAll(tree.strings.get(tree.declarations[index].name));
    } else {
        try writer.print("{f}", .{hovers.path_of(tree, index)});
    }
    const lines_max = limits.hover_lines_max;
    try page.write_lines(script.source, end_of(script, name), end_of(script, last), lines_max);
    if (line) |token| try writer.print(" {s}", .{script.token_text(token)});
}

fn end_of(script: *const Ast, token: TokenIndex) u32 {
    return script.token_starts[token] + @as(u32, @intCast(script.token_text(token).len));
}

/// What the link knows of a declaration that its line doesn't say.
fn write_knowledge(hovering: *const Hovering, index: u32) Writer.Error!void {
    const page = hovering.page;
    const tree = &hovering.story.linking.tree;
    const declaration = tree.declarations[index];
    const known = hovering.story.linking.types[index];
    switch (declaration.kind) {
        .variable => {
            try page.start_words();
            if (known.kind != .unknown) {
                try write_type(hovering, "Type ", known);
                try page.writer().writeByte(' ');
            }
            if (declaration.scope == none) {
                try page.writer().writeAll("Kept for the whole story.");
            } else if (tree.declarations[declaration.scope].kind == .area) {
                try write_owner(page, tree, "Set again at every visit of ", declaration.scope);
            } else {
                try write_owner(page, tree, "Kept for the whole story, by ", declaration.scope);
            }
        },
        .function => if (known.kind != .unknown) {
            try page.start_words();
            try write_type(hovering, "Gives ", known);
        },
        .parameter => {
            try page.start_words();
            try write_owner(page, tree, "A parameter of ", declaration.scope);
        },
        .actor => {
            try page.start_words();
            try write_owner(page, tree, "The actor of ", declaration.scope);
        },
        .character => try write_tones(hovering, index),
        .@"enum", .item, .routine, .area, .prop, .cue, .option => {},
        .answer => unreachable,
    }
}

/// A type as a parameter names one (§4.5.8), or as its schema does.
fn write_type(
    hovering: *const Hovering,
    comptime words: []const u8,
    known: Type,
) Writer.Error!void {
    const page = hovering.page;
    const tree = &hovering.story.linking.tree;
    try page.writer().writeAll(words);
    switch (known.kind) {
        .unknown => unreachable,
        .whole => try page.write_name("int", .{}),
        .decimal => try page.write_name("float", .{}),
        .truth => try page.write_name("bool", .{}),
        .text => try page.write_name("text", .{}),
        .plural => try page.writer().writeAll("plural forms"),
        .set => if (known.index == none) {
            try page.writer().writeAll("items");
        } else {
            const name = tree.strings.get(tree.declarations[known.index].name);
            try page.write_name(".{s}", .{name});
        },
        .data => {
            const schema = &hovering.story.linking.documents.reads[known.index].?.schema;
            try page.write_name("{s}", .{schema.type_text(known.schema_type)});
        },
    }
    try page.writer().writeByte('.');
}

/// `words`, then the kind and path of the declaration that something belongs to.
fn write_owner(
    page: *Page,
    tree: *const Tree,
    comptime words: []const u8,
    index: u32,
) Writer.Error!void {
    try page.writer().writeAll(words);
    try write_link(page, tree, index);
    try page.writer().writeByte('.');
}

/// `area fair.quarrel`: a declaration's kind and path, among words.
fn write_link(page: *Page, tree: *const Tree, index: u32) Writer.Error!void {
    assert(index < tree.declarations.len);
    const kind = tree.declarations[index].kind;
    try page.write_name("{t} {f}", .{ kind, hovers.path_of(tree, index) });
}

/// The tones that the cast lists for a character (§3.7.2), if the story has one.
fn write_tones(hovering: *const Hovering, character: u32) Writer.Error!void {
    const story = hovering.story;
    const page = hovering.page;
    const tree = &story.linking.tree;
    const cast = compiler.story_data.find_file(story.files(), "cast.ziggy") orelse return;
    const read = (names_in_data.read_of(story, cast) orelse return).read;
    const document = &read.document;
    const member = for (read.found.list()) |name| {
        if (name.kind != .character or document.node(name.node).tag != .entry) continue;
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        const path = name.path_text(document, &buffer);
        const target = compiler.story_resolve.find_path(tree, path) orelse continue;
        if (target.kind == .declaration and target.index == character) {
            break document.value(name.node);
        }
    } else return;
    const tones = document.find_field(member, "tones");
    if (tones == no_node or document.node(tones).child_count == 0) return;
    try page.start_words();
    try page.writer().writeAll("Tones: ");
    var tone = document.node(tones).first_child;
    for (0..document.node(tones).child_count) |position| {
        if (position > 0) try page.writer().writeAll(", ");
        // A tone is a name, so it has no escapes.
        try page.write_name("{s}", .{std.mem.trim(u8, document.text(tone), "\"")});
        tone = document.node(tone).next_sibling;
    }
    try page.writer().writeByte('.');
}

/// The notes after an extern routine's header, which tell its host what it is to do.
fn write_notes(page: *Page, script: *const Ast, node: NodeIndex) Writer.Error!void {
    assert(script.node(node).tag == .routine);
    const rows = script.list(script.node(node).data.rhs);
    const is_extern = node_tokens.first_token(script, node) != script.node(node).main_token;
    if (!is_extern) return;
    for (rows, 0..) |row, position| {
        if (script.node(row).tag != .note) return;
        if (position == 0) try page.start_words() else try page.writer().writeByte('\n');
        const text = script.token_text(script.node(row).main_token)["///".len..];
        try page.writer().writeAll(std.mem.trim(u8, text, " \t\r"));
    }
}

/// An `on` line: its event, and the areas it may answer with, in their order (§8.7).
pub fn write_answer(hovering: *const Hovering, answer: names.Answer) Writer.Error!void {
    const story = hovering.story;
    const page = hovering.page;
    const tree = &story.linking.tree;
    const unit = story.imported.unit(answer.unit);
    const record = unit.tables.answers[answer.record];
    try page.start_code(.kreate);
    try page.writer().writeAll(switch (answer.event) {
        .talk => "talk(actor)",
        .near => "near(actor)",
        .enter => "enter(actor)",
        .use => "use(actor, item)",
        .happen => "happen(item)",
    });
    try page.end_code();
    try page.start_words();
    try page.writer().writeAll(switch (answer.event) {
        .talk => "Sent when the player interacts with the actor.",
        .near => "Sent when the player comes near the character.",
        .enter => "Sent when the player enters the prop's zone.",
        .use => "Sent when the player uses an item on the actor.",
        .happen => "Sent when something of the story's own happens.",
    });
    const areas = unit.tables.answer_areas[record.areas.start..][0..record.areas.count];
    assert(areas.len > 0);
    try page.start_words();
    try page.writer().writeAll("The first of these areas that would play a cue answers it:\n");
    for (areas, 1..) |reference, place| {
        const target = story.linking.resolved.resolution(answer.unit, reference.to_int());
        assert(target.kind == .declaration);
        try page.writer().print("\n{d}. ", .{place});
        try write_link(page, tree, target.index);
    }
}
