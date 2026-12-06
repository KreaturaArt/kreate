//! A kreate editor with syntax highlighting: dvui's TextEntryWidget and tree-sitter-kreate.
//!
//! `kreate-editor [file.krt]` opens a `.krt` or `.kreate` file. The dropdown lists it first,
//! then the showcase and every sample of the repository's `samples/` folder; each keeps its
//! edits while another is shown. The status line counts the parse errors and shows where the
//! first one is. "Syntax tree" shows the tree beside the text, scrolled with it: each line
//! lists the nodes that start on the source line beside it.

const std = @import("std");
const dvui = @import("dvui");
const kreate = @import("tree-sitter-kreate");
const samples = @import("samples");

const c = dvui.c;

/// spec §13.1: a source file holds at most 1 MiB.
const source_bytes_max: u32 = 1024 * 1024;
/// The syntax tree view holds at most this much text; past it, lines stay empty.
const tree_text_bytes_max: u32 = 8 * 1024 * 1024;
/// Spaces per level of depth in the syntax tree view.
const tree_indent: u32 = 2;
/// The error walk visits at most this many nodes; a 1 MiB file has fewer.
const nodes_visited_max: u32 = 4 * 1024 * 1024;
/// A file from the command line, the showcase, and the samples.
const documents_max: u32 = 2 + samples.all.len;

pub const dvui_app: dvui.App = .{
    .config = .{ .options = .{
        .size = .{ .w = 1000, .h = 700 },
        .min_size = .{ .w = 400, .h = 300 },
        .title = "kreate syntax highlighting",
        .app = "kreate-editor",
        .org = "kreate",
    } },
    .initFn = app_init,
    .deinitFn = app_deinit,
    .frameFn = app_frame,
};

pub const main = dvui.App.main;
pub const panic = dvui.App.panic;
pub const std_options: std.Options = .{ .logFn = dvui.App.logFn };

/// Capture names to colours. dvui picks the last entry whose name starts the capture's
/// name, so specific names come after general ones.
const highlights = [_]dvui.SyntaxHighlight{
    highlight("variable", 0xd8dee9),
    highlight("variable.member", 0x56b6c2),
    highlight("keyword", 0xc678dd),
    highlight("function", 0x61afef),
    highlight("function.builtin", 0x2bbac5),
    highlight("function.macro", 0xd19a66),
    highlight("type", 0xe5c07b),
    highlight("label", 0x7ec7c7),
    highlight("constant", 0xd19a66),
    highlight("number", 0xd19a66),
    highlight("string", 0x98c379),
    highlight("string.escape", 0x56b6c2),
    highlight("attribute", 0xd7ba7d),
    highlight("markup", 0x9cdcfe),
    highlight("comment", 0x7f848e),
    highlight("comment.documentation", 0xa0a8b7),
    highlight("punctuation", 0xabb2bf),
    highlight("punctuation.special", 0xe06c75),
    highlight("operator", 0x89ddff),
    highlight("error", 0xff5555),
};

fn highlight(name: []const u8, rgb: u24) dvui.SyntaxHighlight {
    const color: dvui.Color = .{
        .r = @truncate(rgb >> 16),
        .g = @truncate(rgb >> 8),
        .b = @truncate(rgb),
    };
    return .{ .name = name, .opts = .{ .color_text = .{ .color = color } } };
}

/// What the status line shows: the error nodes and where the first one starts.
const Status = struct {
    errors: u32 = 0,
    first_row: u32 = 0,
    first_column: u32 = 0,
};

/// A file the dropdown offers: its name, its text as loaded, and the text being edited,
/// copied from `original` when the file is first shown.
const Document = struct {
    name: []const u8,
    original: []const u8,
    text: ?[]u8 = null,
};

