//! A file's outline (spec §11.5.7, document symbols): what a script declares, as a tree, and
//! the keys and fields at the top of a document. It is read from the editor's text alone, so a
//! story that doesn't link has it too, and a script with a syntax error still has what can be
//! read of it.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const lsp = @import("lsp");
const Block = @import("budget.zig").Block;
const ranges = @import("ranges.zig");
const Server = @import("server.zig").Server;

const ast = compiler.ast;
const node_tokens = compiler.node_tokens;
const parser_module = compiler.parser;
const types = lsp.types;
const Allocator = std.mem.Allocator;
const Ast = ast.Ast;
const DeclarationKind = compiler.unit.DeclarationKind;
const Document = kreate_data.document.Document;
const NodeIndex = ast.NodeIndex;
const Span = ranges.Span;
const Symbol = types.DocumentSymbol;
const SymbolKind = types.SymbolKind;
const TokenIndex = ast.TokenIndex;

/// The outline of the open file in `slot`; null for one that is too long, for a document that
/// doesn't parse, and for a schema, which Ziggy's server knows.
pub fn find(server: *Server, slot: u32) Allocator.Error!?[]const Symbol {
    const text = server.documents.text_of(slot) orelse return null;
    const arena = server.request.allocator();
    const outline: Outline = .{ .text = text, .encoding = server.encoding, .arena = arena };
    return switch (server.documents.documents[slot].language) {
        .script => outline.script(server.stories.scratch.build),
        .document => outline.document(),
        .schema => null,
    };
}

pub fn kind_of(kind: DeclarationKind) SymbolKind {
    return switch (kind) {
        .variable, .parameter => .Variable,
        .@"enum" => .Enum,
        .item => .EnumMember,
        .function => .Function,
        .routine => .Method,
        .area => .Class,
        .character, .prop, .actor => .Constant,
        .cue, .option, .answer => .Event,
    };
}

const Outline = struct {
    text: []const u8,
    encoding: lsp.offsets.Encoding,
    arena: Allocator,

    /// The symbol of what stands at `all`, with its name at `at`.
    fn symbol(
        outline: *const Outline,
        name: []const u8,
        kind: SymbolKind,
        all: Span,
        at: Span,
    ) Symbol {
        assert(name.len > 0);
        assert(all.start <= at.start and at.end <= all.end);
        return .{
            .name = name,
            .kind = kind,
            .range = ranges.range_of(outline.text, all, outline.encoding),
            .selectionRange = ranges.range_of(outline.text, at, outline.encoding),
        };
    }

    /// `memory` holds the syntax tree of any script.
    fn script(outline: *const Outline, memory: Block) Allocator.Error!?[]const Symbol {
        var carver: compiler.memory_carver.Carver = .init(memory);
        const lengths: parser_module.BufferLengths = .of(@intCast(outline.text.len));
        const buffers: parser_module.Buffers = .carve(&carver, lengths);
        // Only a full buffer stops the parser, and these fit any script.
        var parser: parser_module.Parser = parser_module.Parser.init(outline.text, buffers) catch
            return null;
        _ = parser.parse_file() catch return null;
        const tree = parser.tree();
        return try outline.script_symbols(&tree);
    }

    /// What stands in each open block, from the file on. A block without a name, such as an
    /// `ask`, leaves what it holds to the one it stands in.
    fn script_symbols(outline: *const Outline, tree: *const Ast) Allocator.Error![]const Symbol {
        const Level = struct { children: ast.Children, has_name: bool };
        const levels_max = parser_module.nesting_max + 1;
        var levels: core.BoundedStack(Level, levels_max) = .{};
        var lists: core.BoundedStack(std.ArrayList(Symbol), levels_max) = .{};
        levels.push(.{ .children = tree.children(0), .has_name = true }) catch unreachable;
        lists.push(.empty) catch unreachable;
        // Each turn takes a node, or closes one.
        for (0..2 * tree.node_tags.len + 1) |_| {
            const level = levels.top().?;
            const node = level.children.next() orelse {
                const has_name = level.has_name;
                _ = levels.pop();
                if (levels.is_empty()) return lists.pop().?.items;
                if (!has_name) continue;
                const list = lists.pop().?;
                const holders = lists.top().?.items;
                if (list.items.len > 0) holders[holders.len - 1].children = list.items;
                continue;
            };
            const found = outline.declared_by(tree, node);
            if (found) |declared| try lists.top().?.append(outline.arena, declared);
            if (!holds_declarations(tree.node_tags[node])) continue;
            // The parser's own nesting limit holds for its blocks.
            levels.push(.{ .children = tree.children(node), .has_name = found != null }) catch
                unreachable;
            if (found != null) lists.push(.empty) catch unreachable;
        }
        unreachable;
    }

    /// The symbol of what a node declares, if it declares something by a name.
    fn declared_by(outline: *const Outline, tree: *const Ast, index: NodeIndex) ?Symbol {
        const node = tree.node(index);
        const kind: DeclarationKind = switch (node.tag) {
            .@"var" => .variable,
            .@"enum" => .@"enum",
            .enum_item => .item,
            .function, .function_table => .function,
            .routine => .routine,
            .area => .area,
            .character => .character,
            .prop => .prop,
            .cue => .cue,
            .option => .option,
            .answer => .answer,
            else => return null,
        };
        const at = name_of(tree, index) orelse return null;
        const all = node_tokens.span_of(tree, index);
        // A block with nothing after its broken header may end before its name.
        const span: Span = .{ .start = all.start, .end = @max(all.end, at.end) };
        const written = outline.text[at.start..at.end];
        // An item goes by its name without its dot, like the ones that are used.
        const name = if (written[0] == '.') written[1..] else written;
        if (name.len == 0) return null;
        return outline.symbol(name, kind_of(kind), span, at);
    }

    /// The keys or fields at the top of a document, and the keys of each map in a field.
    fn document(outline: *const Outline) Allocator.Error!?[]const Symbol {
        const nodes_count = outline.text.len + 1;
        const nodes = try outline.arena.alloc(kreate_data.document.Node, nodes_count);
        var diagnostic: kreate_data.Diagnostic = .{};
        const parse = kreate_data.document.parse;
        const read = parse(outline.text, nodes, "", &diagnostic) catch return null;
        const symbols = try outline.keys_of(&read, Document.root);
        for (symbols, 0..) |*found, position| {
            var field = read.node(Document.root).first_child;
            for (0..position) |_| field = read.node(field).next_sibling;
            const value = read.value(field);
            if (read.node(value).tag != .map) continue;
            const keys = try outline.keys_of(&read, value);
            if (keys.len > 0) found.children = keys;
        }
        return symbols;
    }

    /// The fields of a struct or the entries of a map; none of any other value.
    fn keys_of(
        outline: *const Outline,
        read: *const Document,
        index: u32,
    ) Allocator.Error![]Symbol {
        const holder = read.node(index);
        if (holder.tag != .@"struct" and holder.tag != .map) return &.{};
        const symbols = try outline.arena.alloc(Symbol, holder.child_count);
        var child = holder.first_child;
        for (symbols) |*found| {
            const key = read.node(child);
            const is_field = key.tag == .field;
            const name = if (is_field) read.name(child) else read.entry_key(child);
            const at: Span = .{ .start = key.start, .end = key.end };
            const all: Span = .{ .start = key.start, .end = read.node(read.value(child)).end };
            const kind: SymbolKind = if (is_field) .Field else .Key;
            // An empty key is a key, but no name that an editor shows.
            found.* = outline.symbol(if (name.len > 0) name else "\"\"", kind, all, at);
            child = key.next_sibling;
        }
        return symbols;
    }
};