var documents: [documents_max]Document = undefined;
var document_names: [documents_max][]const u8 = undefined;
var document_count: u32 = 0;
var selected: usize = 0;
var status: Status = .{};
var show_tree: bool = false;
var tree_text: []u8 = &.{};
/// The tree view's scroll position, set to the editor's each frame.
var tree_scroll: dvui.ScrollInfo = .{ .vertical = .auto, .horizontal = .auto };
var status_parser: ?*c.TSParser = null;

fn language() *c.TSLanguage {
    return @ptrCast(@constCast(kreate.language()));
}

fn app_init(_: *dvui.Window) !void {
    const init = dvui.App.main_init.?;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) {
        std.log.err("usage: {s} [file.krt]", .{args[0]});
        return error.InvalidArguments;
    }
    var file: ?Document = null;
    if (args.len == 2) {
        const text = try std.Io.Dir.cwd().readFileAlloc(
            init.io,
            args[1],
            init.arena.allocator(),
            .limited(source_bytes_max),
        );
        file = .{ .name = args[1], .original = text };
    }
    fill_documents(file);

    status_parser = c.ts_parser_new() orelse return error.OutOfMemory;
    if (!c.ts_parser_set_language(status_parser, language())) return error.IncompatibleLanguage;
    try refresh(init.gpa, try document_text(init.gpa, selected));
}

/// Lists `file` first when there is one, then the showcase and the samples.
fn fill_documents(file: ?Document) void {
    document_count = 0;
    if (file) |document| add_document(document);
    add_document(.{ .name = "showcase.krt", .original = @embedFile("showcase") });
    inline for (samples.all) |sample| {
        add_document(.{ .name = "samples/" ++ sample.path, .original = sample.text });
    }
    selected = 0;
    std.debug.assert(document_count == documents_max - @intFromBool(file == null));
}

fn add_document(document: Document) void {
    std.debug.assert(document_count < documents_max);
    std.debug.assert(document.original.len <= source_bytes_max);
    documents[document_count] = document;
    document_names[document_count] = document.name;
    document_count += 1;
}

/// The text being edited for a document, copied from its original on first use.
fn document_text(gpa: std.mem.Allocator, index: usize) ![]u8 {
    std.debug.assert(index < document_count);
    const document = &documents[index];
    if (document.text == null) document.text = try gpa.dupe(u8, document.original);
    return document.text.?;
}

fn app_deinit(_: *dvui.Window) void {
    const init = dvui.App.main_init orelse return;
    for (documents[0..document_count]) |document| {
        if (document.text) |text| init.gpa.free(text);
    }
    init.gpa.free(tree_text);
    if (status_parser) |parser| c.ts_parser_delete(parser);
}

fn app_frame() !dvui.App.Result {
    const init = dvui.App.main_init.?;
    var column = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
    defer column.deinit();

    if (status_bar()) try refresh(init.gpa, try document_text(init.gpa, selected));
    var row = dvui.box(@src(), .{ .dir = .horizontal, .equal_space = show_tree }, .{
        .expand = .both,
    });
    defer row.deinit();

    var editor: dvui.TextEntryWidget = undefined;
    editor.init(@src(), .{
        .placeholder = "Write kreate here...",
        .multiline = true,
        .cache_layout = false,
        .scroll_horizontal = true,
        .text = .{ .buffer_dynamic = .{
            .allocator = init.gpa,
            .backing = &documents[selected].text.?,
            .limit = source_bytes_max,
        } },
        .tree_sitter = .{
            .language = language(),
            .queries = kreate.queries.highlights,
            .highlights = &highlights,
        },
    }, .{
        .expand = .both,
        .font = .theme(.mono),
        .margin = .all(12),
        // One widget per document, so dvui keeps a parse tree for each.
        .id_extra = selected,
    });
    editor.processEvents();
    editor.draw();
    const changed = editor.text_changed;
    const text = editor.textGet();
    const viewport_y = editor.scroll.si.viewport.y;
    editor.deinit();
    if (changed) try refresh(init.gpa, text);
    if (show_tree) tree_view(viewport_y);
    return .ok;
}

/// The syntax tree beside the editor, at the editor's scroll position. Its frame, padding
/// and font are the editor's, so each line stands beside the source line it describes.
fn tree_view(viewport_y: f32) void {
    tree_scroll.viewport.y = viewport_y;
    var scroll = dvui.scrollArea(@src(), .{
        .scroll_info = &tree_scroll,
        .vertical_bar = .hide,
    }, .{
        .expand = .both,
        .margin = .all(12),
        .border = dvui.TextEntryWidget.defaults.border,
        .corners = dvui.TextEntryWidget.defaults.corners,
        .background = true,
        .style = .content,
    });
    defer scroll.deinit();
    var layout = dvui.textLayout(@src(), .{ .break_lines = false }, .{
        .font = .theme(.mono),
        .padding = dvui.TextEntryWidget.defaults.padding,
        .background = false,
        .expand = .both,
    });
    defer layout.deinit();
    layout.addText(tree_text, .{
        .color_text = highlights[palette_index("comment").?].opts.color_text,
    });
}

/// The dropdown, the tree toggle and the error count. Returns whether another document was
/// chosen.
fn status_bar() bool {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer bar.deinit();
    const chosen = dvui.dropdown(
        @src(),
        document_names[0..document_count],
        .{ .choice = &selected },
        .{},
        .{ .min_size_content = .{ .w = 280 } },
    );
    std.debug.assert(selected < document_count);
    _ = dvui.checkbox(@src(), &show_tree, "Syntax tree", .{});
    if (status.errors == 0) {
        dvui.label(@src(), "No errors", .{}, .{ .gravity_y = 0.5 });
    } else {
        dvui.label(@src(), "{d} error{s}, the first at line {d}, column {d}", .{
            status.errors,
            if (status.errors == 1) "" else "s",
            status.first_row + 1,
            status.first_column + 1,
        }, .{ .gravity_y = 0.5, .color_text = highlights[highlights.len - 1].opts.color_text });
    }
    return chosen;
}

/// Reparses `text` for the status line and the syntax tree view.
fn refresh(gpa: std.mem.Allocator, text: []const u8) !void {
    std.debug.assert(text.len <= source_bytes_max);
    const parser = status_parser.?;
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    const root = c.ts_tree_root_node(tree);
    status = find_errors(root);

    const lines: u32 = @intCast(std.mem.count(u8, text, "\n") + 1);
    const next = try build_tree_text(gpa, root, lines);
    gpa.free(tree_text);
    tree_text = next;
}

/// One line per source line: the named nodes that start on it, in tree order, as
/// `field: type`. The first is indented by its depth.
fn build_tree_text(gpa: std.mem.Allocator, root: c.TSNode, lines: u32) ![]u8 {
    std.debug.assert(lines > 0);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var line: Line = .{};
    var cursor = c.ts_tree_cursor_new(root);
    defer c.ts_tree_cursor_delete(&cursor);
    var visited: u32 = 0;
    walk: while (visited < nodes_visited_max) : (visited += 1) {
        const node = c.ts_tree_cursor_current_node(&cursor);
        const shown = (c.ts_node_is_named(node) or c.ts_node_is_missing(node)) and visited > 0;
        if (shown) try append_node(gpa, &out, &line, &cursor, node);
        if (c.ts_tree_cursor_goto_first_child(&cursor)) continue;
        if (c.ts_tree_cursor_goto_next_sibling(&cursor)) continue;
        while (true) {
            if (!c.ts_tree_cursor_goto_parent(&cursor)) break :walk;
            if (c.ts_tree_cursor_goto_next_sibling(&cursor)) break;
        }
    }
    // As many lines as the source, so both panes scroll the same height.
    while (line.row + 1 < lines) : (line.row += 1) try out.append(gpa, '\n');
    std.debug.assert(std.mem.count(u8, out.items, "\n") + 1 >= lines);
    return out.toOwnedSlice(gpa);
}

/// Where `build_tree_text` is: the source row of its current line, and whether that line
/// holds a node yet.
const Line = struct {
    row: u32 = 0,
    used: bool = false,
};