/// Whether declarations with names may stand in a node.
fn holds_declarations(tag: ast.Node.Tag) bool {
    return switch (tag) {
        .@"enum", .area, .character, .routine, .cue, .option, .ask => true,
        else => false,
    };
}

/// Where the name that a node declares stands; an `on` line's is its event and key. Null where
/// a broken line has something else there.
fn name_of(tree: *const Ast, index: NodeIndex) ?Span {
    const node = tree.node(index);
    const token: TokenIndex = switch (node.tag) {
        .enum_item => node.main_token,
        .option => tree.option_header(index).name,
        else => node.main_token + 1,
    };
    if (token == ast.none) return null;
    const tag = tree.token_tags[token];
    if (tag != .identifier and tag != .dot_name) return null;
    const start = tree.token_starts[token];
    const end = start + @as(u32, @intCast(tree.token_text(token).len));
    if (node.tag != .answer) return .{ .start = start, .end = end };
    const key = node.data.lhs;
    return .{
        .start = tree.token_starts[node.main_token],
        .end = if (key == ast.none) end else node_tokens.span_of(tree, key).end,
    };
}

test "whatever part of a script is there has an outline" {
    const testing = std.testing;
    const source =
        \\enum Side: .left, .right
        \\extern routine ring(loud: bool)
        \\actor gate "Gate"
        \\on enter(gate): road
        \\function price(n)
        \\    if n > 2: 1
        \\    else: 2
        \\end function
        \\character mara
        \\    | Mara
        \\    var trust = 0
        \\end character
        \\area road
        \\    var steps = 0
        \\    cue walk again
        \\        ask
        \\            do on_foot ? On
        \\                go road
        \\        end ask
        \\    end cue
        \\end area
        \\
    ;
    const bytes = compiler.story_import.build_memory_bytes(source.len);
    const alignment = comptime std.mem.Alignment.fromByteUnits(
        compiler.memory_carver.alignment_max,
    );
    const memory = try testing.allocator.alignedAlloc(u8, alignment, @intCast(bytes));
    defer testing.allocator.free(memory);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (0..source.len + 1) |start| {
        for ([_][]const u8{ source[start..], source[0..start] }) |text| {
            const outline: Outline = .{
                .text = text,
                .encoding = .@"utf-16",
                .arena = arena.allocator(),
            };
            _ = (try outline.script(memory)).?;
        }
    }
    const outline: Outline = .{
        .text = source,
        .encoding = .@"utf-16",
        .arena = arena.allocator(),
    };
    var written: std.Io.Writer.Allocating = .init(arena.allocator());
    for ((try outline.script(memory)).?) |symbol_found| {
        try written.writer.print("{s}", .{symbol_found.name});
        for (symbol_found.children orelse &.{}) |child| {
            try written.writer.print(" .{s}", .{child.name});
            for (child.children orelse &.{}) |last| {
                try written.writer.print(" ..{s}", .{last.name});
            }
        }
        try written.writer.writeByte('\n');
    }
    try testing.expectEqualStrings(
        \\Side .left .right
        \\ring
        \\gate
        \\on enter(gate)
        \\price
        \\mara .trust
        \\road .steps .walk ..on_foot
        \\
    , written.written());
}