fn append_node(
    gpa: std.mem.Allocator,
    out: *std.ArrayList(u8),
    line: *Line,
    cursor: *const c.TSTreeCursor,
    node: c.TSNode,
) !void {
    const row = c.ts_node_start_point(node).row;
    std.debug.assert(row >= line.row);
    while (line.row < row) : (line.row += 1) {
        try out.append(gpa, '\n');
        line.used = false;
    }
    if (out.items.len > tree_text_bytes_max) return;

    if (line.used) {
        try out.append(gpa, ' ');
    } else {
        const depth = c.ts_tree_cursor_current_depth(cursor);
        std.debug.assert(depth > 0);
        var spaces: u32 = 0;
        while (spaces < (depth - 1) * tree_indent) : (spaces += 1) try out.append(gpa, ' ');
    }
    if (c.ts_tree_cursor_current_field_name(cursor)) |field| {
        try out.appendSlice(gpa, std.mem.span(field));
        try out.appendSlice(gpa, ": ");
    }
    if (c.ts_node_is_missing(node)) try out.appendSlice(gpa, "MISSING ");
    try out.appendSlice(gpa, std.mem.span(c.ts_node_type(node)));
    line.used = true;
}

/// Counts the ERROR, MISSING, `unclosed_inline` and `unclosed_block` nodes, depth first.
fn find_errors(root: c.TSNode) Status {
    var result: Status = .{};
    var cursor = c.ts_tree_cursor_new(root);
    defer c.ts_tree_cursor_delete(&cursor);
    var visited: u32 = 0;
    while (visited < nodes_visited_max) : (visited += 1) {
        const node = c.ts_tree_cursor_current_node(&cursor);
        if (is_error(node)) {
            if (result.errors == 0) {
                const point = c.ts_node_start_point(node);
                result.first_row = point.row;
                result.first_column = point.column;
            }
            result.errors += 1;
        }
        if (c.ts_tree_cursor_goto_first_child(&cursor)) continue;
        if (c.ts_tree_cursor_goto_next_sibling(&cursor)) continue;
        // Climb until a parent has a next sibling, or the walk is back at the root.
        while (true) {
            if (!c.ts_tree_cursor_goto_parent(&cursor)) return result;
            if (c.ts_tree_cursor_goto_next_sibling(&cursor)) break;
        }
    }
    std.debug.assert(visited == nodes_visited_max);
    return result;
}

fn is_error(node: c.TSNode) bool {
    if (c.ts_node_is_error(node) or c.ts_node_is_missing(node)) return true;
    const kind = std.mem.span(c.ts_node_type(node));
    return std.mem.startsWith(u8, kind, "unclosed_");
}

// ------------------------------------------------------------------------------- tests

const testing = std.testing;

fn query_new(text: []const u8) !*c.TSQuery {
    var error_offset: u32 = 0;
    var error_type: c.TSQueryError = c.TSQueryErrorNone;
    const length: u32 = @intCast(text.len);
    return c.ts_query_new(language(), text.ptr, length, &error_offset, &error_type) orelse {
        std.debug.print("query error {d} at byte {d}\n", .{ error_type, error_offset });
        return error.InvalidQuery;
    };
}

/// The palette entry dvui picks for a capture name: the last whose name starts it.
fn palette_index(capture_name: []const u8) ?u32 {
    var index: u32 = highlights.len;
    while (index > 0) {
        index -= 1;
        if (std.mem.startsWith(u8, capture_name, highlights[index].name)) return index;
    }
    return null;
}

fn parse_status(text: []const u8) !Status {
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    return find_errors(c.ts_tree_root_node(tree));
}

test "the highlight query compiles" {
    const query = try query_new(kreate.queries.highlights);
    defer c.ts_query_delete(query);
    try testing.expect(c.ts_query_capture_count(query) > 0);
}

test "every capture name has a colour" {
    const query = try query_new(kreate.queries.highlights);
    defer c.ts_query_delete(query);
    const count = c.ts_query_capture_count(query);
    var index: u32 = 0;
    while (index < count) : (index += 1) {
        var length: u32 = 0;
        const name = c.ts_query_capture_name_for_id(query, index, &length)[0..length];
        if (palette_index(name) == null) {
            std.debug.print("no colour for @{s}\n", .{name});
            return error.UncolouredCapture;
        }
    }
}

test "every colour is used by the showcase or an unclosed form" {
    var used: [highlights.len]bool = @splat(false);
    const sources = [_][]const u8{ @embedFile("showcase"), "function f = | a {x\n" };
    for (sources) |text| try mark_used(text, &used);
    for (used, 0..) |is_used, index| {
        if (!is_used) std.debug.print("unused colour {s}\n", .{highlights[index].name});
        try testing.expect(is_used);
    }
}

fn mark_used(text: []const u8, used: *[highlights.len]bool) !void {
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    const query = try query_new(kreate.queries.highlights);
    defer c.ts_query_delete(query);
    const cursor = c.ts_query_cursor_new() orelse return error.OutOfMemory;
    defer c.ts_query_cursor_delete(cursor);
    c.ts_query_cursor_exec(cursor, query, c.ts_tree_root_node(tree));

    var match: c.TSQueryMatch = undefined;
    var capture_index: u32 = 0;
    while (c.ts_query_cursor_next_capture(cursor, &match, &capture_index)) {
        var length: u32 = 0;
        const id = match.captures[capture_index].index;
        const name = c.ts_query_capture_name_for_id(query, id, &length)[0..length];
        used[palette_index(name).?] = true;
    }
}

test "the dropdown lists the showcase and every sample" {
    fill_documents(null);
    try testing.expectEqual(@as(u32, 1 + samples.all.len), document_count);
    try testing.expectEqualStrings("showcase.krt", document_names[0]);
    try testing.expectEqualStrings("samples/01_last_ferry.krt", document_names[1]);
}

test "a file from the command line comes first" {
    fill_documents(.{ .name = "mine.krt", .original = "var x = 1\n" });
    try testing.expectEqual(@as(u32, documents_max), document_count);
    try testing.expectEqualStrings("mine.krt", document_names[0]);
    try testing.expectEqualStrings("showcase.krt", document_names[1]);
    try testing.expectEqual(@as(usize, 0), selected);
}

test "every listed document opens without errors" {
    fill_documents(null);
    for (documents[0..document_count]) |document| {
        const result = try parse_status(document.original);
        if (result.errors != 0) std.debug.print("{s} has errors\n", .{document.name});
        try testing.expectEqual(@as(u32, 0), result.errors);
    }
}

test "the tree view has a line beside each source line" {
    const text = "area a\n\ncard b\n    | hi {x}\nend card\nend area";
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    const tree_lines = try build_tree_text(testing.allocator, c.ts_tree_root_node(tree), 6);
    defer testing.allocator.free(tree_lines);

    var lines = std.mem.splitScalar(u8, tree_lines, '\n');
    try testing.expectEqualStrings("area name: identifier", lines.next().?);
    try testing.expectEqualStrings("", lines.next().?);
    try testing.expectEqualStrings("  card name: identifier", lines.next().?);
    try testing.expectEqualStrings(
        "    prose text_fragment inline_expression value: path identifier",
        lines.next().?,
    );
    try testing.expectEqualStrings("", lines.next().?);
    try testing.expectEqualStrings("", lines.next().?);
    try testing.expect(lines.next() == null);
}

test "the status line finds the first error" {
    const text = "area a\ncard b\n    | fine\n    | broken {x\nend card\nend area\n";
    const result = try parse_status(text);
    try testing.expectEqual(@as(u32, 1), result.errors);
    try testing.expectEqual(@as(u32, 3), result.first_row);
    // An unclosed `{` is reported where its line ends.
    try testing.expectEqual(@as(u32, 15), result.first_column);
}
